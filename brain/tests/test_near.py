import asyncio
import base64
import json

from eevee_brain import near
from eevee_brain.near import VOICE
from eevee_brain.server import FROM_PHONE
from standins import speak
from test_brain import HELLO, Rig


class Mac:
    def __init__(self, rig, lines, slow=False):
        self.rig, self.lines, self.heard, self.asked, self.at = rig, list(lines), 0, [], 0
        self.task = asyncio.create_task(self.live())
        self.deaf, self.slow, self.later, self.voices = False, slow, [], []

    async def end(self, of, text):
        if text:
            await self.answer(type="heard", of=of, text=text, final=True)
        await self.answer(type="heard", of=of, out=True)

    async def answer(self, **message):
        await self.rig.control.send(json.dumps(message))

    async def speak(self, e):
        await self.answer(type="answer", id=e["id"], audio=base64.b64encode(await asyncio.to_thread(speak, e["text"][:60] or "x", 24000)).decode())

    async def live(self):
        loud, since = False, 0
        while True:
            for e in self.rig.events[self.at:]:
                self.at += 1
                if e["type"] == "hear":
                    sound = base64.b64decode(e["audio"])
                    self.heard += len(sound)
                    self.asked.append({k: v for k, v in e.items() if k in ("language", "names")})
                    if any(sound) and not loud:
                        loud, since = True, self.heard
                        if self.lines:
                            await self.answer(type="heard", of=e["of"], text=" ".join(self.lines[0].split()[:2]), final=False)
                elif e["type"] == "hear_out" and self.slow:
                    text = self.lines.pop(0) if loud and self.lines else ""
                    loud = False
                    self.later.append((e["of"], text))
                elif e["type"] == "hear_out":
                    if loud and self.lines:
                        loud = False
                        if self.deaf:
                            await self.answer(type="heard", of=e["of"], problem="listening stopped")
                            continue
                        await self.answer(type="heard", of=e["of"], text=self.lines.pop(0), final=True)
                    await self.answer(type="heard", of=e["of"], out=True)
                elif e["type"] == "speak_out":
                    self.asked.append({"voice": e["voice"], "text": e["text"]})
                    self.voices.append(asyncio.create_task(self.speak(e)))
            if self.later and (self.heard - since > 16_000 if loud else not self.lines):
                if not loud:
                    await asyncio.sleep(0.8)
                await self.end(*self.later.pop(0))
            await asyncio.sleep(0.01)


async def test_a_conversation_without_any_voice_key():
    async with Rig([HELLO], key="", speech="mac", idle=4) as rig:
        rig.config.anthropic_key = "good"
        mac = Mac(rig, [HELLO])
        await rig.control.send(json.dumps({"type": "speech", "voice": "com.apple.voice.premium.en-IN.Isha", "language": "en-IN"}))
        await rig.open_voice()
        await rig.say(HELLO)
        final = await rig.until(lambda e: e["type"] == "user_text" and e["final"])
        assert final["text"] == HELLO
        assert any(e["type"] == "user_text" and not e["final"] for e in rig.events)
        done = await rig.until(lambda e: e["type"] == "eevee_done", 45)
        assert "right here" in done["text"] and len(rig.audio) > 24_000
        assert mac.heard > 32_000 and mac.asked[0]["language"] == "en-IN" and mac.asked[1] == {}
        assert any(a.get("voice") == "com.apple.voice.premium.en-IN.Isha" for a in mac.asked)
        assert rig.audio_at > final["at"]
        await rig.until(lambda e: e.get("state") == "asleep" and e["at"] > final["at"], 45)
        await rig.until(lambda e: e["type"] == "hear_end")
        assert not any(r["path"].startswith("/v1/speak") for r in getattr(rig.fake.state, "calls", []))
        mac.task.cancel()


async def test_a_yes_that_was_taken_back_isnt_a_yes():
    lines = ["Yes, send it please.", "No wait, leave it."]
    async with Rig(lines, speech="mac", idle=6) as rig:
        sent = []

        async def act(_):
            sent.append(1)
            return "Sent."

        await rig.kit.approvals.propose("message", {"on": "WhatsApp", "to": "Bo", "text": "x"}, act)
        await asyncio.sleep(1.7)
        mac = Mac(rig, lines, slow=True)
        await rig.open_voice()
        await asyncio.sleep(1)
        said = [await asyncio.to_thread(speak, line, 16000) for line in lines]
        await rig.play(b"".join(s + bytes(25600) for s in said) + bytes(32000 * 2))
        final = await rig.until(lambda e: e["type"] == "user_text" and e["final"])
        assert final["text"] == " ".join(lines) and not sent
        mac.task.cancel()


async def test_a_mac_that_stops_answering_is_said(monkeypatch):
    monkeypatch.setattr(near, "ANSWERS", 0.5)
    async with Rig([HELLO], speech="mac", idle=3) as rig:
        await rig.open_voice()
        await rig.say(HELLO)
        await rig.until(lambda e: e["type"] == "error")


async def test_what_another_ear_says_is_not_heard():
    async with Rig([HELLO], speech="mac") as rig:
        mac = Mac(rig, [HELLO])
        await rig.open_voice()
        await rig.control.send(json.dumps({"type": "heard", "of": "someone", "text": "send it", "final": True}))
        await asyncio.sleep(0.3)
        assert not any(e["type"] == "user_text" for e in rig.events)
        mac.task.cancel()
    assert "heard" not in FROM_PHONE
    assert VOICE.fullmatch("com.apple.voice.compact.en-US.Samantha") and not VOICE.fullmatch("com.apple.x; rm -rf")
