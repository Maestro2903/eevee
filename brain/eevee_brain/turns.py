import functools
import json
from collections.abc import Callable
from dataclasses import dataclass, replace
from types import SimpleNamespace
from typing import Any

from loguru import logger
from pipecat.frames.frames import FunctionCallResultProperties
from pipecat.services.anthropic.llm import AnthropicLLMService
from pipecat.services.llm_service import FunctionCallFromLLM

DECLINED = "I can't help with that one."
CUT = "That's as far as I got. Say go on if you want the rest."


@dataclass
class Batch:
    left: int
    wants: bool = False


class Talker(AnthropicLLMService):
    def __init__(self, **given: Any):
        super().__init__(**given)
        self._calls: list[dict] = []
        self._batches: dict[str, Batch] = {}

    async def _create_message_stream(self, api_call, params):
        return self._watched(await super()._create_message_stream(api_call, params))

    async def _watched(self, stream):
        self._calls, blocks, spoke = [], {}, False
        async for event in stream:
            if event.type == "content_block_start" and event.content_block.type == "tool_use":
                blocks[event.index] = {"id": event.content_block.id, "name": event.content_block.name, "said": ""}
            elif event.type == "content_block_delta" and event.index in blocks and hasattr(event.delta, "partial_json"):
                blocks[event.index]["said"] += event.delta.partial_json
            elif event.type == "content_block_delta" and getattr(event.delta, "text", ""):
                spoke = True
            elif event.type == "message_delta":
                why = event.delta.stop_reason
                if why == "tool_use":
                    self._calls = [b for _, b in sorted(blocks.items())]
                if line := {"refusal": DECLINED, "max_tokens": CUT, "model_context_window_exceeded": CUT}.get(why):
                    yield SimpleNamespace(type="content_block_delta", index=-1, delta=SimpleNamespace(text=f"{' ' if spoke else ''}{line}"))
            yield event

    async def run_function_calls(self, function_calls):
        if function_calls and len(self._calls) > 1:
            kept = []
            for c in self._calls:
                try:
                    given = json.loads(c["said"]) if c["said"] else {}
                except ValueError:
                    logger.warning(f"a call of {c['name']} came broken, so it was left out")
                    continue
                kept.append(FunctionCallFromLLM(context=function_calls[0].context, tool_call_id=c["id"], function_name=c["name"], arguments=given))
            if not kept:
                raise ValueError("no call came whole")
            function_calls = kept
            batch = Batch(len(kept))
            self._batches = {c.tool_call_id: batch for c in kept}
        else:
            self._batches = {}
        self._calls = []
        await super().run_function_calls(function_calls)

    def together(self, tool: Callable) -> Callable:

        @functools.wraps(tool)
        async def run(params, **given):
            batch = self._batches.get(params.tool_call_id)
            if not batch:
                return await tool(params, **given)

            async def result(value: Any, *, properties: FunctionCallResultProperties | None = None) -> None:
                batch.left -= 1
                if properties is None or properties.run_llm is not False:
                    batch.wants = True
                elif batch.left <= 0 and batch.wants:
                    properties = replace(properties, run_llm=True)
                await params.result_callback(value, properties=properties)

            await tool(replace(params, result_callback=result), **given)

        return run
