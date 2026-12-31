import re

from anthropic import AsyncAnthropic

from .approvals import ActionError
from .spending import paying_for

MOST = 60_000

_RULES = """\
You make one small interactive card that appears inside a chat with Eevee, an assistant on the user's Mac and iPhone. You get what it should do and the data it needs. \
Answer with an HTML fragment and nothing else: no explanation, no markdown fence, no <html>, <head> or <body>.

Where it runs:
- A sealed page without internet. No external scripts, styles, fonts, pictures or requests, and no storage. Everything it needs is in the fragment, with plain JavaScript in one <script> at the end.
- Width is 280 to 860 pixels and can change. Height grows with the content by itself, so never set a fixed height on the whole, never use 100vh, and never make the whole thing scroll.
- eevee.ask("...") puts a question into the user's message box, for a button that asks Eevee more. Use it at most once, and only when it helps.

How it looks:
- It sits on a card already, with its title above. Start with the content: no title, no introduction, no outer box, no explanation of how to use it.
- Colours only from these variables, which follow light and dark: --text, --muted, --page, --soft (filled areas), --line (borders), --marker (the one accent), --on-marker (text on the accent), \
--good, --bad, and --c1 to --c6 for data. Never a colour of your own, no gradients, no shadows, no emoji.
- The font is set. Text is 15px, small text 13px, one large number at most 34px, weights 400 and 600. Corners 12px. Space in steps of 4px, generous between groups.
- Buttons, ranges, selects, text fields, checkboxes and tables are styled already. A button for the main action has class="main".
- Charts are inline SVG with a viewBox, text at least 12px at the smallest width, and units on the axes.

How it works:
- It shows a useful result at once, before anything is touched, and updates while a control moves. Every control has a visible label and shows its value with its unit.
- Get the maths right, guard against empty or impossible input, and format numbers with toLocaleString.
- Put labels and data in with textContent. Works with touch, mouse and keyboard, with nothing smaller than 40px to press.
- If it moves, it moves because of a touch, or can be paused, and it respects prefers-reduced-motion."""

_OUT = re.compile(r"""(?:\bsrc|\bhref|\baction|\bposter|\bsrcset)\s*=\s*["']?\s*(?:https?:)?//|@import|url\(\s*["']?(?:https?:)?//|\bfetch\s*\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|\bimport\s*\(|<\s*(?:iframe|object|embed|base|meta|link)\b""", re.IGNORECASE)


def tidy(text: str) -> str:
    text = text.strip()
    if m := re.search(r"```(?:html)?\s*\n(.*?)\n?```", text, re.DOTALL):
        text = m[1]
    text = re.sub(r"<!doctype[^>]*>|</?(?:html|head|body)\b[^>]*>", "", text, flags=re.IGNORECASE)
    return text.strip()


def problem(html: str) -> str:
    if len(html) < 40 or "<" not in html:
        return "it was empty"
    if len(html) > MOST:
        return f"it was {len(html)} letters long, and {MOST} is the most"
    if m := _OUT.search(html):
        return f"it reaches outside with “{m[0].strip()[:40]}”, and the page has no internet"
    if html.lower().count("<script") != html.lower().count("</script"):
        return "a script wasn't closed"
    return ""


async def make(client: AsyncAnthropic, model: str, title: str, what: str, before: str = "") -> str:
    asked = f"Title, shown above it: {title}\n\nWhat it should do, and its data:\n{what}"
    if before:
        asked += f"\n\nThe card as it is now. Change what was asked and keep the rest:\n{before}"
    messages: list[dict] = [{"role": "user", "content": asked}]
    wrong = ""
    for _ in range(2):
        with paying_for("Interactive cards"):
            reply = await client.messages.create(model=model, max_tokens=20_000, system=_RULES, output_config={"effort": "medium"}, messages=messages)
        if reply.stop_reason == "refusal":
            raise ActionError("The AI declined to make that.")
        html = tidy("".join(b.text for b in reply.content if b.type == "text"))
        wrong = "it was cut off" if reply.stop_reason != "end_turn" else problem(html)
        if not wrong:
            return html
        messages = [{"role": "user", "content": f"{asked}\n\nAn earlier try couldn't be used, because {wrong}. Make it shorter and simpler."}]
    raise ActionError(f"It couldn't be made: {wrong}.")
