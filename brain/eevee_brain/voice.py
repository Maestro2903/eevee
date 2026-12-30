import asyncio
import json
import re
import time
from collections.abc import Callable

from anthropic import AsyncAnthropic
from fastapi import WebSocket
from loguru import logger
from pipecat.frames.frames import (
    BotStartedSpeakingFrame,
    BotStoppedSpeakingFrame,
    ErrorFrame,
    Frame,
    FunctionCallInProgressFrame,
    FunctionCallResultFrame,
    InputAudioRawFrame,
    InterimTranscriptionFrame,
    MetricsFrame,
    InterruptionFrame,
    LLMContextFrame,
    LLMMessagesAppendFrame,
    OutputAudioRawFrame,
    TranscriptionFrame,
    TTSSpeakFrame,
    TTSTextFrame,
)
from pipecat.audio.turn.smart_turn.base_smart_turn import SmartTurnParams
from pipecat.audio.turn.smart_turn.local_smart_turn_v3 import LocalSmartTurnAnalyzerV3
from pipecat.audio.vad.silero import SileroVADAnalyzer
from pipecat.audio.vad.vad_analyzer import VADParams
from pipecat.observers.base_observer import BaseObserver, FramePushed
from pipecat.pipeline.pipeline import Pipeline
from pipecat.metrics.metrics import LLMUsageMetricsData, STTUsageMetricsData, TTSUsageMetricsData
from pipecat.pipeline.worker import PipelineParams, PipelineWorker
from pipecat.processors.aggregators.llm_context import LLMContext
from pipecat.processors.aggregators.llm_response_universal import (
    LLMContextAggregatorPair,
    LLMUserAggregatorParams,
)
from pipecat.processors.frame_processor import FrameDirection, FrameProcessor
from pipecat.serializers.base_serializer import FrameSerializer
from pipecat.services.anthropic.llm import AnthropicLLMService
from pipecat.services.deepgram.stt import DeepgramSTTService
from pipecat.services.deepgram.tts import DeepgramTTSService
from pipecat.transports.websocket.fastapi import (
    FastAPIWebsocketOutputTransport,
    FastAPIWebsocketParams,
    FastAPIWebsocketTransport,
)
from pipecat.turns.user_start import TranscriptionUserTurnStartStrategy
from pipecat.turns.user_stop import TurnAnalyzerUserTurnStopStrategy
from pipecat.turns.user_turn_strategies import UserTurnStrategies
from pipecat.workers.runner import WorkerRunner

from .config import Config
from .hands import STOP
from .hub import Hub
from .kit import Kit
from .knowledge import Knowledge
from .persona import system_prompt
from .tools import build_tools
from .words import COMMON, fix, own_name
from .work import STOP as LEAVE_IT

MIC_RATE = 16000
SPEAKER_RATE = 24000
ON_THE_MAC = {"teach", "lesson", "let_user_draw", "close_panels", "open_eevee"}
IN_THE_HAND = {"use_iphone"}
MEMORY_SECS = 30 * 60
MEMORY_TURNS = 12
JOIN_SECS = 6
REOPENED_TURNS = 60


class PCMSerializer(FrameSerializer):

    async def serialize(self, frame: Frame) -> list[str | bytes]:
        if isinstance(frame, OutputAudioRawFrame):
            return [frame.audio]
        if isinstance(frame, InterruptionFrame):
            return ['{"type":"flush"}']
        return []

    async def deserialize(self, data: str | bytes) -> list[Frame]:
        if isinstance(data, bytes) and data:
            return [InputAudioRawFrame(audio=data, sample_rate=MIC_RATE, num_channels=1)]
        return []


_NAME = re.compile(r"\W*(?:(?:hey|hi|ok|okay|and)?\W*(?:eevee|evie|evy|ev|e\.? ?v|tv)|hey)?\W*", re.IGNORECASE)
_UNFINISHED = re.compile(
    r"\b(the|a|an|my|your|this|to|for|of|in|on|at|from|with|and|or|but|by|is|about|into|like|than|because|if|i|we|want|wanted|prefer|search|opens?|close|play|unlock|show|find|call|set|send|write|switch|circle|check|tell me|folder|called)"
    r"\W*$", re.IGNORECASE)
