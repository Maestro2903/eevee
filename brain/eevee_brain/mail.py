import asyncio
import email
import email.policy
import html
import imaplib
import mimetypes
import re
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formatdate, getaddresses, make_msgid, parsedate_to_datetime
from pathlib import Path

from loguru import logger

from .approvals import ActionError

_ADDRESS = re.compile(r"[^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+")


TOO_LARGE = "Those files are too large to email. Gmail takes about 18 MB in all."


class MailError(ActionError):
    pass


class NotConnected(MailError):
    def __init__(self):
        super().__init__("Gmail isn't connected yet.")


MOST_READ = 400_000
_TAG = re.compile(r"</?([a-zA-Z][a-zA-Z0-9]*)")
_ENDS = {name: re.compile(f"</{name}\\b", re.IGNORECASE) for name in ("script", "style", "head", "title")}
_NEW_LINE = {"p", "div", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6"}


def clean(text: str) -> str:
    return text.encode("utf-8", "replace").decode()


def without_markup(markup: str) -> str:
    out: list[str] = []
    at, end = 0, len(markup)
    while at < end:
        tag = markup.find("<", at)
        if tag < 0:
            out.append(markup[at:])
            break
        out.append(markup[at:tag])
        if markup.startswith("<!--", tag):
            close = markup.find("-->", tag + 4)
            at = close + 3 if close >= 0 else end
            continue
        name = _TAG.match(markup, tag)
        if not name and markup[tag + 1 : tag + 2] not in ("!", "?"):
            out.append("<")
            at = tag + 1
            continue
        close = markup.find(">", tag)
        if close < 0:
            break
        at = close + 1
        what, opens = name[1].lower() if name else "", markup[tag + 1] != "/"
        if opens and what in _ENDS:
            over = _ENDS[what].search(markup, at)
            close = markup.find(">", over.end()) if over else -1
            at = close + 1 if close >= 0 else end
        elif what == "br" or not opens and what in _NEW_LINE:
            out.append("\n")
    return html.unescape("".join(out))


def to_text(message: EmailMessage) -> str:
    part = message.get_body(("plain", "html"))
    if part is None:
        return ""
    try:
        text = part.get_content()
    except (LookupError, UnicodeError):
        text = (part.get_payload(decode=True) or b"").decode("utf-8", "replace")
    if part.get_content_type() == "text/html":
        text = without_markup(text[:MOST_READ])
    text = clean(text[:MOST_READ])
    text = re.sub(r"[\u200b-\u200f\u2060\ufeff\u00ad\u034f]", "", text)
    text = re.sub(r"[ \t\u00a0]+", " ", text)
    return re.sub(r"\n\s*\n\s*\n+", "\n\n", text).strip()


def summary(uid: str, flags: bytes, message: EmailMessage) -> dict:
    name, address = (getaddresses([str(message["from"] or "")]) or [("", "")])[0]
    try:
        date = parsedate_to_datetime(str(message["date"])).astimezone().isoformat()
    except (TypeError, ValueError, OverflowError):
        date = ""
    return {
        "id": uid,
        "from": clean(name or address),
        "address": clean(address),
        "subject": clean(str(message["subject"] or "(no subject)")),
        "date": date,
        "unread": b"\\Seen" not in flags,
    }


def row(uid: str, flags: bytes, raw: bytes) -> dict:
    try:
        return summary(uid, flags, _parse(raw))
    except Exception as e:
        logger.warning(f"an email couldn't be read: {type(e).__name__}")
        return {"id": uid, "from": "", "address": "", "subject": "(this email couldn't be read)", "date": "", "unread": b"\\Seen" not in flags}


class Mail:
    def __init__(self, address: str = "", password: str = ""):
        self.address, self._password = address, password

    @property
    def connected(self) -> bool:
        return bool(self.address and self._password)

    def _imap(self) -> imaplib.IMAP4_SSL:
        return imaplib.IMAP4_SSL("imap.gmail.com", timeout=20, ssl_context=ssl.create_default_context())

    def _smtp(self) -> smtplib.SMTP_SSL:
        return smtplib.SMTP_SSL("smtp.gmail.com", 465, timeout=30, context=ssl.create_default_context())

    def _with_inbox(self, work):
        if not self.connected:
            raise NotConnected
        try:
            box = self._imap()
            try:
                box.login(self.address, self._password)
                return work(box)
            finally:
                try:
                    box.logout()
                except (imaplib.IMAP4.error, OSError):
                    pass
        except imaplib.IMAP4.error as e:
            if "AUTH" in str(e).upper() or "credential" in str(e).lower() or "password" in str(e).lower():
                raise MailError(
                    "Gmail didn't accept that address and app password. Work accounts may need "
                    "an administrator to allow app passwords."
                ) from None
            raise MailError("Gmail couldn't do that.") from None
        except OSError:
            raise MailError("Eevee can't reach Gmail right now.") from None

    async def connect(self, address: str, password: str) -> None:
        trial = type(self)(address.strip(), "".join(password.split()))
        trial._imap = self._imap
        await asyncio.to_thread(trial._with_inbox, lambda box: box.noop())
        self.address, self._password = trial.address, trial._password

    def disconnect(self) -> None:
        self.address = self._password = ""

    async def find(self, query: str = "", limit: int = 8) -> list[dict]:

        def work(box):
            _select(box, "INBOX" if not query else _all_mail(box))
            if query:
                box.literal = query.encode()
                kind, data = box.uid("SEARCH", "CHARSET", "UTF-8", "X-GM-RAW")
            else:
                kind, data = box.uid("SEARCH", None, "ALL")
            ids = (data[0] or b"").split()[-limit:] if kind == "OK" else []
            if not ids:
                return []
            _, data = box.uid(
                "FETCH", b",".join(ids).decode(),
                "(UID FLAGS BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE)])",
            )
            found = [
                row(re.search(rb"UID (\d+)", head)[1].decode(), head, body)
                for head, body in (d for d in data if isinstance(d, tuple))
            ]
            return sorted(found, key=lambda m: int(m["id"]), reverse=True)

        found = await asyncio.to_thread(self._with_inbox, work)
        for m in found:
            m["id"] = ("a" if query else "i") + m["id"]
        return found

    async def read(self, id_: str) -> dict:
        if not re.fullmatch(r"[ai]\d{1,12}", id_):
            raise MailError("That email isn't there any more.")

        def work(box):
            _select(box, "INBOX" if id_[0] == "i" else _all_mail(box))
            _, data = box.uid("FETCH", id_[1:], "(UID FLAGS BODY.PEEK[])")
            hit = next((d for d in data if isinstance(d, tuple)), None)
            if not hit:
                raise MailError("That email isn't there any more.")
            try:
                message = _parse(hit[1])
                return {
                    **summary(id_, hit[0], message),
                    "to": clean(str(message["to"] or "")),
                    "cc": clean(str(message["cc"] or "")),
                    "text": to_text(message)[:20_000],
                    "attachments": [clean(p.get_filename()) for p in message.iter_attachments() if p.get_filename()],
                    "message_id": clean(str(message["message-id"] or "")),
                    "references": clean(str(message["references"] or "")),
                    "reply_to": clean(_answer_to(message)),
                }
            except Exception as e:
                logger.warning(f"an email couldn't be read: {type(e).__name__}")
                raise MailError("Eevee can't read that email. Open it in Gmail.") from None

        return await asyncio.to_thread(self._with_inbox, work)

    async def send(self, to: str, subject: str, body: str, answering: dict | None = None,
                   attached: tuple[Path, ...] | list[Path] = (), cc: str = "", bcc: str = "") -> str:
        if not self.connected:
            raise NotConnected
        to_, cc_, bcc_ = ([a for _, a in getaddresses([some.replace(";", ",")]) if a] for some in (to, cc, bcc))
        people = [*to_, *cc_, *bcc_]
        if not to_ or not all(_ADDRESS.fullmatch(a) for a in people):
            raise MailError("Check the address. It doesn't look like an email address.")
        if not body.strip():
            raise MailError("The email is empty.")
        message = EmailMessage(policy=email.policy.SMTP)
        message["From"], message["To"] = self.address, ", ".join(to_)
        if cc_:
            message["Cc"] = ", ".join(cc_)
        message["Subject"] = " ".join(subject.split())
        message["Date"], message["Message-ID"] = formatdate(localtime=True), make_msgid(domain="gmail.com")
        if answering and answering.get("message_id"):
            message["In-Reply-To"] = _header(answering["message_id"])
            message["References"] = _header(f"{answering.get('references', '')} {answering['message_id']}")
        message.set_content(body)

        def work():
            total = 0
            for path in attached:
                try:
                    data = path.read_bytes()
                except OSError:
                    raise MailError(f"{path.name} couldn't be read, so nothing was sent.") from None
                if (total := total + len(data)) > 18_000_000:
                    raise MailError(TOO_LARGE)
                kind = (mimetypes.guess_type(path.name)[0] or "application/octet-stream").split("/")
                message.add_attachment(data, maintype=kind[0], subtype=kind[1], filename=path.name)
            try:
                with self._smtp() as server:
                    server.login(self.address, self._password)
                    server.send_message(message, to_addrs=people)
            except smtplib.SMTPAuthenticationError:
                raise MailError("Gmail didn't accept the app password. Reconnect it in Settings.") from None
            except smtplib.SMTPRecipientsRefused:
                raise MailError("Gmail refused that address.") from None
            except (smtplib.SMTPException, OSError):
                raise MailError("The email may not have been sent. Check Sent in Gmail before trying again.") from None

        await asyncio.to_thread(work)
        return f"Sent to {', '.join(people)}."


def _parse(raw: bytes) -> EmailMessage:
    return email.message_from_bytes(raw, policy=email.policy.default)


def _answer_to(message: EmailMessage) -> str:
    for name in ("reply-to", "from"):
        if people := [a for _, a in getaddresses([str(message[name] or "")]) if _ADDRESS.fullmatch(a)]:
            return ", ".join(people)
    return ""


def _header(text: str) -> str:
    return " ".join(text.split())[:1500]


def _select(box, name: str) -> None:
    if box.select(name, readonly=True)[0] != "OK":
        raise MailError("Gmail couldn't open that mailbox.")


def _all_mail(box) -> str:
    for line in box.list()[1] or []:
        if isinstance(line, bytes) and b"\\All" in line and (m := re.search(rb'"([^"]+)"$', line)):
            return f'"{m[1].decode()}"'
    return "INBOX"
