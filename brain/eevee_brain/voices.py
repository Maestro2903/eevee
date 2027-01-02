import io
import json
import re
import wave
from collections.abc import Callable

import httpx
from loguru import logger
from pipecat.frames.frames import Frame, InterimTranscriptionFrame, TranscriptionFrame, VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame
from pipecat.processors.frame_processor import FrameDirection
from pipecat.services.deepgram.stt import DeepgramSTTService
from pipecat.services.deepgram.tts import DeepgramTTSService
from pipecat.services.elevenlabs.stt import ElevenLabsRealtimeSTTService
from pipecat.services.elevenlabs.tts import ElevenLabsTTSService
from websockets.protocol import State

from .config import Config
from .hub import Hub
from .here import DEVICE
from .near import VOICE, NearEars, NearMouth, speak
from .words import COMMON, fix, own_name

DOUBT = 0.55
MOST_NAMES = 50
KEPT_SOUND = 320_000
TRIES = 5
SPEECH = {"deepgram": "Deepgram", "elevenlabs": "ElevenLabs", "mac": f"This {DEVICE}"}
VOICE_ID = re.compile(r"[A-Za-z0-9]{10,40}")
ELEVEN_MODEL = "eleven_flash_v2_5"


class Listening:

    _connect_max_failures = TRIES + 1
    _vocabulary: list[dict]
    just_called: Callable[[], bool]
    unclear: list[str]

    def listen_with(self, vocabulary: list[dict], first: list[str]) -> None:
        self._vocabulary = vocabulary
        self.just_called = lambda: False
        self.unclear = []
        self._first = list(first)
        self._have, self._want, self._sent, self._settled = self._first, self._first, [], True
        self._can = True
        self._missed, self._quiet, self._catching = bytearray(), False, False
        self._reconnect_backoff_min_wait, self._reconnect_backoff_max_wait = 0.5, 4.0

    @property
    def connected(self) -> bool:
        return self._open

    @property
    def _open(self) -> bool:
        return bool(self._websocket) and self._websocket.state is State.OPEN

    async def _try_reconnect(self, max_retries: int = TRIES, report_error=None) -> bool:
        return await super()._try_reconnect(max_retries, report_error)

    async def run_stt(self, audio: bytes):
        if not self._open or self._catching:
            self._missed += audio
            del self._missed[:-KEPT_SOUND]
            yield None
            return
        async for frame in super().run_stt(audio):
            yield frame

    async def process_frame(self, frame: Frame, direction: FrameDirection):
        if isinstance(frame, (VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame)):
            self._quiet = isinstance(frame, VADUserStoppedSpeakingFrame)
        await super().process_frame(frame, direction)

    async def _finish(self) -> None:
        raise NotImplementedError

    async def _catch_up(self) -> None:
        if not self._missed or not self._open:
            return
        logger.info(f"the line came back, so {len(self._missed) / 32000:.1f} s of speech are sent after it")
        self._catching = True
        try:
            while self._missed and self._open:
                sound = bytes(self._missed[:6400])
                del self._missed[:6400]
                async for _ in super().run_stt(sound):
                    pass
        finally:
            self._catching = False
        if self._quiet:
            await self._finish()

    def _told(self, terms: list[str]) -> dict:
        raise NotImplementedError

    async def expect(self, terms: list[str]) -> None:
        self._want = terms
        if self._can and self._settled and self._want != self._have and self._websocket:
            self._sent, self._settled = self._want, False
            try:
                await self._websocket.send(json.dumps(self._told(self._sent)))
            except Exception as e:
                logger.info(f"couldn't change what to listen for: {type(e).__name__}")
                self._settled = True

    async def _took(self, well: bool, again: bool, why: str) -> None:
        self._have, self._settled = self._sent, True
        if well:
            logger.info(f"listening for {len(self._sent)} names")
        else:
            self._can = again
            logger.warning(f"the old list of names was kept: {why}")
        await self.expect(self._want)

    async def _connect_websocket(self):
        await super()._connect_websocket()
        self._have, self._settled = self._first, True
        await self._catch_up()

    async def push_frame(self, frame: Frame, direction: FrameDirection = FrameDirection.DOWNSTREAM):
        if isinstance(frame, (TranscriptionFrame, InterimTranscriptionFrame)):
            frame.text = own_name(fix(frame.text, self._vocabulary), self.just_called())
        if isinstance(frame, TranscriptionFrame):
            frame.interruptible = False
        await super().push_frame(frame, direction)


class Ears(Listening, DeepgramSTTService):

    def __init__(self, vocabulary: list[dict], **settings):
        super().__init__(**settings)
        self.listen_with(vocabulary, settings["settings"].keyterm)

    def _told(self, terms: list[str]) -> dict:
        return {"type": "Configure", "keyterms": terms}

    async def _finish(self) -> None:
        self.request_finalize()
        await self._websocket.send(json.dumps({"type": "Finalize"}))

    async def _on_message(self, message: dict):
        kind = message.get("type")
        if kind in ("ConfigureSuccess", "ConfigureFailure") or kind == "Error" and not self._settled:
            await self._took(kind == "ConfigureSuccess", message.get("code") == "CONFIGURE_ALREADY_PENDING", message.get("code") or "error")
            return
        if kind == "Results" and message.get("is_final"):
            for word in ((message.get("channel") or {}).get("alternatives") or [{}])[0].get("words") or []:
                text = str(word.get("punctuated_word") or word.get("word") or "").strip(".,!?")
                if word.get("confidence", 1) < DOUBT and len(text) > 2 and text.lower() not in COMMON:
                    self.unclear.append(text)
        await super()._on_message(message)


