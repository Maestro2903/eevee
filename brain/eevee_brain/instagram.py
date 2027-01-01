import asyncio
import contextlib
import json
import os
import re
import sys
import time
from pathlib import Path

from loguru import logger

from .approvals import ActionError
from .chats import Pace, choose, when
from .hub import Hub

LINK = [sys.executable, "-m", "eevee_brain.instagram_link"]
IDLE = 300.0
FRESH = 45.0
BACK_OFF = 6 * 3600
_UNSURE = "Instagram didn't confirm it. Check the chat before trying again, as it may have gone."
_CAREFUL = "Instagram asked for a break, so Eevee is leaving it alone for six hours. Open Instagram on your phone, and answer it if it asks whether that was you."


class Instagram:
    def __init__(self, hub: Hub, data_dir: str):
        self._hub, self._folder = hub, Path(data_dir) / "instagram"
        self._process: asyncio.subprocess.Process | None = None
        self._turn = asyncio.Lock()
        self._letting_go: asyncio.Task | None = None
        self._chats: list[dict] = []
        self._looked = 0.0
        self._count = 0
        self._pace = Pace(self._folder / "sent.json", "Instagram", hour=10, day=40)

    @property
    def connected(self) -> bool:
        return (self._folder / "session.json").exists()

    async def begin(self) -> None:
        await self.show()

    async def show(self, problem: str = "") -> None:
        name = ""
        with contextlib.suppress(OSError):
            name = (self._folder / "name").read_text()
        await self._hub.send("instagram", connected=self.connected, name=name, problem=problem)

    async def connect(self, session: str) -> None:
        if not re.fullmatch(r"\d+[\w%:.\-]{25,400}", session):
            await self.show("Instagram didn't finish signing in. Try again.")
            return
        self._folder.mkdir(parents=True, exist_ok=True)
        self._folder.chmod(0o700)
        try:
            done = await self._ask("sign_in", session=session)
        except ActionError as e:
            self._erase()
            await self.show(str(e))
            return
        (self._folder / "name").write_text(done.get("name") or "")
        await self.show()

    async def disconnect(self) -> None:
        with contextlib.suppress(ActionError):
            if self.connected:
                await asyncio.wait_for(self._ask("sign_out"), 15)
        await self.close()
        self._erase()
        await self.show()

    async def close(self) -> None:
        if self._letting_go:
            self._letting_go.cancel()
        process, self._process = self._process, None
        if process and process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                process.kill()
            await process.wait()

    def _erase(self) -> None:
        self._chats, self._looked = [], 0.0
        if self._folder.exists():
            for f in self._folder.iterdir():
                if f.name != "sent.json":
                    f.unlink()

    async def _ask(self, do: str, **what) -> dict:
        rest = self._folder / "rest_until"
        async with self._turn:
            with contextlib.suppress(OSError, ValueError):
                if time.time() < float(rest.read_text()) and do != "sign_out":
                    raise ActionError(_CAREFUL)
            if not self._process or self._process.returncode is not None:
                env = {k: v for k, v in os.environ.items() if k in ("HOME", "PATH", "TMPDIR", "LANG", "MallocSpaceEfficient")} | {"PYTHONPATH": str(Path(__file__).parent.parent)}
                self._process = await asyncio.create_subprocess_exec(
                    *LINK, str(self._folder), env=env, limit=1 << 24,
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                )
            if self._letting_go:
                self._letting_go.cancel()
            process = self._process
            self._count += 1
            process.stdin.write((json.dumps({"ask": self._count, "do": do, **what}) + "\n").encode())
            try:
                async with asyncio.timeout(60):
                    while True:
                        line = await process.stdout.readline()
                        if not line:
                            raise ActionError(_UNSURE if do == "send" else "Instagram's connection stopped. Try again.")
                        done = json.loads(line)
                        if done.get("ask") == self._count:
                            break
            except TimeoutError:
                process.kill()
                raise ActionError(_UNSURE if do == "send" else "Instagram took too long to answer.") from None
            self._letting_go = asyncio.create_task(self._let_go())
            match done.get("problem"):
                case None:
                    return done
                case "careful":
                    rest.write_text(str(time.time() + BACK_OFF))
                    logger.warning("Instagram asked for a break")
                    raise ActionError(_CAREFUL)
                case "signed_out":
                    self._erase()
                    problem = "Instagram signed Eevee out. Connect again in Settings, Accounts."
                    await self.show(problem)
                    raise ActionError(problem)
                case _:
                    raise ActionError("Instagram didn't send it." if do == "send" else "Instagram didn't take it back." if do == "unsend" else "Instagram didn't answer. It may have changed something.")

    async def _let_go(self) -> None:
        await asyncio.sleep(IDLE)
        if self._process and self._process.returncode is None:
            self._process.kill()

    async def _inbox(self) -> list[dict]:
        if not self.connected:
            raise ActionError("Instagram isn't connected. It's in Settings, Accounts.")
        if time.monotonic() - self._looked > FRESH or not self._chats:
            self._chats = (await self._ask("inbox"))["chats"]
            self._looked = time.monotonic()
        return self._chats

    async def visit(self) -> list[dict]:
        self._looked = 0.0
        return await self._inbox()

    async def find(self, person: str) -> list[tuple[str, str]]:
        chats = {c["id"]: c for c in await self._inbox()}
        hits = choose(person.lstrip("@"), {i: c["names"] for i, c in chats.items()}, {i: c["messages"][-1]["at"] for i, c in chats.items() if c["messages"]})
        return [(i, chats[i]["name"] + (", a group" if chats[i]["group"] else f" (@{chats[i]['user']})" if chats[i]["user"] else "")) for i in hits]

    async def read(self, chat: str) -> list[dict]:
        found = (await self._ask("read", chat=chat))["chat"]
        return [{"from": "the user" if m["mine"] else m["who"] or found["name"], "text": m["text"], "at": when(m["at"])} for m in found["messages"]]

    def people(self) -> list[str]:
        return [c["name"] for c in self._chats if not c["group"]]

    async def mine(self, chat: str) -> list[dict]:
        return [m for m in (await self._ask("read", chat=chat))["chat"]["messages"] if m["mine"]]

    async def unsend(self, chat: str, id_: str) -> None:
        await self._ask("unsend", chat=chat, id=id_)
        self._looked = 0.0

    async def sent(self, chat: str) -> list[str]:
        chats = sorted(await self._inbox(), key=lambda c: c["id"] == chat)
        return [m["text"][:400] for c in chats for m in c["messages"] if m["mine"] and not m["text"].startswith("[")][-25:]

    async def waiting(self) -> list[dict]:
        open_ = [c for c in await self._inbox() if c["messages"] and not c["messages"][-1]["mine"]]
        open_.sort(key=lambda c: -c["messages"][-1]["at"])
        return [{"chat": c["name"], "from": c["messages"][-1]["who"] or c["name"], "text": c["messages"][-1]["text"][:500], "at": when(c["messages"][-1]["at"])} for c in open_[:8]]

    async def send(self, chat: str, text: str) -> None:
        self._pace.check()
        self._pace.count()
        await self._ask("send", chat=chat, text=text)
        self._looked = 0.0
