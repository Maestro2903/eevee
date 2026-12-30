import difflib
import re

LIMIT = 200
MAX_WORDS = 4
COMMON = set(
    "a an the is was were am are be been being do does did have has had can could shall should will would may might must and or but if of to "
    "in on at for from with by as it its this that these those i me my we us our you your he him his she her they them their not no yes okay ok "
    "who what which where when why how there here because so than then up down out off over play open close send stop show find call set get go "
    "make take tell say ask mail email music song file folder time day today tomorrow one two three four five six seven eight nine ten please".split()
)


def _split(text: str) -> list[str]:
    return re.findall(r"[^\W_]+(?:['’.-][^\W_]+)*", text)


def may_learn(meant: str, heard: str = "") -> bool:
    for text in filter(None, (meant, heard)):
        if len(text) > 60 or not 1 <= len(_split(text)) <= MAX_WORDS or any(ord(c) < 32 for c in text):
            return False
        if all(w.lower() in COMMON for w in _split(text)):
            return False
    return bool(meant) and heard != meant


def fix(text: str, vocabulary: list[dict]) -> str:
    swaps = {v["heard"].lower(): v["meant"] for v in vocabulary if v["heard"]}
    if not swaps or not text:
        return text
    longest_first = sorted(swaps, key=len, reverse=True)
    pattern = r"(?<!\w)(" + "|".join(re.escape(h).replace(r"\ ", r"\s+") for h in longest_first) + r")(?!\w)"
    return re.sub(pattern, lambda m: swaps[" ".join(m[0].lower().split())], text, flags=re.IGNORECASE)


def correction(before: str, after: str) -> tuple[str, str] | None:
    old, new = _split(before), _split(after)
    changes = [c for c in difflib.SequenceMatcher(None, [w.lower() for w in old], [w.lower() for w in new], False).get_opcodes() if c[0] != "equal"]
    if len(changes) != 1 or changes[0][0] != "replace":
        return None
    _, a, b, c, d = changes[0]
    heard, meant = " ".join(old[a:b]), " ".join(new[c:d])
    alike = difflib.SequenceMatcher(None, re.sub(r"\W", "", heard.lower()), re.sub(r"\W", "", meant.lower())).ratio()
    name = any(w[0].isupper() or any(ch.isdigit() for ch in w) for w in new[c:d])
    return (heard, meant) if name and alike >= 0.6 and may_learn(meant, heard) else None


SPOKEN = "Evie"
_COMMAND = r"(?:play|pause|stop|close|open|quit|check|show|tell|send|call|search|find|what|what'?s|who|when|where|how|why|can|could|would|will|please|do|did|does|is|are|turn|set|switch|switched|change|read|write|message|reply|unsend|remind|remember|start|resume|next|skip|circle|point|draw|look|take|give|get|put|add|make|unlock|lock|let)\b"
_ACTION = r"(?:play|pause|stop|close|open|quit|check|show|tell|send|call|search|find|turn|set|switch|change|read|write|reply|unsend|remind|start|resume|skip|circle|point|draw|unlock|lock|please)\b"
_ENDS = rf"(?=\W*$|\s*[,.?!]|\s+(?:please\s+)?{_COMMAND})"
_LEAD = r"^\W*((?:(?:hey|hi|hello|okay|ok|yeah|yes|no|so|and|oh|the|a|late)\b\W+)*?)"
_SURE = re.compile(r"\b(?:evie|evee|evy|evvie|yvie|eevie|ee ?vee)\b", re.IGNORECASE)
_LIKELY = re.compile(_LEAD + r"(?:(?:a\W{0,2}v|e\W{0,2}v|i\W?v|pv)\b\.?" + _ENDS + r"|(?:ivy|evi|eva|eve)(?=\W*$|\s*[,.?!]))", re.IGNORECASE)
_CLIPPED = re.compile(_LEAD + rf"i've(?=\s+{_COMMAND})", re.IGNORECASE)
_ODD = re.compile(_LEAD + rf"(?:early|if|maybe|baby|amy|haley|hailey|hayley|heavy|highway|every|levi|navy|easy|tv|ee|i'?ve|idi|v|e)\b(?:(?=\W*$|\s*[,.?!])|(?<=if)\s+(?:we\s+)?(?={_COMMAND})|\s+(?={_ACTION}))", re.IGNORECASE)
_ODDER = re.compile(_LEAD + rf"(?:it|eat|he|heavy|evening)\s+(?={_ACTION})", re.IGNORECASE)
_KEPT = re.compile(r"\b(?:hey|hi|hello|okay|ok|yeah|yes|no|so|and|oh)\b\W+", re.IGNORECASE)


def own_name(text: str, just_called: bool = False) -> str:
    text = _SURE.sub("Eevee", text)
    for pattern in (_LIKELY, _CLIPPED, *((_ODD, _ODDER) if just_called else ())):
        if m := pattern.match(text):
            rest = text[m.end():]
            return "".join(_KEPT.findall(m[1])) + "Eevee" + ("" if not rest or rest[0] in " ,.?!" else ", ") + rest
    return text
