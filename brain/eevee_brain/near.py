import asyncio
import base64
import itertools
import re
from collections.abc import AsyncGenerator, Awaitable, Callable
from typing import Any

from pipecat.frames.frames import CancelFrame, EndFrame, ErrorFrame, Frame, InterimTranscriptionFrame, TranscriptionFrame, TTSAudioRawFrame, VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame
from pipecat.processors.frame_processor import FrameDirection
from pipecat.services.settings import STTSettings, TTSSettings
from pipecat.services.stt_service import STTService
from pipecat.services.tts_service import TTSService
from pipecat.utils.time import time_now_iso8601

from .words import fix, own_name

AT_ONCE = 3200
RATE = 24_000
SPEAKING = 15.0
ANSWERS = 8.0
VOICE = re.compile(r"com\.apple\.[\w.-]{3,120}|windows\.[\w .()-]{2,80}")
_ids = itertools.count(1)


class NearEars(STTService):
    def __init__(self, tell: Callable[..., Awaitable[None]], vocabulary: list[dict], names: list[str], language: str):
        super().__init__(ttfs_p99_latency=0.6, settings=STTSettings(model="mac", language=language))
        self._tell, self._vocabulary, self._names, self._where = tell, vocabulary, list(names), language
        self.mark, self._sound, self._begun = f"ears-{next(_ids)}", bytearray(), False
        self.just_called: Callable[[], bool] = lambda: False
        self.unclear: list[str] = []
        self.connected = True
        self._speaking, self._owed, self._held = False, 0, ""
        self._clock: asyncio.Task | None = None

    def can_generate_metrics(self) -> bool:
        return True

    async def expect(self, terms: list[str]) -> None:
        if terms != self._names:
            self._names = list(terms)
            if self._begun:
                await self._tell("hear_names", of=self.mark, names=self._names)

    async def _hand(self, least: int) -> None:
        if len(self._sound) < least or not self._sound:
            return
        first = {} if self._begun else {"language": self._where, "names": self._names}
        self._begun = True
        sound, self._sound = bytes(self._sound), bytearray()
        await self._tell("hear", of=self.mark, audio=base64.b64encode(sound).decode(), **first)

    async def run_stt(self, audio: bytes) -> AsyncGenerator[Frame | None, None]:
        self._sound += audio
        await self._hand(AT_ONCE)
        yield None

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if isinstance(frame, VADUserStartedSpeakingFrame):
            self._speaking, self._finalize_requested, self._finalize_pending = True, False, False
        elif isinstance(frame, VADUserStoppedSpeakingFrame):
            self._speaking = False
            self.request_finalize()
            await self._hand(1)
            if self._begun:
                self._owed += 1
                await self._tell("hear_out", of=self.mark)
                self._wait()
        elif isinstance(frame, (EndFrame, CancelFrame)) and self._begun:
            self._begun = False
            self._wait(False)
            await self._tell("hear_end", of=self.mark)

    def _wait(self, on: bool = True) -> None:
        if self._clock:
            self._clock.cancel()
        self._clock = asyncio.create_task(self._lost()) if on else None

    async def _lost(self) -> None:
        await asyncio.sleep(ANSWERS)
        self._clock, self.connected = None, False
        await self.push_error(error_msg="mac: it stopped answering")

    async def came(self, message: dict) -> None:
        if message.get("of") != self.mark:
            return
        if why := message.get("problem"):
            self.connected = False
            await self.push_error(error_msg=f"mac: {str(why)[:200]}")
            return
        text = str(message.get("text") or "").strip()[:4000]
        if message.get("out") is True:
            self._owed = max(0, self._owed - 1)
            self._wait(self._owed > 0)
            if self._owed or self._speaking:
                return
            self.request_finalize()
            self.confirm_finalize()
            if whole := self._take():
                await self._push_transcription_runs([(None, whole)])
            else:
                await self._push_transcription_finalized()
        elif text and message.get("final") is True:
            self._held = f"{self._held} {text}".strip()
        elif text:
            await self.push_frame(InterimTranscriptionFrame(f"{self._held} {text}".strip(), self._user_id, time_now_iso8601()))

    def _take(self) -> str:
        held, self._held = self._held, ""
        return held

    async def push_frame(self, frame: Frame, direction: FrameDirection = FrameDirection.DOWNSTREAM):
        if isinstance(frame, (TranscriptionFrame, InterimTranscriptionFrame)):
            frame.text = own_name(fix(frame.text, self._vocabulary), self.just_called())
        if isinstance(frame, TranscriptionFrame):
            frame.interruptible = False
        await super().push_frame(frame, direction)


class NearMouth(TTSService):
    def __init__(self, ask: Callable[..., Awaitable[dict | None]], voice: str, language: str):
        super().__init__(push_start_frame=True, push_stop_frames=True, sample_rate=RATE, settings=TTSSettings(model="mac", voice=voice, language=language))
        self._ask, self._where = ask, language

    def can_generate_metrics(self) -> bool:
        return True

    async def run_tts(self, text: str, context_id: str) -> AsyncGenerator[Frame | None, None]:
        sound = await speak(self._ask, text, self._settings.voice, self._where)
        if sound is None:
            yield ErrorFrame("mac: the voice on this Mac didn't answer")
            return
        for at in range(0, len(sound), RATE // 5 * 2):
            yield TTSAudioRawFrame(sound[at:at + RATE // 5 * 2], RATE, 1, context_id=context_id)


async def speak(ask: Callable[..., Awaitable[dict | None]], text: str, voice: Any, language: str) -> bytes | None:
    answer = await ask("speak_out", SPEAKING, text=text[:3000], voice=voice or "", language=language) or {}
    try:
        sound = base64.b64decode(answer.get("audio") or "", validate=True)
    except (ValueError, TypeError):
        return None
    return sound[:len(sound) // 2 * 2] or None
