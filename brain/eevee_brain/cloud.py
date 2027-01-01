import asyncio
import contextlib
import json
import re
from collections.abc import Awaitable, Callable
from typing import Any

import httpx
from loguru import logger

from . import minds, store
from .agent import JobError
from .hub import Hub, Place, its_talk, within
from .knowledge import Knowledge
from .spending import SEARCH, Spending, price

SOON, LATER = 6, 90
ID = re.compile(r"[0-9a-f-]{36}")


class Cloud:
    def __init__(self, url: str, key: str, on: bool, hub: Hub, knowledge: Knowledge, spending: Spending, done: Callable[[str, str], Awaitable[None]],
                 mind: str = minds.CLAUDE):
        self.on, self.mind = bool(on and url and key), mind
        self._hub, self._k, self._spending, self._done = hub, knowledge, spending, done
        self._client = httpx.AsyncClient(base_url=url or "http://127.0.0.1", headers={"Authorization": f"Bearer {key}"}, timeout=20)
        self._watching: asyncio.Task | None = None
        self._look = asyncio.Event()
        self._shown: dict[str, dict] = {}
        self._saved: dict[str, str] = {}
        self._file = knowledge.data / "cloud-jobs.json"
        self._talks: dict[str, int] = {}
        with contextlib.suppress(OSError, ValueError, AttributeError):
            self._talks = {str(i): talk for i, talk in json.loads(self._file.read_text()).items() if isinstance(talk, int)}

    def _belongs(self, id_: str, talk: int | None) -> None:
        if talk == self._talks.get(id_):
            return
        if talk:
            self._talks[id_] = talk
        else:
            del self._talks[id_]
        store.write(self._file, json.dumps(self._talks))

    def _place(self, id_: str) -> Place | None:
        return Place(self._talks[id_]) if id_ in self._talks else None

    async def _ask(self, method: str, path: str = "/jobs", **more: Any) -> dict:
        try:
            reply = await self._client.request(method, path, **more)
            given = reply.json()
        except (httpx.HTTPError, ValueError) as e:
            raise JobError("Cloudflare couldn't be reached.") from e
        if reply.is_error:
            raise JobError(str(given.get("problem") or "Cloudflare refused that. Set the relay up again in Settings, under Models and keys."))
        return given

    def begin(self) -> None:
        if self.on and self._watching is None:
            self._watching = asyncio.create_task(self._watch())

    async def start(self, title: str, task: str, pages: list[str] | None = None) -> None:
        if not self.on:
            raise JobError("Cloud agents aren't set up. The user can turn them on in Settings, under iPhone, Cloud agents.")
        id_ = (await self._ask("POST", json={"title": title, "task": task[:8000], "pages": pages or []}))["id"]
        self._belongs(id_, its_talk())
        await self._show({"id": id_, "title": title, "status": "working", "step": "Getting started"})
        self.begin()
        self._look.set()

    async def cancel(self, card: str) -> None:
        id_ = card.removeprefix("cloud-")
        if ID.fullmatch(id_):
            await self._ask("DELETE", f"/jobs/{id_}")
            self._shown.pop(id_, None)
            self._belongs(id_, None)
            await self._hub.send("card_removed", id=card)

    async def allow(self, phones: list[dict[str, str]]) -> bool:
        with contextlib.suppress(JobError):
            await self._ask("PUT", "/jobs/phones", json={"phones": phones})
            return True
        return False

    async def close(self) -> None:
        if self._watching:
            self._watching.cancel()
            await asyncio.gather(self._watching, return_exceptions=True)
        await self._client.aclose()

    async def _watch(self) -> None:
        while True:
            busy = bool(self._shown)
            try:
                busy = await self._collect()
            except JobError as e:
                logger.debug(f"cloud jobs: {e}")
            except Exception:
                logger.exception("a cloud job couldn't be collected")
            self._look.clear()
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self._look.wait(), SOON if busy else LATER)

    async def _collect(self) -> bool:
        known = set(self._talks)
        jobs = (await self._ask("GET")).get("jobs", [])
        for id_ in known - {j["id"] for j in jobs}:
            self._belongs(id_, None)
        for id_ in set(self._shown) - {j["id"] for j in jobs}:
            del self._shown[id_]
            await self._hub.send("card_removed", id=f"cloud-{id_}")
        for job in jobs:
            if job["status"] == "working":
                await self._show(job)
                continue
            documents = []
            if job["status"] == "done" and job["body"]:
                if job["id"] not in self._saved:
                    self._saved[job["id"]] = str(await self._k.run(self._k.save_document, job["title"], f"{job['summary']}\n\n{job['body']}"))
                documents = [self._saved[job["id"]]]
            await self._ask("DELETE", f"/jobs/{job['id']}")
            self._saved.pop(job["id"], None)
            self._count(job.get("used") or {})
            with within(self._place(job["id"])):
                await self._show(job, documents=documents)
                self._shown.pop(job["id"], None)
                await self._done(job["title"], job["summary"] if job["status"] == "done" else f"It didn't work. {job['summary']}")
            self._belongs(job["id"], None)
        return any(j["status"] == "working" for j in jobs)

    async def _show(self, job: dict, **more: Any) -> None:
        now = {
            "title": job["title"], "status": job["status"], "step": job.get("step", ""), "summary": job.get("summary", ""), "body": job.get("body", ""),
            "helpers": job.get("helpers", []), "cost": round(self._cost(job.get("used") or {}), 4), "where": "cloud", **more,
        }
        if self._shown.get(job["id"]) != now:
            self._shown[job["id"]] = now
            await self._hub.card(f"cloud-{job['id']}", "task", **now)

    @staticmethod
    def _cost(used: dict[str, dict]) -> float:
        return sum((minds.cost(u["mind"], m, u) or 0) if u.get("mind") in minds.MINDS
                   else (price(m, u["new"], u["kept"], u["again"], u["written"]) or 0) + u.get("searches", 0) * SEARCH for m, u in used.items())

    def _count(self, used: dict[str, dict]) -> None:
        for model, u in used.items():
            if u.get("mind") in minds.MINDS:
                self._spending.minded(u["mind"], model, {k: u[k] for k in ("new", "again", "written", "cost") if k in u}, "Cloud agents")
                continue
            self._spending.tokens(model, u["new"], u["kept"], u["again"], u["written"], "Cloud agents")
            self._spending.searched(u.get("searches", 0), "Cloud agents")
