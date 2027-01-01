import asyncio
import contextlib
import re
import time
from typing import Any
from collections.abc import Awaitable, Callable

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
    LLMFullResponseEndFrame,
    LLMFullResponseStartFrame,
    LLMMessagesAppendFrame,
    LLMRunFrame,
    LLMTextFrame,
    OutputAudioRawFrame,
    TranscriptionFrame,
    TTSSpeakFrame,
    TTSTextFrame,
    VADUserStartedSpeakingFrame,
    VADUserStoppedSpeakingFrame,
)
from pipecat.audio.turn.smart_turn.base_smart_turn import SmartTurnParams
from pipecat.audio.turn.smart_turn.local_smart_turn_v3 import LocalSmartTurnAnalyzerV3
from pipecat.audio.vad.silero import SileroVADAnalyzer
from pipecat.audio.vad.vad_analyzer import VADParams
from pipecat.observers.base_observer import BaseObserver, FramePushed
from pipecat.observers.user_bot_latency_observer import UserBotLatencyObserver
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
from .minds import MINDS, client, too_small
from .persona import system_prompt
from .redact import redact
from .tools import build_tools
from .voices import SPEECH, ears, mouth
from .answers import Answers
from .echo import OwnVoice
from .routines import offered
from .shown import written as plain_links
from .thread import Memory
from .turns import Talker
from .work import STOP as LEAVE_IT

MIC_RATE = 16000
SPEAKER_RATE = 24000
ON_THE_MAC = {"teach", "lesson", "let_user_draw"}
IN_THE_HAND = {"use_iphone"}
CROWDED = 90_000
_TOOL = "Error executing function call"
_TOO_LONG = re.compile(r"prompt is too long|context[ _](?:length|window|limit)|maximum context|too many (?:input )?tokens|input is too long|request_too_large|request too large", re.IGNORECASE)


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
_CANT_END = re.compile(r"\b(?:the|a|an|my|your|and|or|but|because|if|to|for|with|by|from|about|tell me|i want(?: to)?)[.!…,-]*\s*$", re.IGNORECASE)
HOLD_SECS = 1.8
STOPPED_SECS = 0.9
PAUSE_SECS = 2.2
WRITES_EVERY = 0.07
WRITTEN_IDLE = 600.0
CARD_SECS = 60.0
SPELL_SECS = 2.0
_SPELLING = re.compile(r"(?:(?:^|[\s,.])\w(?=[\s,.]|$)[\s,.]*){2,}$|\b(?:underscore|dot|at the rate|hyphen)\W*$|\s[b-hj-z]\s*$", re.IGNORECASE)
_HEARD_AS = re.compile(r"\W*(?:(?:hey|hi|ok|okay|late|and)\W+)?(?:if|ivy|amy|av|a\.? ?v|v|e|eve|eva|evi|baby|maybe|heavy|evil|haley|hailey)\W*", re.IGNORECASE)
_CALLED = re.compile(r"\b(eevee|evie|evee|evy|evi|ee ?vee|e\.? ?v)\b", re.IGNORECASE)

_GREETING = re.compile(r"\W*(?:hey|hi|ok|okay|and)?\W*", re.IGNORECASE)
_ALMOST = re.compile(r"\W*(?:hey\W+)?a\.? ?v\W*", re.IGNORECASE)

_NEARLY = re.compile(r"\W*(?:(?:and|so|yeah)\W+)?(?:(?:hey|hi|hello|ok|okay)\W+(?:ivy|evi|eve|ev|eva|evey|eevi|ee|heavy|evil|every|iv|av|a\.? ?v|v|tv)\b|(?:heavy|haley|hailey|hayley|amy|av|ivy|eve|eva)\s*[,.!?])", re.IGNORECASE)
_BYE = re.compile(r"\b(bye|goodbye|good ?night|go to sleep|stop listening|see you|that's all|that is all)\b", re.IGNORECASE)


