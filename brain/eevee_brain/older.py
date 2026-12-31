import re
from typing import Any

from anthropic import AsyncAnthropic

_NAME = re.compile(r"claude-(?:[a-z]+-)?(\d{1,2})(?:[-.](\d{1,2}))?(?![\d])")
_TOOLS = {"web_search_": "web_search_20250305", "web_fetch_": "web_fetch_20250910"}


def is_older(model: str) -> bool:
    m = _NAME.search(model)
    return bool(m) and (int(m[1]), int(m[2] or 0)) < (4, 6)


EFFORTS = ("low", "medium", "high")
_WEIGHS = re.compile(r"(?:^|/)(?:gpt-(?:[5-9]|\d\d)|o\d|gpt-oss|gemini-(?:2\.5|[3-9]|\d\d))")


def takes_effort(model: str) -> bool:
    return not is_older(model) if "claude-" in model else bool(_WEIGHS.search(model))


def fitted(body: dict[str, Any]) -> dict[str, Any]:
    if not is_older(str(body.get("model", ""))):
        return body
    body = dict(body)
    if (body.get("thinking") or {}).get("type") == "adaptive":
        del body["thinking"]
    if "output_config" in body:
        body["output_config"] = {k: v for k, v in (body["output_config"] or {}).items() if k != "effort"}
        if not body["output_config"]:
            del body["output_config"]
    body.pop("fallbacks", None)
    if body.get("tools"):
        body["tools"] = [_older_tool(t) for t in body["tools"]]
    return body


def _older_tool(tool: Any) -> Any:
    kind = str(tool.get("type", "")) if isinstance(tool, dict) else ""
    new = next((older for start, older in _TOOLS.items() if kind.startswith(start)), None)
    return {**{k: v for k, v in tool.items() if k != "allowed_callers"}, "type": new} if new else tool


class Fitted(AsyncAnthropic):
    async def _prepare_options(self, options: Any) -> Any:
        options = await super()._prepare_options(options)
        if isinstance(options.json_data, dict):
            options.json_data = fitted(options.json_data)
        return options
