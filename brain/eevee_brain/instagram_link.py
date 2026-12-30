import json
import logging
import os
import sys
from pathlib import Path

_KINDS = {
    "media": "photo or video", "raven_media": "view once photo or video", "voice_media": "voice message", "animated_media": "GIF", "clip": "reel", "xma_clip": "reel",
    "media_share": "post", "xma_media_share": "post", "story_share": "story", "xma_story_share": "story", "reel_share": "reply to a story", "xma_reel_share": "reply to a story",
    "link": "link", "like": "heart", "profile": "profile", "xma_profile": "profile",
}


def words(message) -> str:
    if message.text:
        return message.text
    kind = message.item_type or ""
    if kind == "link" and message.link and message.link.text:
        return message.link.text
    if kind == "reel_share" and message.reel_share and message.reel_share.get("text"):
        return f"[reply to a story] {message.reel_share['text']}"
    return "" if kind in ("action_log", "video_call_event", "placeholder") else f"[{_KINDS.get(kind, 'something Eevee can’t show')}]"


def chat(thread, me: str) -> dict:
    who = {str(u.pk): u.full_name or u.username for u in thread.users}
    names = [n for u in thread.users for n in (u.full_name, u.username) if n]
    title = thread.thread_title or ", ".join(who.values()) or "a chat"
    return {
        "id": thread.id, "name": title, "names": [title] if thread.is_group else [title, *names], "group": thread.is_group, "user": thread.users[0].username if len(thread.users) == 1 else "",
        "messages": sorted(({
            "id": str(m.id), "mine": bool(m.is_sent_by_viewer) or str(m.user_id) == me, "who": who.get(str(m.user_id), ""), "text": said[:4000], "at": m.timestamp.timestamp(),
        } for m in thread.messages if (said := words(m))), key=lambda m: m["at"]),
    }


def trouble(e: Exception) -> str:
    name = type(e).__name__
    if name in ("LoginRequired", "ClientLoginRequired", "ClientUnauthorizedError", "ReloginAttemptExceeded"):
        return "signed_out"
    if "Challenge" in name or "Checkpoint" in name or "Consent" in name or name in ("FeedbackRequired", "PleaseWaitFewMinutes", "ClientThrottledError", "RateLimitError", "SentryBlock"):
        return "careful"
    return "failed"


def main(folder: Path) -> None:
    out = os.fdopen(os.dup(1), "w", buffering=1)
    os.dup2(2, 1)
    logging.disable(logging.CRITICAL)
    from instagrapi import Client

    kept = folder / "session.json"
    client = Client()
    client.delay_range = [1, 3]
    if kept.exists():
        client.load_settings(kept)

    for line in sys.stdin:
        what = json.loads(line)
        answer: dict = {"ask": what["ask"]}
        try:
            match what["do"]:
                case "sign_in":
                    client.login_by_sessionid(what["session"])
                    client.dump_settings(kept)
                    answer["name"] = client.username
                case "inbox":
                    answer["chats"] = [chat(t, str(client.user_id)) for t in client.direct_threads(amount=20, thread_message_limit=5)]
                case "read":
                    answer["chat"] = chat(client.direct_thread(int(what["chat"]), amount=15), str(client.user_id))
                case "send":
                    client.direct_send(what["text"], thread_ids=[int(what["chat"])])
                case "unsend":
                    if not client.direct_message_unsend(int(what["chat"]), int(what["id"])):
                        answer["problem"] = "failed"
                case "sign_out":
                    client.logout()
        except Exception as e:
            answer["problem"] = trouble(e)
        out.write(json.dumps(answer) + "\n")


if __name__ == "__main__":
    os.umask(0o077)
    main(Path(sys.argv[1]))