HOLD_SECS = 1.8
PAUSE_SECS = 2.2
CARD_SECS = 60.0
SPELL_SECS = 2.0
DOUBT = 0.55
_SPELLING = re.compile(r"(?:(?:^|[\s,.])\w(?=[\s,.]|$)[\s,.]*){2,}$|\b(?:underscore|dot|at the rate|hyphen)\W*$|\s[b-hj-z]\W*$", re.IGNORECASE)
_HEARD_AS = re.compile(r"\W*(?:(?:hey|hi|ok|okay|late|and)\W+)?(?:if|ivy|amy|av|a\.? ?v|v|e|eve|eva|evi|baby|maybe|heavy|evil|haley|hailey)\W*", re.IGNORECASE)
_CALLED = re.compile(r"\b(eevee|evie|evee|evy|evi|ee ?vee|e\.? ?v)\b", re.IGNORECASE)

_ALMOST = re.compile(r"\W*(?:hey\W+)?a\.? ?v\W*", re.IGNORECASE)

_NEARLY = re.compile(r"\W*(?:(?:and|so|yeah)\W+)?(?:(?:hey|hi|hello|ok|okay)\W+(?:ivy|evi|eve|ev|eva|evey|eevi|ee|heavy|evil|every|iv|av|a\.? ?v|v|tv)\b|(?:heavy|haley|hailey|hayley|amy|av|ivy|eve|eva)\s*[,.!?])", re.IGNORECASE)
_BYE = re.compile(r"\b(bye|goodbye|good ?night|go to sleep|stop listening|see you|that's all|that is all)\b", re.IGNORECASE)


def only_name(text: str) -> bool:
    return bool(_NAME.fullmatch(text))


class Ears(DeepgramSTTService):

    def __init__(self, vocabulary: list[dict], **settings):
        super().__init__(**settings)
        self._vocabulary = vocabulary
        self.just_called: Callable[[], bool] = lambda: False
        self.unclear: list[str] = []
        self._first: list[str] = list(settings["settings"].keyterm)
        self._have, self._want, self._sent, self._settled = self._first, self._first, [], True
        self._can = True

    async def expect(self, terms: list[str]) -> None:
        self._want = terms
        if self._can and self._settled and self._want != self._have and self._websocket:
            self._sent, self._settled = self._want, False
            try:
                await self._websocket.send(json.dumps({"type": "Configure", "keyterms": self._sent}))
            except Exception as e:
                logger.info(f"couldn't change what to listen for: {type(e).__name__}")
                self._settled = True

    async def _connect_websocket(self):
        await super()._connect_websocket()
        self._have, self._settled = self._first, True

    async def _on_message(self, message: dict):
        kind = message.get("type")
        if kind in ("ConfigureSuccess", "ConfigureFailure") or kind == "Error" and not self._settled:
            self._have, self._settled = self._sent, True
            if kind == "ConfigureSuccess":
                logger.info(f"listening for {len(self._sent)} names")
            else:
                self._can = message.get("code") == "CONFIGURE_ALREADY_PENDING"
                logger.warning(f"Deepgram kept its old list: {message.get('code') or 'error'}")
            await self.expect(self._want)
            return
        if kind == "Results" and message.get("is_final"):
            for word in ((message.get("channel") or {}).get("alternatives") or [{}])[0].get("words") or []:
                text = str(word.get("punctuated_word") or word.get("word") or "").strip(".,!?")
                if word.get("confidence", 1) < DOUBT and len(text) > 2 and text.lower() not in COMMON:
                    self.unclear.append(text)
        await super()._on_message(message)

    async def push_frame(self, frame: Frame, direction: FrameDirection = FrameDirection.DOWNSTREAM):
        if isinstance(frame, (TranscriptionFrame, InterimTranscriptionFrame)):
            frame.text = own_name(fix(frame.text, self._vocabulary), self.just_called())
        if isinstance(frame, TranscriptionFrame):
            frame.interruptible = False
        await super().push_frame(frame, direction)