_ASKS = re.compile(r"\W*(?:play|pause|stop|close|open|quit|check|show|tell|send|call|search|find|what|whats|what's|who|who's|when|where|how|why|can|could|will|would|please|do|did|does|is|are|turn|set|switch|change|read|write|message|reply|remind|remember|start|resume|next|skip|look|take|give|get|put|add|make|unlock|lock|let)\b", re.IGNORECASE)
_BEFORE = re.compile(r"\W*(?:(?:hey|hi|hello|ok|okay|and|so|yeah|no|yes|um|uh|oh)\b\W*){0,2}", re.IGNORECASE)


def called(text: str) -> bool:
    for m in _CALLED.finditer(text):
        before, after = text[:m.start()], text[m.end():]
        if _BEFORE.fullmatch(before) or len(before.split()) <= 2 or _ASKS.match(after) or not after.strip(" .,!?") and _ASKS.match(before):
            return True
    return False


def waits(text: str) -> float:
    if text.rstrip().endswith("?"):
        return 0
    if _SPELLING.search(text):
        return SPELL_SECS
    if text.rstrip().endswith(("...", "…")):
        return HOLD_SECS
    if text.rstrip()[-1:] in (".", "!"):
        return STOPPED_SECS if _CANT_END.search(text) else 0
    return HOLD_SECS if _UNFINISHED.search(text) else 0


def only_name(text: str) -> bool:
    return bool(_NAME.fullmatch(text))


class NotItself(FrameProcessor):
    def __init__(self, session: "VoiceSession"):
        super().__init__()
        self._s = session

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if isinstance(frame, (InterimTranscriptionFrame, TranscriptionFrame)):
            text = self._s.theirs(frame)
            if frame.text.strip() and not text.strip():
                return
            frame.text = text
        await self.push_frame(frame, direction)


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
            if not self._s.bot_speaking:
                await self._s.hub.set_state("listening")
        elif secs := waits(text):
            await self._s.hub.set_state("listening")
            self._held = self.create_task(self._later(frame, secs), "patience")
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


_HALF_LINK = re.compile(r"(?:!?\[[^\]]*(?:\](?:\([^)]*)?)?|!|<(?:h(?:t(?:t(?:p[^>\s]*)?)?)?)?)$")


class NoEars:
    def __init__(self):
        self.unclear: list[str] = []

    async def expect(self, _terms: list[str]) -> None:
        return


class Pen(FrameProcessor):

    def __init__(self, session: "VoiceSession"):
        super().__init__()
        self._s, self._line, self._sent, self._at = session, "", "", 0.0

    async def _write(self, whole: bool = False) -> None:
        half = None if whole else _HALF_LINK.search(self._line)
        text = plain_links(self._line[:half.start()] if half else self._line, self._s.kit.found)
        if len(text) > len(self._sent) and text.startswith(self._sent):
            new, self._sent, self._at = text[len(self._sent):], text, time.monotonic()
            await self._s.hub.send("eevee_text", text=new, written=True)

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if direction == FrameDirection.DOWNSTREAM:
            if isinstance(frame, LLMTextFrame):
                self._line += frame.text
                if time.monotonic() - self._at > WRITES_EVERY:
                    await self._write()
            elif isinstance(frame, LLMFullResponseEndFrame):
                await self._write(whole=True)
                text, self._line, self._sent = plain_links(self._line, self._s.kit.found).strip(), "", ""
                await self._s.hub.send("eevee_line", text=text)
            elif isinstance(frame, InterruptionFrame):
                self._line = self._sent = ""
        await self.push_frame(frame, direction)


def sureness(result: Any) -> float:
    try:
        return float(result["channel"]["alternatives"][0]["confidence"])
    except (KeyError, IndexError, TypeError, ValueError):
        return 1.0


def out_of_credit(error: str) -> bool:
    low = error.lower()
    return bool(re.search(r"\bcredits?\b|\b402\b|billing|insufficient_quota", low)) and "free_tier" not in low and "free-models" not in low


