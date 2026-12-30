import asyncio
import json
import logging
import os
import sys
import time
import types
from pathlib import Path

_magic = types.ModuleType("magic")
_magic.from_buffer = _magic.from_file = lambda *_, **__: "application/octet-stream"
_magic.Magic = object
sys.modules.setdefault("magic", _magic)

_KINDS = {
    "imageMessage": "photo", "videoMessage": "video", "audioMessage": "voice message", "documentMessage": "document", "stickerMessage": "sticker",
    "locationMessage": "location", "contactMessage": "contact", "viewOnceMessage": "view once message", "viewOnceMessageV2": "view once message",
}


def words(body) -> str:
    for wrapped in ("ephemeralMessage", "documentWithCaptionMessage"):
        if body.HasField(wrapped):
            return words(getattr(body, wrapped).message)
    if body.conversation:
        return body.conversation
    if body.HasField("extendedTextMessage"):
        return body.extendedTextMessage.text
    for field, name in _KINDS.items():
        if field in body.DESCRIPTOR.fields_by_name and body.HasField(field):
            caption = getattr(getattr(body, field), "caption", "")
            return f"[{name}] {caption}".strip()
    return ""


def seconds(at: int) -> int:
    return at // 1000 if at > 100_000_000_000 else at


async def main(folder: Path) -> None:
    out = os.fdopen(os.dup(1), "w", buffering=1)
    os.dup2(2, 1)
    logging.disable(logging.CRITICAL)

    from neonize.aioze.client import NewAClient
    from neonize.aioze.events import ConnectedEv, HistorySyncEv, LoggedOutEv, MessageEv, PairStatusEv
    from neonize.proto.waCompanionReg.WAWebProtobufsCompanionReg_pb2 import DeviceProps
    from neonize.proto.waE2E.WAWebProtobufsE2E_pb2 import Message
    from neonize.utils.jid import build_jid

    def tell(**what) -> None:
        out.write(json.dumps(what) + "\n")

    def address(jid) -> str:
        return f"{jid.User}@{jid.Server}"

    def people(chat: str) -> bool:
        return chat.endswith(("@s.whatsapp.net", "@lid", "@g.us"))

    client = NewAClient(str(folder / "whatsapp.db"), props=DeviceProps(os="Eevee", platformType=DeviceProps.DESKTOP))
    over = asyncio.Event()

    async def names() -> None:
        found = {}
        for c in await client.contact.get_all_contacts():
            if name := c.Info.FullName or c.Info.FirstName or c.Info.BusinessName or c.Info.PushName:
                found[address(c.JID)] = name
        for g in await client.get_joined_groups():
            found[address(g.JID)] = g.GroupName.Name
        tell(event="names", names=found)

    @client.event.qr
    async def _(_client, code: bytes):
        tell(event="qr", code=code.decode())

    @client.event(PairStatusEv)
    async def _(_client, e):
        tell(event="paired", ok=not e.Error)

    @client.event(ConnectedEv)
    async def _(_client, _e):
        me = await client.get_me()
        tell(event="connected", name=me.PushName or me.JID.User)
        await names()

    @client.event(LoggedOutEv)
    async def _(_client, _e):
        tell(event="logged_out")
        over.set()

    @client.event(MessageEv)
    async def _(_client, e):
        source = e.Info.MessageSource
        chat, text = address(source.Chat), words(e.Message)
        if people(chat) and text:
            quiet = False
            if not source.IsFromMe:
                try:
                    kept = await client.chat_settings.get_chat_settings(source.Chat)
                    quiet = kept.Archived or seconds(int(kept.MutedUntil)) > time.time() or kept.MutedUntil < 0
                except Exception:
                    quiet = False
            tell(event="messages", live=True, quiet=quiet, messages=[{
                "id": e.Info.ID, "chat": chat, "who": e.Info.Pushname, "mine": source.IsFromMe, "text": text[:4000], "at": seconds(e.Info.Timestamp),
            }])

    @client.event(HistorySyncEv)
    async def _(_client, e):
        for c in e.Data.conversations:
            if not people(c.ID):
                continue
            if c.name:
                tell(event="names", names={c.ID: c.name})
            found = [{
                "id": m.message.key.ID, "chat": c.ID, "who": m.message.pushName, "mine": m.message.key.fromMe,
                "text": text[:4000], "at": seconds(m.message.messageTimestamp),
            } for m in c.messages if (text := words(m.message.message))]
            if found:
                tell(event="messages", messages=found)

    async def listen() -> None:
        reader = asyncio.StreamReader(limit=1 << 20)
        await asyncio.get_running_loop().connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
        while line := await reader.readline():
            what = json.loads(line)
            if what["do"] == "send":
                user, _, server = what["to"].partition("@")
                try:
                    sent = await client.send_message(build_jid(user, server), Message(conversation=what["text"]))
                    tell(event="sent", ask=what["ask"], id=sent.ID, at=seconds(sent.Timestamp))
                except Exception as e:
                    tell(event="sent", ask=what["ask"], problem=type(e).__name__)
            elif what["do"] == "unsend":
                user, _, server = what["to"].partition("@")
                try:
                    me = await client.get_me()
                    await client.revoke_message(build_jid(user, server), me.JID, what["id"])
                    tell(event="sent", ask=what["ask"])
                except Exception as e:
                    tell(event="sent", ask=what["ask"], problem=type(e).__name__)
            elif what["do"] == "logout":
                try:
                    await client.logout()
                except Exception as e:
                    logging.debug(f"signing out: {type(e).__name__}")
                tell(event="logged_out")
                break
        over.set()

    hearing = asyncio.create_task(listen())
    running = await client.connect()
    done, _ = await asyncio.wait({asyncio.create_task(over.wait()), running}, return_when=asyncio.FIRST_COMPLETED)
    if running in done:
        tell(event="ended")
    hearing.cancel()
    out.flush()
    os._exit(0)


if __name__ == "__main__":
    os.umask(0o077)
    asyncio.run(main(Path(sys.argv[1])))