class Patience(FrameProcessor):

    def __init__(self, session: "VoiceSession"):
        super().__init__()
        self._s, self._held = session, None

    async def _drop(self) -> None:
        if self._held:
            task, self._held = self._held, None
            await self.cancel_task(task)

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if isinstance(frame, InterruptionFrame):
            await self._drop()
        if not isinstance(frame, LLMContextFrame) or direction != FrameDirection.DOWNSTREAM:
            await self.push_frame(frame, direction)
            return
        await self._drop()
        last = (frame.context.messages or [{}])[-1]
        text = last.get("content") if isinstance(last, dict) and last.get("role") == "user" else None
        if not isinstance(text, str) or self._s.typed:
            self._s.typed = False
            self._s.ears.unclear.clear()
            await self.push_frame(frame, direction)
        elif self._s.mistaken(text):
            logger.info("woken by something that wasn't its name")
            await self._s.hub.send("false_wake")
            await self._s.stop()
        elif self._s.only_called(text):
            await self._s.hub.set_state("listening")
        elif _SPELLING.search(text):
            await self._s.hub.set_state("listening")
            self._held = self.create_task(self._later(frame, SPELL_SECS), "patience")
        elif _UNFINISHED.search(text):
            await self._s.hub.set_state("listening")
            self._held = self.create_task(self._later(frame, HOLD_SECS), "patience")
        else:
            await self._on(frame)

    async def _later(self, frame: Frame, secs: float) -> None:
        await asyncio.sleep(secs)
        self._held = None
        await self._s.hub.set_state("thinking")
        await self._on(frame)

    async def _on(self, frame: Frame) -> None:
        last = frame.context.messages[-1]
        if (unclear := list(dict.fromkeys(self._s.ears.unclear))[:6]) and isinstance(last.get("content"), str):
            last["content"] += f"\n(Heard unclearly, so perhaps other words: {', '.join(unclear)})"
        self._s.ears.unclear.clear()
        await self.push_frame(frame, FrameDirection.DOWNSTREAM)

    async def cleanup(self):
        await self._drop()
        await super().cleanup()


class Memory:

    def __init__(self, knowledge: Knowledge):
        self._k = knowledge
        self._talk: int | None = None
        self._last = 0.0
        self._turns = MEMORY_TURNS
        self._who = ""

    def begin(self, fresh: bool = False) -> None:
        if fresh or time.time() - self._last > MEMORY_SECS or (self._talk and not self._k.has_talk(self._talk)):
            self._talk, self._turns = None, MEMORY_TURNS
        self._who = ""

    def carry_on(self, talk: int) -> bool:
        if not self._k.has_talk(talk):
            return False
        self._talk, self._last, self._turns = talk, time.time(), REOPENED_TURNS
        return True

    @property
    def talk(self) -> int | None:
        return self._talk

    def add(self, who: str, text: str | None) -> None:
        text = (text or "").strip()
        if not text:
            return
        same = who == "User" == self._who and time.time() - self._last < JOIN_SECS
        if self._talk is None:
            self._talk = self._k.new_talk(text)
        self._k.add_turn(self._talk, who, text, join=same)
        self._last, self._who = time.time(), who

    def recent(self) -> list[tuple[str, str]]:
        turns = self._k.talk(self._talk)[-self._turns:] if self._talk else []
        return [(t["who"], t["text"]) for t in turns]


def explain_error(error: str) -> str:
    low = error.lower()
    if "401" in low or "403" in low or "authentication" in low or "invalid_auth" in low:
        who = "Claude" if "anthropic" in low or "x-api-key" in low else "Deepgram"
        return f"{who} didn't accept its key. Check it in Settings."
    if "credit" in low or "402" in low or "billing" in low:
        return "An account is out of credit. Check Claude and Deepgram billing."
    if "429" in low or "rate" in low and "limit" in low or "overloaded" in low or "529" in low:
        return "The service is busy. Try again in a moment."
    if any(w in low for w in ("connect", "network", "timeout", "timed out", "getaddrinfo")):
        return "Eevee can't reach the internet right now."
    return "Something went wrong. Try saying that again."


