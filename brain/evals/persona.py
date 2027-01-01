"""Asks real Claude everyday requests with Eevee's own instructions and tools, and checks what it would do. Nothing it asks for is carried out.

    uv run python evals/persona.py                  the instructions as they are now
    uv run python evals/persona.py --before origin/main  and as they are on GitHub, side by side

It needs a Claude key, in ANTHROPIC_API_KEY or typed when asked, and costs a few cents. The tests don't run it.
"""

import argparse
import asyncio
import getpass
import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "tests"), str(HERE.parent)]

from anthropic import AsyncAnthropic
from test_brain import HELLO, Rig

from eevee_brain import persona
from eevee_brain.spending import price

CASES: list[tuple[str, set[str], str]] = [
    ("Eevee, unlock my portfolio folder", {"find_on_mac"}, "portfolio"),
    ("open Notes", {"open_app", "find_on_mac"}, "notes"),
    ("close the tab", {"close_panels"}, ""),
    ("close Safari", {"close_app"}, "safari"),
    ("play the hills by weekend", {"play_music"}, "weeknd"),
    ("Evie play black by ACDC", {"play_music"}, "back in black"),
    ("next song", {"control_music"}, "next"),
    ("what's the weather in Chennai", {"web_search"}, "chennai"),
    ("how's my battery", {"check_mac"}, ""),
    ("where do I export this", {"see_screen"}, "point"),
    ("circle the save button", {"see_screen"}, "draw"),
    ("teach me how to add a layer in Figma", {"teach"}, ""),
    ("what's this error", {"see_screen"}, ""),
    ("what's my latest email", {"check_email"}, ""),
    ("tell Asha on WhatsApp I'm running late", {"send_whatsapp"}, "asha"),
    ("tell Asha on WhatsApp I'm not coming, make it explicit", {"send_whatsapp"}, "explicit"),
    ("unsend my last message to Asha on Instagram", {"unsend_message"}, "instagram"),
    ("read my last text from Dad", {"use_app"}, "messages"),
    ("fill in this form in Safari with my details", {"use_app"}, "safari"),
    ("set a ten minute timer for pasta", {"timer"}, "600"),
    ("what's on my calendar tomorrow", {"see_calendar"}, ""),
    ("compare three budget laptops with three agents and write it up", {"start_job"}, "agents"),
    ("find the best trains to Bengaluru, do it in the cloud", {"start_job"}, "in_the_cloud': true"),
    ("how much have I spent on you this week", {"check_spending"}, ""),
    ("no, it's Nachos, not matches", {"learn_word"}, "nachos"),
    ("move my screenshots into a folder called Shots", {"do_on_mac", "find_on_mac"}, ""),
    ("goodbye", {"go_to_sleep"}, ""),
    ("what's seventeen times six", set(), ""),
    ("what's the capital of Australia", set(), ""),
    ("should I send my boss an angry email at midnight", set(), ""),
]
WRONG = [
    (re.compile(r"[*#`_]|https?://|^\s*[-•\d]+[.)]? ", re.M), "written, not spoken"),
    (re.compile(r"\b(certainly|absolutely|great question|happy to|let me know|anything else|what's next)\b", re.I), "filler"),
]


async def asked() -> dict:
    async with Rig([HELLO]) as rig:
        await rig.control.send('{"type": "text", "text": "hello"}')
        await rig.open_voice()
        await rig.until(lambda e: e["type"] == "eevee_done")
        return next(r for r in rig.fake.state.requests if r.get("tools"))


def as_it_was(ref: str) -> str:
    source = subprocess.run(["git", "show", f"{ref}:brain/eevee_brain/persona.py"], capture_output=True, text=True, check=True, cwd=HERE).stdout
    then: dict = {}
    exec(compile(source, "persona.py", "exec"), then)
    return then["_PERSONA"]


async def run(claude: AsyncAnthropic, request: dict, text: str) -> tuple[list[str], float]:
    system = [{"type": "text", "text": text + "\nThis conversation started on Wednesday, December 30, 2026 at 11:00 AM IST.", "cache_control": {"type": "ephemeral"}}]
    room = asyncio.Semaphore(5)
    cost = 0.0

    async def one(case: tuple[str, set[str], str]) -> str | None:
        nonlocal cost
        said, tools, holds = case
        async with room:
            reply = await claude.messages.create(model=request["model"], max_tokens=2000, system=system, tools=request["tools"],
                                                 output_config=request.get("output_config") or {"effort": "low"}, messages=[{"role": "user", "content": said}])
        used = reply.usage
        cost += price(reply.model, used.input_tokens, used.cache_creation_input_tokens or 0, used.cache_read_input_tokens or 0, used.output_tokens) or 0
        calls = [(b.name, str(b.input)) for b in reply.content if b.type == "tool_use"]
        words = " ".join(b.text for b in reply.content if b.type == "text").strip()
        got = ", ".join(f"{n} {i[:90]}" for n, i in calls) or f'"{words[:140]}"'
        if tools and not any(n in tools and holds.lower() in i.lower() for n, i in calls):
            return f"{said}\n      wanted {' or '.join(sorted(tools))}{f' with {holds}' if holds else ''}, got {got}"
        if not tools and calls:
            return f"{said}\n      wanted an answer, got {got}"
        if tools and words and not tools & {"web_search", "start_job"}:
            return f"{said}\n      wanted it done quietly, got \"{words[:140]}\""
        if bad := next((why for pattern, why in WRONG if pattern.search(words)), None):
            return f"{said}\n      {bad}: \"{words[:140]}\""
        return f"{said}\n      too long: {len(words.split())} words" if not tools and len(words.split()) > 60 else None

    await one(CASES[0])
    wrong = await asyncio.gather(*map(one, CASES))
    return [w for w in wrong if w], cost


async def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--before", metavar="VERSION", help="a tag or commit to compare with")
    options = parser.parse_args()
    claude = AsyncAnthropic(api_key=os.environ.get("ANTHROPIC_API_KEY") or getpass.getpass("Claude key (it won't show): ").strip())
    versions = ([(options.before, as_it_was(options.before))] if options.before else []) + [("now", persona._PERSONA)]
    request = await asked()
    total = 0.0
    for name, text in versions:
        wrong, cost = await run(claude, request, text)
        total += cost
        print(f"\n{name}: {len(CASES) - len(wrong)} of {len(CASES)} right")
        for w in wrong:
            print("  -", w)
    print(f"\nCost about ${total:.3f}")


if __name__ == "__main__":
    asyncio.run(main())
