import asyncio
import base64
import contextlib
import mimetypes
import uuid
from pathlib import Path
from typing import Any

import httpx

from .mail import TOO_LARGE, Mail, MailError, NotConnected

MOST_FILES = 10_000_000


class GoogleMail(Mail):
    def __init__(self, url: str, access: str, lock: str, address: str = ""):
        super().__init__()
        self.address, self.lock = address, lock
        self._client = httpx.AsyncClient(base_url=url, headers={"Authorization": f"Bearer {access}"}, timeout=40)

    @property
    def connected(self) -> bool:
        return bool(self.lock)

    async def _ask(self, method: str, path: str = "", **what: Any) -> dict:
        if not self.lock:
            raise NotConnected
        try:
            reply = await self._client.request(method, "/google" + path, json=what, headers={"X-Eevee-Key": self.lock})
            given = reply.json()
        except (httpx.HTTPError, ValueError) as e:
            if str(what.get("do")).startswith("mail_send"):
                raise MailError("The email may not have been sent. Check Sent in Gmail before trying again.") from e
            raise MailError("Eevee can't reach Google through your relay right now.") from e
        if reply.is_error:
            raise MailError(str(given.get("problem") or "Google couldn't do that."))
        return given

    async def connect(self, address: str, password: str) -> None:
        raise MailError("Google is already connected. Disconnect it first, in Settings, under Accounts.")

    def disconnect(self) -> None:
        self.address = self.lock = ""

    async def allow(self, phones: list[dict[str, str]]) -> bool:
        with contextlib.suppress(MailError):
            await self._ask("PUT", "/phones", phones=phones)
            return True
        return False

    async def find(self, query: str = "", limit: int = 8) -> list[dict]:
        return (await self._ask("POST", do="mail_find", query=query, limit=limit))["items"]

    async def read(self, id_: str) -> dict:
        return (await self._ask("POST", do="mail_read", id=id_))["letter"]

    async def send(self, to: str, subject: str, body: str, answering: dict | None = None,
                   attached: tuple[Path, ...] | list[Path] = (), cc: str = "", bcc: str = "") -> str:
        def pack() -> list[dict]:
            files, total = [], 0
            for path in attached:
                try:
                    data = path.read_bytes()
                except OSError:
                    raise MailError(f"{path.name} couldn't be read, so nothing was sent.") from None
                if (total := total + len(data)) > MOST_FILES:
                    raise MailError(TOO_LARGE)
                files.append({"name": path.name, "type": mimetypes.guess_type(path.name)[0] or "application/octet-stream", "data": base64.b64encode(data).decode()})
            return files

        files = await asyncio.to_thread(pack)
        done = await self._ask("POST", do="mail_send_more" if cc.strip() or bcc.strip() else "mail_send", once=str(uuid.uuid4()), to=to, subject=subject, body=body, files=files, reply_to=(answering or {}).get("id"),
                               **({"cc": cc, "bcc": bcc} if cc.strip() or bcc.strip() else {}))
        return f"Sent to {', '.join(done['sent'])}."

    async def close(self) -> None:
        await self._client.aclose()