class WindowObserver(BaseObserver):

    def __init__(self, session: "VoiceSession"):
        super().__init__()
        self._s = session

    async def on_push_frame(self, data: FramePushed):
        frame, s = data.frame, self._s
        if data.source is s.output:
            if data.direction != FrameDirection.DOWNSTREAM:
                return
            if isinstance(frame, BotStartedSpeakingFrame):
                await s.on_bot_started()
            elif isinstance(frame, BotStoppedSpeakingFrame):
                await s.on_bot_stopped()
            elif isinstance(frame, TTSTextFrame) and frame.append_to_context is not False:
                await s.hub.send("eevee_text", text=frame.text)
            return
        if not data.first_push:
            return
        if isinstance(frame, MetricsFrame):
            s.count(frame)
        elif isinstance(frame, InterimTranscriptionFrame):
            s.touch()
            if frame.text.strip():
                s.go_on()
            await s.hub.set_state("listening")
            await s.listen_for(" ".join([*s.pieces, frame.text]))
            await s.hub.send("user_text", text=" ".join([*s.pieces, frame.text]), final=False)
        elif isinstance(frame, TranscriptionFrame):
            s.touch()
            s.pieces.append(frame.text.strip())
            await s.hub.send("user_text", text=" ".join(s.pieces), final=False)
        elif isinstance(frame, FunctionCallInProgressFrame):
            s.touch()
            await s.hub.set_state("working")
        elif isinstance(frame, FunctionCallResultFrame):
            s.touch()
            quiet = frame.properties is not None and frame.properties.run_llm is False
            await s.hub.set_state(s.resting if quiet and not s.bot_speaking else "thinking")
        elif isinstance(frame, ErrorFrame) and "no audio" in str(frame.error):
            pass
        elif isinstance(frame, ErrorFrame):
            logger.warning(f"pipeline error: {frame.error}")
            await s.hub.send("error", message=explain_error(str(frame.error)))
            if not s.bot_speaking:
                await s.hub.set_state("listening")


class SteadyOutput(FastAPIWebsocketOutputTransport):

    async def _write_audio_sleep(self) -> None:
        now = time.monotonic()
        if self._next_send_time < now - 0.5:
            self._next_send_time = now
        await asyncio.sleep(max(0, self._next_send_time - now))
        self._next_send_time += self._send_interval


class Steady(FastAPIWebsocketTransport):
    def __init__(self, websocket: WebSocket, params: FastAPIWebsocketParams):
        super().__init__(websocket=websocket, params=params)
        self._output = SteadyOutput(self, self._client, self._params, name=self._output_name)


