import difflib
import json
import re

from anthropic import AsyncAnthropic
from loguru import logger

from .knowledge import Knowledge
from .spending import paying_for

_SCHEMA = {
    "type": "object",
    "properties": {
        "add": {"type": "array", "items": {"type": "string"}},
        "remove": {"type": "array", "items": {"type": "integer"}},
        "words": {"type": "array", "items": {
            "type": "object", "additionalProperties": False, "required": ["meant", "heard"],
            "properties": {"meant": {"type": "string"}, "heard": {"type": "string"}},
        }},
    },
    "required": ["add", "remove", "words"],
    "additionalProperties": False,
}

_PROMPT = """\
Below is what a user said to their voice assistant, and what the assistant already remembers.

Pick out facts worth remembering for months: who they are, people and projects in their life, \
preferences, and how they like things done. Write each as one short sentence starting with a verb \
or "Their", such as "Prefers short emails" or "Their sister is called Meera".

Leave out passing requests and questions, plans and events that will soon be over, moods, guesses, anything only implied, anything already \
remembered, and anything sensitive: passwords, keys, account or card numbers, health, politics, \
religion. Most conversations contain nothing worth adding, and an empty list is the usual answer.

In "remove", list ids of remembered facts the user has clearly corrected or that a new fact replaces.

In "words", list names and unusual words the user put right, with how they're really spelled and what was heard instead. What they said was \
written down by speech recognition, which makes the same mistake again and again, so seeing a spelling twice proves nothing. Count only a word \
they spelled out letter by letter to its end, or corrected in so many words ("no, not X, Y"). A wrong spelling here spoils everything after \
it, so when in doubt leave it out. Usually this list is empty."""


async def learn(client: AsyncAnthropic, model: str, knowledge: Knowledge, said: list[str]) -> int:
    if sum(len(s.split()) for s in said) < 5:
        return 0
    known = await knowledge.run(knowledge.memories)
    with paying_for("Remembering"):
        response = await client.messages.create(
            model=model,
            max_tokens=2048,
            output_config={"effort": "low", "format": {"type": "json_schema", "schema": _SCHEMA}},
            messages=[{
                "role": "user",
                "content": f"{_PROMPT}\n\nRemembered:\n{json.dumps(known)}\n\nThe user said:\n{json.dumps(said)}",
            }],
        )
    if response.stop_reason != "end_turn":
        return 0
    result = json.loads("".join(b.text for b in response.content if b.type == "text"))
    ids = {m["id"] for m in known}
    changed = 0
    for id_ in result["remove"][:5]:
        if id_ in ids:
            changed += await knowledge.run(knowledge.forget, id_)
    for text in result["add"][:5]:
        changed += await knowledge.run(knowledge.remember, text) is not None
    letters = re.sub(r"[\W_]", "", " ".join(said).lower())
    for word in (result.get("words") or [])[:3]:
        meant, heard = str(word["meant"]), str(word["heard"])
        alike = difflib.SequenceMatcher(None, meant.lower(), heard.lower()).ratio() if heard else 1
        if re.sub(r"[\W_]", "", meant.lower()) in letters and alike >= 0.4:
            changed += await knowledge.run(knowledge.add_word, meant, heard)
    logger.info(f"memory changes after conversation: {changed}")
    return changed
