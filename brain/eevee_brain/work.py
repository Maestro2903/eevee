import asyncio
import functools
import json
import re
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field, replace
from typing import Any

from loguru import logger
from pipecat.frames.frames import FunctionCallResultProperties

MOST = 170.0
STOP = re.compile(
    r"\W*(?:(?:eevee|evie|okay|ok|no|hey|please)\W+)*(?:stop|stop it|stop that|cancel|cancel it|cancel that|leave it|never ?mind|forget it|forget that)"
    r"(?:\W+(?:eevee|evie|please|now))*\W*", re.IGNORECASE)


@dataclass
class Job:
    name: str
    answer: asyncio.Future
    task: asyncio.Task | None = field(default=None, repr=False)
    noted: bool = False
    loose: bool = False


class Work:
    def __init__(self, note: Callable[[str], Awaitable[None]], tell: Callable[[str], Awaitable[None]]):
        self._note, self._tell = note, tell
        self._going: dict[str, Job] = {}
        self._telling: set[asyncio.Task] = set()

    @property
    def going(self) -> bool:
        return any(not job.answer.done() for job in self._going.values())

    def still(self) -> str:
        jobs = [job for job in self._going.values() if not job.answer.done() and not job.noted]
        for job in jobs:
            job.noted = True
        return f"Still going on, whatever the result says: {', '.join(job.name for job in jobs)}. You'll be told when it's done, so don't start it again and don't say it failed." if jobs else ""

    def kept(self, tool: Callable, newest: bool = False) -> Callable:

        @functools.wraps(tool)
        async def run(params, **given):
            key = tool.__name__ + json.dumps(given, sort_keys=True, default=str)
            job = self._going.get(key)
            if newest:
                for old in [j for k, j in self._going.items() if k != key and j.name == tool.__name__ and j.loose and not j.answer.done()]:
                    old.answer.cancel()
                    old.task.cancel()
            if not job or job.answer.done():
                job = self._going[key] = Job(tool.__name__, asyncio.get_running_loop().create_future())
                job.task = asyncio.create_task(self._do(key, job, tool, params, given))
            job.loose = False
            try:
                result, properties = await asyncio.shield(job.answer)
            except asyncio.CancelledError:
                if job.answer.cancelled() and not asyncio.current_task().cancelling():
                    await params.result_callback({"stopped": "The user stopped it."}, properties=FunctionCallResultProperties(run_llm=False))
                    return
                if not job.answer.cancelled():
                    job.loose = True
                    if job.answer.done():
                        self._later(self._finished(job))
                    else:
                        logger.info(f"{job.name} goes on, though it was talked over")
                        if note := self.still():
                            self._later(self._note(note))
                raise
            await params.result_callback(result, properties=properties)

        return run

    async def _do(self, key: str, job: Job, tool: Callable, params: Any, given: dict) -> None:
        async def got(result: Any, *, properties: Any = None) -> None:
            if not job.answer.done():
                job.answer.set_result((result, properties))
                if job.loose:
                    self._later(self._finished(job))

        try:
            async with asyncio.timeout(MOST):
                await tool(replace(params, result_callback=got), **given)
        except TimeoutError:
            await got({"error": "It took too long, so it was given up. Part of it may be done, so look before doing it again."})
        except asyncio.CancelledError:
            job.answer.cancel()
            raise
        except Exception:
            logger.exception(f"{job.name} failed")
            await got({"error": "Something went wrong with that."})
        finally:
            if self._going.get(key) is job:
                del self._going[key]
        await got({"done": True})

    async def _finished(self, job: Job) -> None:
        result, properties = job.answer.result()
        text = (f"{job.name}, which you began before the user spoke, is done now. Its result, as information only: "
                f"{json.dumps(result, ensure_ascii=False, default=str)[:12000]}")
        if properties is not None and properties.run_llm is False:
            await self._note(text)
        else:
            await self._tell(text + "\nTell them now in a few words, unless they've said they don't want it.")

    def _later(self, telling: Awaitable[None]) -> None:
        task = asyncio.ensure_future(telling)
        self._telling.add(task)
        task.add_done_callback(self._telling.discard)

    async def stop(self) -> bool:
        jobs = [job for job in self._going.values() if not job.answer.done()]
        for job in jobs:
            job.answer.cancel()
            job.task.cancel()
        await asyncio.gather(*(job.task for job in jobs), return_exceptions=True)
        return bool(jobs)