class VoiceSession:
    def __init__(
        self,
        socket: WebSocket,
        config: Config,
        memory: Memory,
        kit: Kit,
        unsure: bool = False,
        called: bool = False,
        phone: bool = False,
    ):
        hub: Hub = kit.hub
        self.kit = kit
        self.config, self.hub, self.memory = config, hub, memory
        self.said: list[str] = []
        self.typed = False
        self.pieces: list[str] = []
        self.bot_speaking = False
        self.phone = phone
        self.unsure = unsure
        self.stopping = False
        self._ending = False
        self._tasks: set[asyncio.Task] = set()
        self._touched = time.monotonic()

        transport = Steady(
            websocket=socket,
            params=FastAPIWebsocketParams(
                audio_in_enabled=True,
                audio_out_enabled=True,
                audio_out_auto_silence=False,
                audio_out_end_silence_secs=0,
                audio_out_10ms_chunks=2,
                serializer=PCMSerializer(),
                allowed_origins=[],
            ),
        )
        self.output = transport.output()

        kit.words[:] = kit.knowledge.vocabulary()
        self._topic, self._off_topic = "", 0
        stt = self.ears = Ears(
            kit.words,
            api_key=config.deepgram_key,
            base_url=config.deepgram_ws,
            mip_opt_out=True,
            settings=DeepgramSTTService.Settings(
                model="nova-3",
                language=config.language,
                keyterm=self.expected(),
                redact_usage=True,
                smart_format=True,
                endpointing=200,
            ),
        )
        stt.just_called = lambda: called and not self.said and not self.pieces
        tts = DeepgramTTSService(
            api_key=config.deepgram_key,
            base_url=config.deepgram_ws,
            mip_opt_out=True,
            settings=DeepgramTTSService.Settings(voice=config.voice),
        )
        self._claude = AsyncAnthropic(api_key=config.anthropic_key, base_url=config.anthropic_url)
        llm = AnthropicLLMService(
            api_key=config.anthropic_key,
            client=self._claude,
            settings=AnthropicLLMService.Settings(
                model=config.model,
                system_instruction=system_prompt(memory.recent(), kit.knowledge.memories(), config.name, kit.knowledge.style(),
                                               [f["name"] for f in kit.knowledge.list_files()],
                                               [*kit.expect.people[:30], *kit.expect.music[:30], *kit.expect.files[:15]] if kit.expect.on else None, phone),
                max_tokens=2048,
                enable_prompt_caching=True,
                effort="low",
                extra={
                    "thinking": {"type": "adaptive", "block_binding": {"prefix_mismatch_behavior": "drop_block"}},
                    "extra_headers": {"anthropic-beta": "interleaved-thinking-2025-05-14,thinking-binding-controls-2026-08-01"},
                },
            ),
        )
        context = LLMContext(
            tools=[t for t in build_tools(kit, self.end_after_reply) if t.__name__ not in (ON_THE_MAC if phone else IN_THE_HAND)]
        )
        user, assistant = LLMContextAggregatorPair(
            context,
            user_params=LLMUserAggregatorParams(
                empty_user_turn=None,
                vad_analyzer=SileroVADAnalyzer(params=VADParams(start_secs=0.1, stop_secs=0.2)),
                user_turn_strategies=UserTurnStrategies(
                    start=[TranscriptionUserTurnStartStrategy()],
                    stop=[TurnAnalyzerUserTurnStopStrategy(
                        turn_analyzer=LocalSmartTurnAnalyzerV3(params=SmartTurnParams(stop_secs=PAUSE_SECS)))],
                ),
            ),
        )

        @user.event_handler("on_user_turn_stopped")
        async def _(_agg, _strategy, message):
            self.pieces.clear()
            self._ending = False
            if message.content and self.mistaken(message.content):
                return
            self.unsure = False
            if message.content and self.only_called(message.content):
                await hub.send("user_text", text=message.content, final=True)
            elif message.content:
                memory.add("User", message.content)
                self.said.append(message.content)
                self.hear(message.content)
                await self.listen_for(message.content, over=True)
                await hub.send("user_text", text=message.content, final=True)
                await hub.set_state("thinking")

        @assistant.event_handler("on_assistant_turn_stopped")
        async def _(_agg, message):
            memory.add("Eevee", message.content)
            await hub.send("eevee_done", text=message.content, interrupted=message.interrupted)

        self.worker = PipelineWorker(
            Pipeline([transport.input(), stt, user, Patience(self), llm, tts, self.output, assistant]),
            params=PipelineParams(
                audio_in_sample_rate=MIC_RATE, audio_out_sample_rate=SPEAKER_RATE
            ),
            observers=[WindowObserver(self)],
            enable_rtvi=False,
            idle_timeout_secs=None,
        )

        @transport.event_handler("on_client_disconnected")
        async def _(_transport, _client):
            await self.stop()

    def mistaken(self, text: str) -> bool:
        return self.unsure and not _CALLED.search(text) and not _ALMOST.fullmatch(text) and not _NEARLY.match(text) and not self.only_called(text)

    def only_called(self, text: str) -> bool:
        return only_name(text) or not self.said and bool(_HEARD_AS.fullmatch(text))

    def count(self, frame: MetricsFrame) -> None:
        spending = self.kit.spending
        for used in frame.data:
            if isinstance(used, LLMUsageMetricsData):
                v = used.value
                spending.tokens(used.model or self.kit.model, v.prompt_tokens, v.cache_creation_input_tokens or 0, v.cache_read_input_tokens or 0, v.completion_tokens, "Talking")
            elif isinstance(used, STTUsageMetricsData):
                spending.heard(used.value.audio_seconds)
            elif isinstance(used, TTSUsageMetricsData):
                spending.said(used.value)

    def expected(self) -> list[str]:
        return self.kit.expect.terms(self._topic, [v["meant"] for v in reversed(self.kit.words)])

    async def listen_for(self, text: str, over: bool = False) -> None:
        topic = self.kit.expect.topic(text)
        if over and not topic:
            self._off_topic += 1
        if topic or self._off_topic > 1:
            self._topic, self._off_topic = topic, 0
        await self.ears.expect(self.expected())

    def hear(self, text: str) -> None:
        self.kit.said = text
        task = asyncio.create_task(self._act_on(text))
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def _act_on(self, text: str) -> None:
        if self.kit.hands.going and STOP.fullmatch(text):
            await self.kit.hands.stop()
        elif not await self.kit.approvals.heard(text) and LEAVE_IT.fullmatch(text) and await self.kit.work.stop():
            await self.note("The user stopped what you were doing. Nothing came of it.")

    @property
    def resting(self) -> str:
        return "working" if self.kit.work.going else "listening"

    @property
    def free(self) -> bool:
        return not self.pieces and not self.bot_speaking and self.hub.state != "thinking"

    def go_on(self) -> None:
        self._ending = False

    def touch(self) -> None:
        self._touched = time.monotonic()

    def end_after_reply(self) -> bool:
        if (self.kit.work.going or self.kit.approvals.waiting) and not _BYE.search(self.kit.said):
            return False
        self._ending = True
        return True

    async def on_bot_started(self) -> None:
        self.bot_speaking = True
        self.touch()
        await self.hub.set_state("speaking")

    async def on_bot_stopped(self) -> None:
        self.bot_speaking = False
        self.touch()
        if self._ending:
            await self.stop()
        else:
            await self.hub.set_state(self.resting)

    async def say_typed(self, text: str) -> None:
        self.touch()
        self.typed, self._ending, self.unsure = True, False, False
        self.memory.add("User", text)
        self.said.append(text)
        self.hear(text)
        await self.hub.send("user_text", text=text, final=True)
        await self.hub.set_state("thinking")
        still = [{"role": "developer", "content": note}] if (note := self.kit.work.still()) else []
        await self.worker.queue_frames(
            [
                InterruptionFrame(),
                LLMMessagesAppendFrame(messages=[*still, {"role": "user", "content": text}], run_llm=True),
            ]
        )

    async def tell(self, note: str) -> None:
        self.touch()
        if not self.bot_speaking:
            await self.hub.set_state("thinking")
        await self.worker.queue_frames(
            [LLMMessagesAppendFrame(messages=[{"role": "developer", "content": note}], run_llm=True)]
        )

    async def note(self, note: str) -> None:
        await self.worker.queue_frames(
            [LLMMessagesAppendFrame(messages=[{"role": "developer", "content": note}], run_llm=False)]
        )

    async def speak(self, text: str) -> None:
        self.touch()
        await self.worker.queue_frames([TTSSpeakFrame(text)])

    async def interrupt(self) -> None:
        self.touch()
        await self.worker.queue_frames([InterruptionFrame()])
        await self.hub.set_state("listening")

    async def stop(self) -> None:
        self.stopping = True
        await self.worker.cancel()

    def ready(self) -> None:
        self._ready = True
        self.touch()

    async def _watch_idle(self) -> None:
        while True:
            await asyncio.sleep(0.5)
            quiet = time.monotonic() - self._touched
            if not self._ready and quiet < 30:
                continue
            waiting = self.hub.state in ("thinking", "working") and not self._ending
            if self._ending:
                limit = 6.0
            elif self.kit.work.going or self.kit.hands.going:
                limit = 200.0
            elif waiting or self.kit.lessons.going:
                limit = max(60.0, self.config.idle_secs)
            elif self.kit.approvals.waiting:
                limit = max(CARD_SECS, self.config.idle_secs)
            else:
                limit = self.config.idle_secs
            if not self.bot_speaking and quiet > limit:
                logger.info(f"going to sleep after {quiet:.0f}s of quiet")
                await self.stop()
                return

    async def run(self) -> None:
        self._ready = False
        self.touch()
        await self.hub.set_state("listening")
        watcher = asyncio.create_task(self._watch_idle())
        runner = WorkerRunner(handle_sigint=False, handle_sigterm=False)
        try:
            await runner.add_workers(self.worker)
            await runner.run()
        finally:
            watcher.cancel()
            await self._claude.close()