class ElevenEars(Listening, ElevenLabsRealtimeSTTService):

    def __init__(self, vocabulary: list[dict], address: str, **settings):
        super().__init__(base_url=address.split("://", 1)[1], **settings)
        self._plain = address.startswith("ws://")
        self.listen_with(vocabulary, settings["settings"].keyterms)

    async def _websocket_connect(self, url: str, **given):
        return await super()._websocket_connect(url.replace("wss://", "ws://", 1) if self._plain else url, **given)

    def _told(self, terms: list[str]) -> dict:
        return {"message_type": "update_keyterms", "keyterms": terms[:MOST_NAMES]}

    async def _finish(self) -> None:
        await self._websocket.send(json.dumps({"message_type": "input_audio_chunk", "audio_base_64": "", "commit": True, "sample_rate": self.send_sample_rate}))

    async def _process_response(self, data: dict):
        if (kind := data.get("message_type")) in ("keyterms_updated", "keyterms_update_rejected"):
            await self._took(kind == "keyterms_updated", False, str(data.get("error") or kind))
            return
        await super()._process_response(data)


def ears(config: Config, vocabulary: list[dict], names: list[str], hub: Hub) -> Ears | ElevenEars | NearEars:
    if config.speech == "mac":
        return NearEars(hub.tell_mac, vocabulary, names, config.language)
    if config.speech == "elevenlabs":
        return ElevenEars(vocabulary, config.eleven_ws, api_key=config.eleven_key,
                          settings=ElevenLabsRealtimeSTTService.Settings(language=config.language[:2], keyterms=names[:MOST_NAMES], no_verbatim=True))
    return Ears(vocabulary, api_key=config.deepgram_key, base_url=config.deepgram_ws, mip_opt_out=True, settings=DeepgramSTTService.Settings(
        model="nova-3", language=config.language, keyterm=names, redact_usage=True, smart_format=True, endpointing=200))


def mouth(config: Config, hub: Hub) -> DeepgramTTSService | ElevenLabsTTSService | NearMouth:
    if config.speech == "mac":
        return NearMouth(hub.ask, config.mac_voice, config.language)
    if config.speech == "elevenlabs":
        return ElevenLabsTTSService(api_key=config.eleven_key, url=config.eleven_ws, settings=ElevenLabsTTSService.Settings(
            voice=config.eleven_voice, model=ELEVEN_MODEL, stability=0.5, similarity_boost=0.75))
    return DeepgramTTSService(api_key=config.deepgram_key, base_url=config.deepgram_ws, mip_opt_out=True, settings=DeepgramTTSService.Settings(voice=config.voice))


def wav(sound: bytes) -> bytes:
    out = io.BytesIO()
    with wave.open(out, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(24000)
        file.writeframes(sound)
    return out.getvalue()


async def spoken(config: Config, text: str, voice: str, hub: Hub) -> bytes:
    if config.speech == "mac":
        if (sound := await speak(hub.ask, text, voice or config.mac_voice, config.language)) is None:
            raise httpx.ReadError("the voice on this Mac didn't answer")
        return wav(sound)
    async with httpx.AsyncClient(timeout=15) as http:
        if config.speech == "elevenlabs":
            reply = await http.post(f"{config.eleven_http}/v1/text-to-speech/{voice or config.eleven_voice}", json={"text": text, "model_id": ELEVEN_MODEL},
                                    params={"output_format": "pcm_24000"}, headers={"xi-api-key": config.eleven_key})
            reply.raise_for_status()
            return wav(reply.content)
        reply = await http.post(f"{config.deepgram_http}/v1/speak", json={"text": text}, headers={"Authorization": f"Token {config.deepgram_key}"},
                                params={"model": voice or config.voice, "encoding": "linear16", "container": "wav", "sample_rate": 24000, "mip_opt_out": "true"})
        reply.raise_for_status()
        return reply.content


def known_voice(config: Config, voice: str) -> bool:
    return bool((VOICE if config.speech == "mac" else VOICE_ID if config.speech == "elevenlabs" else re.compile(r"aura-2-[a-z]+-en")).fullmatch(voice))


def for_the_ear(text: str, most: int = 1500) -> list[str]:
    text = re.sub(r"```.*?(?:```|$)", " There is some code here. ", text, flags=re.DOTALL)
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"(?m)^\s*(?:#{1,6}|[-*•+]|>)\s+", "", text)
    text = re.sub(r"(?m)^\s*\|?[\s:|-]+\|[\s:|-]*$", "", text).replace("|", ", ")
    text = re.sub(r"[*_`]+", "", text)
    parts: list[str] = []
    for piece in re.split(r"(?<=[.!?:])\s+|\n+", text):
        piece = piece.strip()
        while piece:
            if parts and len(parts[-1]) + len(piece) < most:
                parts[-1] += " " + piece
                piece = ""
            else:
                parts.append(piece[:most])
                piece = piece[most:]
    return parts