def explain_error(error: str, thinks: str = "Claude", speaks: str = "Deepgram", who: str = "") -> str:
    low = error.lower()
    if limit := too_small(error):
        return f"This {who or thinks} plan allows {limit:,} tokens a minute, and Eevee needs more than that for one answer. Choose a bigger plan at {who or thinks}, or another AI."
    if "401" in low or "403" in low or "authentication" in low or "invalid_auth" in low:
        who = who or (thinks if any(w in low for w in ("anthropic", "x-api-key", "'type': 'error'", f"{thinks.lower()}:")) else speaks)
        return f"{who} didn't accept its key. Check it in Settings."
    if "free-models-per-day" in low:
        return f"Today's free requests on {thinks} are used up. Pick another model, or go on tomorrow."
    if "free-models-per-min" in low:
        return f"{thinks} allows only a few free requests a minute. Try again in a minute, or pick another model."
    if "free_tier" in low:
        return f"The free requests on {who or thinks} are used up for now. Try again later, or pick another model."
    if out_of_credit(error):
        return f"Your {who} account is out of credit. Add some there{', or pick another AI' if who == thinks else ''}." if who else f"An account is out of credit. Check {thinks} and {speaks} billing."
    if "429" in low or "rate" in low and "limit" in low or "overloaded" in low or "529" in low:
        return "The service is busy. Try again in a moment."
    if any(w in low for w in ("connect", "network", "timeout", "timed out", "getaddrinfo")):
        return "Eevee can't reach the internet right now."
    if m := re.search(r"""['"]message['"]: (?:'([^']{3,})'|"([^"]{3,})")""", error):
        said = " ".join(redact(m[1] or m[2]).split()).removeprefix(f"{thinks}: ")
        return f"{thinks} couldn't answer: {said[:140].rstrip('.')}. Try another model."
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
            elif isinstance(frame, TTSTextFrame):
                s.voiced = True
                s.own.says(frame.text)
                if frame.append_to_context is not False:
                    await s.hub.send("eevee_text", text=plain_links(frame.text, s.kit.found))
            return
        if not data.first_push:
            return
        if isinstance(frame, MetricsFrame):
            s.count(frame)
        elif isinstance(frame, (InterimTranscriptionFrame, TranscriptionFrame)) and not s.theirs(frame).strip():
            if frame.text.strip():
                logger.info("heard its own voice, and let it go")
        elif isinstance(frame, InterimTranscriptionFrame):
            text = s.theirs(frame)
            s.touch()
            s.go_on()
            s._hush()
            await s.hub.set_state("listening")
            await s.listen_for(" ".join([*s.pieces, text]))
            s.answers.heard(" ".join([*s.pieces, text]))
            await s.hub.send("user_text", text=" ".join([*s.pieces, text]), final=False)
        elif isinstance(frame, TranscriptionFrame):
            s.touch()
            s.pieces.append(s.theirs(frame).strip())
            s.answers.heard(" ".join(s.pieces))
            await s.hub.send("user_text", text=" ".join(s.pieces), final=False)
        elif isinstance(frame, VADUserStartedSpeakingFrame):
            s.answers.voice = True
        elif isinstance(frame, VADUserStoppedSpeakingFrame):
            s.answers.voice = False
        elif isinstance(frame, LLMFullResponseStartFrame):
            s.answers.thinks(True)
        elif isinstance(frame, LLMFullResponseEndFrame):
            s.answers.thinks(False)
        elif isinstance(frame, LLMTextFrame):
            s.line += frame.text
            if frame.text.strip():
                s.answers.says()
        elif isinstance(frame, FunctionCallInProgressFrame):
            s.touch()
            s.answers.begins()
            await s.hub.set_state("working")
        elif isinstance(frame, FunctionCallResultFrame):
            s.touch()
            s.answers.ended(frame.function_name, frame.result)
            if frame.tool_call_id not in s.noted:
                s.noted.add(frame.tool_call_id)
                s.memory.did(frame.function_name, frame.arguments if isinstance(frame.arguments, dict) else None, frame.result)
            quiet = frame.properties is not None and frame.properties.run_llm is False
            await s.hub.set_state(s.resting if quiet and not s.bot_speaking else "thinking")
        elif isinstance(frame, ErrorFrame) and "no audio" in str(frame.error):
            pass
        elif isinstance(frame, ErrorFrame):
            logger.warning(f"pipeline error: {frame.error}")
            if await s.shorten(str(frame.error)):
                return
            fault = s.fault(frame)
            problem = s.explain(str(frame.error), fault)
            if frame.processor is s.tts:
                s.voiceless = True
            if problem != s.told or frame.processor is s.llm:
                s.told = problem
                await s.hub.send("error", message=problem, **({"failed": True} if s.written and frame.processor is s.llm and not str(frame.error).startswith(_TOOL) else {}),
                                 **({"credit": fault} if fault and out_of_credit(str(frame.error)) else {}))
            if frame.processor is s.llm:
                await s.aside(problem, shows=False)
            if frame.processor is s.ears and not getattr(s.ears, "is_usable", True) and s.free and not s._ending:
                s._end_deaf()
                return
            if not s.bot_speaking:
                await s.hub.set_state("asleep" if s.written else "listening")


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
        written: bool = False,
        who: str = "",
        settled: Callable[["VoiceSession"], Awaitable[None]] | None = None,
    ):
        hub: Hub = kit.hub
        self.kit = kit
        kit.outside, kit.tainted, kit.asked = False, memory.outside, memory.asked
        self._began = 0.0
        self._settled, self._shortened, self._answering, self._typed_over = settled, False, False, False
        self.config, self.hub, self.memory = config, hub, memory
        self.said: list[str] = []
        self.typed, self.written = False, written
        self.pieces: list[str] = []
        self.noted: set[str] = set()
        self.bot_speaking = False
        self.line, self.told, self.voiced, self.voiceless = "", "", False, False
        self.own = OwnVoice(far=phone)
        self.answers = Answers(self)
        self._called = called and not unsure
        self._plain: asyncio.Task | None = None
        kit.aloud = written or config.answers
        self._heard: dict[int, str] = {}
        self.phone, self.who = phone, who
        self.unsure = unsure
        self.stopping = False
        self._ending = False
        self._tasks: set[asyncio.Task] = set()
        self._touched = time.monotonic()

        transport = Steady(
            websocket=socket,
            params=FastAPIWebsocketParams(
                audio_in_enabled=not written,
                audio_out_enabled=not written,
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
        stt = self.ears = NoEars() if written else ears(config, kit.words, self.expected(), hub)
        stt.just_called = lambda: called and not self.said and not self.pieces
        tts = self.tts = None if written else mouth(config, hub)
        self._claude, self._before = client(config, kit.spending, "Talking"), []
        self._minds = {config.model: config.mind}
        llm = self.llm = Talker(
            api_key=config.anthropic_key or "not-used",
            client=self._claude,
            settings=Talker.Settings(
                model=config.model,
                system_instruction=system_prompt(kit.knowledge.memories(), config.name, kit.knowledge.style(),
                                               [f["name"] for f in kit.knowledge.list_files()],
                                               [*kit.expect.people[:30], *kit.expect.music[:30], *kit.expect.files[:15]] if kit.expect.on else None, phone, config.answers, config.calls_you, offered(kit), written, config.language, android=kit.pocket.kind(who) == "android"),
                max_tokens=8192,
                enable_prompt_caching=True,
                effort=config.effort if written else "low",
                extra={
                    "thinking": {"type": "adaptive", "block_binding": {"prefix_mismatch_behavior": "drop_block"}},
                    "extra_headers": {"anthropic-beta": "interleaved-thinking-2025-05-14,thinking-binding-controls-2026-08-01"},
                },
            ),
        )
        context = self.context = LLMContext(
            messages=memory.opening(),
            tools=[llm.together(t) for t in build_tools(kit, self.end_after_reply) if t.__name__ not in (ON_THE_MAC if phone else IN_THE_HAND) and (t.__name__ != "use_service" or kit.plugs.ready()) and (t.__name__ != "use_skill" or kit.skills.ready())]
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
            sure = not self.unsure or self.surely_called(message.content or "")
            self.unsure = False
            if message.content and self.only_called(message.content):
                await hub.send("user_text", text=message.content, final=True)
                if sure:
                    self.answers.called()
            elif message.content:
                self.line, self.voiced, self.told = "", False, ""
                kit.aloud = config.answers
                self.answers.turn()
                memory.add("User", message.content, given=True)
                self.said.append(message.content)
                self.hear(message.content)
                await self.listen_for(message.content, over=True)
                await hub.send("user_text", text=message.content, final=True)
                await hub.set_state("thinking")

        @assistant.event_handler("on_assistant_turn_started")
        async def _(_agg):
            self._answering = True
            if (self.context.messages or [{}])[-1].get("role") != "tool":
                self._began = time.time()

        @assistant.event_handler("on_assistant_turn_stopped")
        async def _(_agg, message):
            said, whole = plain_links(message.content or "", kit.found), " ".join(plain_links(self.line, kit.found).split())
            self.line = ""
            unsaid = whole if self.voiceless and not written and not message.interrupted and not self.voiced and whole else ""
            if unsaid:
                said = whole
                await hub.send("eevee_text", text=whole)
            if "?" in said:
                kit.approvals.asked_something(self._began)
            (memory.cut_off if message.interrupted and self._typed_over else lambda text: memory.add("Eevee", text))(said)
            self._shortened = self._answering = self._typed_over = False
            await hub.send("eevee_done", text=said, interrupted=message.interrupted, **({"written": True} if written else {}))
            self.voiced = False
            if unsaid:
                self._say_plainly(unsaid)
            elif (written or self.voiceless) and not self._answering and self.hub.state == "thinking":
                await hub.set_state(self.resting)
            if self._settled:
                task = asyncio.create_task(self._settled(self))
                self._tasks.add(task)
                task.add_done_callback(self._tasks.discard)

        self.worker = PipelineWorker(
            Pipeline([transport.input(), user, Patience(self), llm, Pen(self), self.output, assistant] if written
                     else [transport.input(), stt, NotItself(self), user, Patience(self), llm, tts, self.output, assistant]),
            params=PipelineParams(
                audio_in_sample_rate=MIC_RATE, audio_out_sample_rate=SPEAKER_RATE
            ),
            observers=[WindowObserver(self), *([] if written else [self._timed()])],
            enable_rtvi=False,
            idle_timeout_secs=None,
        )

        @transport.event_handler("on_client_disconnected")
        async def _(_transport, _client):
            await self.stop()

    def theirs(self, frame: InterimTranscriptionFrame | TranscriptionFrame) -> str:
        if frame.id not in self._heard:
            if len(self._heard) > 50:
                self._heard = dict(list(self._heard.items())[-20:])
            self._heard[frame.id] = self.own.theirs(frame.text, sureness(frame.result))
        return self._heard[frame.id]

    def mistaken(self, text: str) -> bool:
        return self.unsure and not called(text) and not _ALMOST.fullmatch(text) and not _NEARLY.match(text) and not self.only_called(text)

    def only_called(self, text: str) -> bool:
        return only_name(text) or not self.said and bool(_HEARD_AS.fullmatch(text))

    def surely_called(self, text: str) -> bool:
        if not self.only_called(text) or _GREETING.fullmatch(text):
            return False
        return not self.unsure or bool(_CALLED.search(text) or _ALMOST.fullmatch(text) or _NEARLY.match(text))

    def count(self, frame: MetricsFrame) -> None:
        spending = self.kit.spending
        for used in frame.data:
            if isinstance(used, LLMUsageMetricsData):
                v = used.value
                room = v.prompt_tokens + (v.cache_creation_input_tokens or 0) + (v.cache_read_input_tokens or 0)
                if room:
                    task = asyncio.create_task(self.hub.send("room", used=room + v.completion_tokens))
                    self._tasks.add(task)
                    task.add_done_callback(self._tasks.discard)
                if self._minds.get(used.model or "", self.config.mind) != "claude":
                    continue
                spending.tokens(used.model or self.kit.model, v.prompt_tokens, v.cache_creation_input_tokens or 0, v.cache_read_input_tokens or 0, v.completion_tokens, "Talking")
            elif isinstance(used, STTUsageMetricsData):
                spending.heard(used.value.audio_seconds, self.config.speech)
            elif isinstance(used, TTSUsageMetricsData):
                spending.said(used.value, by=self.config.speech)

    @property
    def crowded(self) -> bool:
        return sum(len(str(m)) for m in self.context.messages) > CROWDED

    def make_room(self, always: bool = False) -> bool:
        last = (self.context.messages or [None])[-1]
        if not (always or self.crowded) or not self.free or self.stopping or self.kit.work.going or not isinstance(last, dict) or last.get("role") != "assistant":
            return False
        self.context.set_messages(self.memory.opening(going=self.kit.going()))
        logger.info("a long conversation was shortened to its notes and newest part")
        return True

    async def shorten(self, error: str) -> bool:
        if self._shortened or not _TOO_LONG.search(error):
            return False
        self._shortened = True
        shorter = self.memory.opening(8_000, self.kit.going())
        if sum(len(str(m)) for m in shorter) >= sum(len(str(m)) for m in self.context.messages):
            return False
        self.context.set_messages(shorter)
        await self.worker.queue_frames([LLMRunFrame()])
        return True

    def switch(self) -> None:
        self._before.append(self._claude)
        self._claude = self.llm._client = client(self.config, self.kit.spending, "Talking")
        self._minds[self.config.model] = self.config.mind
        self.llm._settings.model = self.config.model
        self.make_room(always=True)

    def weigh(self) -> None:
        if self.written:
            self.llm._settings.effort = self.config.effort

    def new_key(self, key: str) -> None:
        if translator := getattr(self._claude, "translator", None):
            translator.key = key

    def fault(self, frame: ErrorFrame) -> str:
        return self.config.mind if frame.processor is self.llm else self.config.speech if frame.processor and frame.processor in (self.tts, self.ears) else ""

    def explain(self, error: str, fault: str = "") -> str:
        return explain_error(error, MINDS[self.config.mind].name, SPEECH[self.config.speech], MINDS[fault].name if fault in MINDS else SPEECH.get(fault, ""))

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
        self.kit.said, self.kit.outside = text, False
        task = asyncio.create_task(self._act_on(text))
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def _act_on(self, text: str) -> None:
        if self.kit.hands.going and STOP.fullmatch(text):
            await self.kit.hands.stop()
        elif self.kit.browser.going and STOP.fullmatch(text):
            await self.kit.browser.stop()
        elif not await self.kit.approvals.heard(text) and LEAVE_IT.fullmatch(text) and await self.kit.work.stop():
            await self.note("The user stopped what you were doing. Nothing came of it.", ours=True)

    @property
    def resting(self) -> str:
        return "working" if self.kit.work.going else "asleep" if self.written else "listening"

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
        self.own.started()
        self.touch()
        await self.hub.set_state("speaking")

    async def on_bot_stopped(self) -> None:
        self.bot_speaking = False
        self.own.stopped()
        self.touch()
        if self._ending:
            await self.stop()
        else:
            await self.hub.set_state(self.resting)

    async def _again(self, text: str, tapped: bool, partly: bool) -> None:
        if not self.said:
            self.said.append(text)
            self.kit.said, self.kit.outside = "" if tapped else text, tapped or self.memory.did_since
            self.kit.tainted = self.kit.tainted or tapped
        await self.hub.set_state("thinking")
        note = "Something went wrong before your last answer was whole. Answer their last message again, from the start." if partly else ""
        told = [{"role": "developer", "content": one} for one in (self.kit.work.still(), note) if one]
        await self.worker.queue_frames([InterruptionFrame(), LLMMessagesAppendFrame(messages=told, run_llm=True) if told else LLMRunFrame()])

    async def say_typed(self, text: str, tapped: bool = False, n: str = "", again: bool = False) -> None:
        self.touch()
        self._hush()
        self.typed, self._ending, self.unsure = True, False, False
        self.kit.aloud = self.written
        self.answers.turn()
        self._typed_over = self._answering
        tapped = tapped or again and self.memory.was_tapped(text)
        if again and (left := self.memory.unanswered(text)):
            await self._again(text, tapped, left == "partly")
            return
        self.memory.add("User", text, given=not tapped)
        self.said.append(text)
        if tapped:
            self.kit.said, self.kit.outside, self.kit.tainted = "", True, True
        else:
            self.hear(text)
        await self.hub.send("user_text", text=text, final=True, **({"n": n} if n else {}))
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
        self.kit.outside = self.kit.tainted = True
        if not self.bot_speaking:
            await self.hub.set_state("thinking")
        await self.worker.queue_frames(
            [LLMMessagesAppendFrame(messages=[{"role": "developer", "content": note}], run_llm=True)]
        )

    async def note(self, note: str, ours: bool = False) -> None:
        if not ours:
            self.kit.outside = self.kit.tainted = True
        await self.worker.queue_frames(
            [LLMMessagesAppendFrame(messages=[{"role": "developer", "content": note}], run_llm=False)]
        )

    async def speak(self, text: str) -> None:
        self.touch()
        if self.written:
            await self.hub.send("eevee_text", text=text, written=True)
            await self.hub.send("eevee_line", text=text)
            self.memory.add("Eevee", text)
            return
        await self.worker.queue_frames([TTSSpeakFrame(text)])

    def _timed(self) -> UserBotLatencyObserver:
        watch = UserBotLatencyObserver()

        @watch.event_handler("on_latency_breakdown")
        async def _(_watch, parts):
            logger.info(f"time to answer: {'; '.join(line.strip() for line in parts.turn_contribution_lines())}")

        return watch

    def _say_plainly(self, text: str) -> None:
        async def say() -> None:
            self.own.says(text)
            await self.hub.send("say", text=text)
            await self.on_bot_started()
            await asyncio.sleep(1 + len(text) / 14)
            await self.on_bot_stopped()

        if self._plain:
            self._plain.cancel()
        self._plain = asyncio.create_task(say())

    def _end_deaf(self) -> None:
        self._ending = True
        self._say_plainly(self.told or explain_error("connect"))

    def _hush(self) -> None:
        if self._plain and not self._plain.done():
            self._plain.cancel()
            self.bot_speaking = False
            self.own.stopped()
        self._plain = None

    async def aside(self, text: str, shows: bool = True) -> None:
        self.touch()
        if self.written:
            return
        if shows:
            await self.hub.send("eevee_text", text=text)
        if self.voiceless:
            self._say_plainly(text)
            return
        await self.worker.queue_frames([TTSSpeakFrame(text, append_to_context=False)])

    async def interrupt(self) -> None:
        self.touch()
        self._hush()
        self.answers.turn()
        await self.worker.queue_frames([InterruptionFrame()])
        await self.hub.set_state(self.resting)

    async def stop(self) -> None:
        self.stopping = True
        await self.worker.cancel()

    def ready(self) -> None:
        self._ready = True
        self.touch()
        if self._called:
            self.answers.woken()
        if not self.written and self.config.mind == "claude":
            task = asyncio.create_task(self._warm())
            self._tasks.add(task)
            task.add_done_callback(self._tasks.discard)

    async def _warm(self) -> None:
        with contextlib.suppress(Exception):
            await self._claude.with_options(max_retries=0, timeout=5).models.list(limit=1)

    async def _watch_idle(self) -> None:
        while True:
            await asyncio.sleep(0.5)
            quiet = time.monotonic() - self._touched
            if not self._ready and quiet < 30:
                continue
            waiting = self.hub.state in ("thinking", "working") and not self._ending
            if self._ending:
                limit = 6.0
            elif self.kit.work.going or self.kit.hands.going or self.kit.browser.going:
                limit = 200.0
            elif waiting or self.kit.lessons.going:
                limit = max(60.0, self.config.idle_secs)
            elif self.kit.approvals.waiting:
                limit = max(CARD_SECS, self.config.idle_secs)
            else:
                limit = WRITTEN_IDLE if self.written else self.config.idle_secs
            if not self.bot_speaking and quiet > limit and not self._ending and not getattr(self.ears, "connected", True):
                self._end_deaf()
                continue
            if not self.bot_speaking and quiet > limit:
                logger.info(f"going to sleep after {quiet:.0f}s of quiet")
                await self.stop()
                return

    async def run(self) -> None:
        self._ready = False
        self.touch()
        if not self.written:
            await self.hub.set_state("listening")
        watcher = asyncio.create_task(self._watch_idle())
        runner = WorkerRunner(handle_sigint=False, handle_sigterm=False)
        try:
            await runner.add_workers(self.worker)
            await runner.run()
        finally:
            watcher.cancel()
            self._hush()
            self.answers.close()
            for one in (self._claude, *self._before):
                await one.close()
