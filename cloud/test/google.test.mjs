import assert from "node:assert/strict";
import { randomUUID, webcrypto } from "node:crypto";
import { once } from "node:events";
import { createServer } from "node:http";
import { after, before, test } from "node:test";
import { KEY, MAC, start } from "./here.mjs";

const PHONE = "00112233445566aa", PASS = "ab".repeat(32), REFRESH = "made-up-refresh";
const web = (data) => Buffer.from(data).toString("base64url");
const lock = webcrypto.getRandomValues(new Uint8Array(32)), wrong = webcrypto.getRandomValues(new Uint8Array(32));
const asked = [], sent = [], made = [], deleted = [], patched = [];
let server, port, stop, mode = "", ended = false;

async function seal(what, key = lock) {
  const iv = webcrypto.getRandomValues(new Uint8Array(12)), k = await webcrypto.subtle.importKey("raw", key, "AES-GCM", false, ["encrypt"]);
  const box = await webcrypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: Buffer.from("eevee google 1") }, k, Buffer.from(JSON.stringify(what)));
  return web(Buffer.concat([iv, Buffer.from(box)]));
}
const mail = (id, more = {}) => ({
  id, threadId: `t-${id}`, labelIds: ["INBOX", "UNREAD"], snippet: "Dinner &amp; a film?", internalDate: "1798600000000",
  payload: { mimeType: "multipart/mixed", headers: [{ name: "From", value: '"Asha M" <asha@example.com>' }, { name: "To", value: "me@example.com" }, { name: "Subject", value: "Friday" }, { name: "Message-ID", value: "<one@example.com>" }],
    parts: [{ mimeType: "text/html", body: { data: web("<style>p{}</style><p>Dinner &amp; a film?</p><script>bad()</script><p>Asha 🌸</p>") } }, { mimeType: "application/pdf", filename: "menu.pdf", body: {} }] }, ...more,
});

before(async () => {
  server = createServer(async (req, res) => {
    let body = "";
    for await (const part of req) body += part;
    const url = new URL(req.url, "http://x"), say = (what, code = 200) => { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(what)); };
    asked.push({ method: req.method, path: url.pathname, query: url.searchParams, auth: req.headers.authorization, body });
    if (url.pathname === "/token") {
      const form = new URLSearchParams(body);
      return !ended && form.get("refresh_token") === REFRESH && form.get("client_secret") === "made-up-secret" ? say({ access_token: "made-up-access", expires_in: 3600 }) : say({ error: "invalid_grant" }, 400);
    }
    if (req.headers.authorization !== "Bearer made-up-access") return say({ error: {} }, 401);
    if (mode === "off") return say({ error: { errors: [{ reason: "accessNotConfigured" }] } }, 403);
    if (url.pathname.endsWith("/profile")) return say({ emailAddress: "me@example.com" });
    if (url.pathname.endsWith("/messages/send")) {
      if (mode === "broken") return say({}, 503);
      if (mode === "refuses") return say({ error: { message: "no" } }, 400);
      sent.push(JSON.parse(body));
      return say({ id: "s1" });
    }
    if (url.pathname.endsWith("/messages")) return say({ messages: [{ id: "m1" }, { id: "m2" }] });
    if (url.pathname.includes("/messages/")) return url.pathname.endsWith("/gone") ? say({ error: {} }, 404) : say(mail(url.pathname.split("/").at(-1)));
    if (req.method === "DELETE") { deleted.push(url.pathname); res.writeHead(204); return res.end(); }
    if (req.method === "PATCH") { patched.push([JSON.parse(body), url.searchParams.get("sendUpdates")]); return say({ id: "e5", summary: "Tea", ...JSON.parse(body) }); }
    if (/\/events\/(e5|theirs|alone)$/.test(url.pathname)) return say({ id: "e5", summary: "Tea", start: { dateTime: "2026-12-31T10:00:00Z" }, end: { dateTime: "2026-12-31T11:00:00Z" }, recurringEventId: "r", organizer: { self: !url.pathname.endsWith("theirs") },
      attendees: url.pathname.endsWith("alone") ? undefined : [{ email: "asha@example.com", responseStatus: "accepted" }, { email: "ravi@example.com", responseStatus: "declined" }] });
    if (req.method === "POST") { const e = { id: "e1", ...JSON.parse(body) }; made.push([e, url.searchParams.get("sendUpdates")]); return say(e); }
    return say({ items: [{ id: "e0", summary: "Dentist", start: { dateTime: "2026-12-31T10:00:00+05:30" }, end: { dateTime: "2026-12-31T10:30:00+05:30" }, description: "<b>Bring</b> the x-ray" }, { id: "gone", status: "cancelled" }] });
  }).listen(0, "127.0.0.1");
  await once(server, "listening");
  ({ port, stop } = await start({ GOOGLE_URL: `http://127.0.0.1:${server.address().port}` }));
});
after(() => { stop(); server.closeAllConnections(); server.close(); });

const call = async (method, path, body, headers) => {
  const r = await fetch(`http://127.0.0.1:${port}/google${path}`, { method, headers, body: body && JSON.stringify(body) });
  return { status: r.status, ...(await r.json().catch(() => ({}))) };
};
const mac = { Authorization: `Bearer ${MAC}` }, phone = (pass = PASS, key = lock) => ({ Authorization: `Bearer ${KEY}`, "X-Eevee-Phone": `${PHONE}.${pass}`, "X-Eevee-Key": web(key) });
const act = (what, headers = phone()) => call("POST", "", what, headers);

test("it's locked: only an allowed phone with the key gets in", async () => {
  assert.equal((await act({ do: "me" })).status, 403);
  assert.equal((await call("PUT", "", { sealed: "x".repeat(60) }, phone())).status, 403);
  assert.equal((await call("PUT", "/phones", { phones: [{ id: PHONE, pass: PASS }] }, mac)).status, 200);
  assert.match((await act({ do: "me" })).problem, /isn't connected/);
  assert.equal((await call("PUT", "", { sealed: await seal({ client: "c", secret: "made-up-secret", refresh: REFRESH }) }, phone())).status, 404);
  assert.equal((await call("PUT", "", { sealed: await seal({ client: "c", secret: "made-up-secret", refresh: REFRESH }) }, mac)).status, 200);
  const before = asked.length;
  assert.equal((await act({ do: "me" }, phone(PASS, wrong))).status, 403);
  assert.equal((await act({ do: "me" }, phone("cd".repeat(32)))).status, 403);
  assert.equal((await act({ do: "me" }, { ...phone(), "X-Eevee-Key": "" })).status, 403);
  assert.equal((await act({ do: "me" }, { ...phone(), Authorization: "Bearer nope" })).status, 401);
  assert.equal((await act({ do: "me" }, { ...phone(), Origin: "https://example.com" })).status, 401);
  assert.equal(asked.length, before);
  assert.deepEqual(await act({ do: "me" }), { status: 200, address: "me@example.com" });
  assert.deepEqual(await act({ do: "me" }, { ...mac, "X-Eevee-Key": web(lock) }), { status: 200, address: "me@example.com" });
  assert.equal(asked.filter((a) => a.path === "/token").length, 1);
  assert.equal((await act({ do: "me" }, phone(PASS, wrong))).status, 403);
});

test("email is found and read as plain words", async () => {
  const { items } = await act({ do: "mail_find", query: "from:asha", limit: 5 });
  assert.equal(items.length, 2);
  assert.deepEqual({ ...items[0], date: "" }, { id: "m1", from: "Asha M", address: "asha@example.com", subject: "Friday", date: "", unread: true, text: "Dinner & a film?" });
  assert.equal(asked.findLast((a) => a.path.endsWith("/messages")).query.get("q"), "from:asha");
  const { letter } = await act({ do: "mail_read", id: "m1" });
  assert.equal(letter.text, "Dinner & a film?\n\nAsha 🌸");
  assert.deepEqual(letter.attachments, ["menu.pdf"]);
  assert.equal(letter.reply_to, "asha@example.com");
  assert.equal((await act({ do: "mail_read", id: "gone" })).status, 404);
  assert.equal((await act({ do: "mail_read", id: "../../drafts" })).status, 404);
});

test("an email goes once, to exactly whom it says", async () => {
  const one = { do: "mail_send", once: randomUUID(), to: "Asha <asha@example.com>", subject: "Yes 🌸 to Friday\r\nBcc: thief@example.com", body: "See you at six.\n.\nMe", reply_to: "m1" };
  assert.deepEqual(await act(one), { status: 200, sent: ["asha@example.com"] });
  assert.equal((await act(one)).again, true);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].threadId, "t-m1");
  const raw = Buffer.from(sent[0].raw, "base64url").toString(), [heads, body] = [raw.slice(0, raw.indexOf("\r\n\r\n")), raw.slice(raw.indexOf("\r\n\r\n") + 4)];
  assert.match(heads, /^To: asha@example\.com\r\n/);
  assert.match(heads, /In-Reply-To: <one@example\.com>/);
  assert.doesNotMatch(heads, /^(Bcc|Cc):/im);
  const subject = [...heads.matchAll(/=\?UTF-8\?B\?([^?]+)\?=/g)].map((m) => Buffer.from(m[1], "base64").toString()).join("");
  assert.equal(subject, "Yes 🌸 to Friday Bcc: thief@example.com");
  assert.equal(Buffer.from(body, "base64").toString(), "See you at six.\r\n.\r\nMe");
  for (const bad of [{ to: "nobody" }, { to: "a@example.com\r\nBcc: b@example.com" }, { body: "  " }, { once: "again" }]) assert.equal((await act({ ...one, once: randomUUID(), ...bad })).status, 400, JSON.stringify(bad));
  assert.equal(sent.length, 1);
  assert.equal((await act({ ...one, once: randomUUID(), files: [{ name: "plan (1).txt", type: "text/plain", data: Buffer.from("hello").toString("base64") }] })).status, 200);
  const both = Buffer.from(sent[1].raw, "base64url").toString();
  assert.match(both, /multipart\/mixed/);
  assert.match(both, /filename\*=UTF-8''plan%20%281%29\.txt\r\n\r\naGVsbG8=/);
});

test("when it isn't clear whether it went, it isn't sent again", async () => {
  const one = { do: "mail_send", once: randomUUID(), to: "asha@example.com", subject: "Hi", body: "Hi" }, n = sent.length;
  mode = "broken";
  assert.match((await act(one)).problem, /may not have been sent/);
  mode = "";
  assert.equal((await act(one)).again, true);
  assert.equal(sent.length, n);
  const two = { ...one, once: randomUUID() };
  mode = "refuses";
  assert.equal((await act(two)).status, 400);
  mode = "";
  assert.deepEqual(await act(two), { status: 200, sent: ["asha@example.com"] });
});

test("the calendar is read, added to and taken from", async () => {
  const { items } = await act({ do: "events", from: "2026-12-31T00:00:00+05:30", to: "2027-01-01T00:00:00+05:30" });
  assert.deepEqual(items, [{ id: "e0", title: "Dentist", start: "2026-12-31T10:00:00+05:30", end: "2026-12-31T10:30:00+05:30", all_day: false, where: "", notes: "Bring the x-ray", guests: [], repeats: false, can_change: true }]);
  assert.equal((await act({ do: "events", from: "today", to: "tomorrow" })).status, 400);
  assert.equal((await act({ do: "event_add", title: "Lunch", start: "2026-12-31T13:00", end: "2026-12-31T14:00", zone: "Asia/Kolkata" })).event.title, "Lunch");
  assert.deepEqual(made[0][0].start, { dateTime: "2026-12-31T13:00", timeZone: "Asia/Kolkata" });
  assert.equal(made[0][1], "none");
  await act({ do: "event_add", title: "Trip", start: "2027-01-02", end: "2027-01-03", guests: ["asha@example.com"] });
  assert.deepEqual([made[1][0].start, made[1][1]], [{ date: "2027-01-02" }, "all"]);
  assert.equal((await act({ do: "event_add", title: "X", start: "2027-01-02", end: "2027-01-03T10:00" })).status, 400);
  assert.equal((await act({ do: "event_delete", id: "e1" })).deleted, true);
  assert.deepEqual(deleted, ["/calendar/v3/calendars/primary/events/e1"]);
});

test("changes only what was asked, and keeps the guests' answers", async () => {
  const was = patched.length;
  const r = await act({ do: "event_edit", id: "e5", start: "2026-12-31T17:00:00+05:30", end: "2026-12-31T18:00:00+05:30", zone: "Asia/Kolkata", guests: ["Asha@example.com", "new@example.com"] });
  assert.equal(r.status, 200);
  assert.deepEqual(patched.at(-1), [{ start: { dateTime: "2026-12-31T17:00:00+05:30", date: null, timeZone: "Asia/Kolkata" }, end: { dateTime: "2026-12-31T18:00:00+05:30", date: null, timeZone: "Asia/Kolkata" }, attendees: [{ email: "asha@example.com", responseStatus: "accepted" }, { email: "new@example.com" }] }, "all"]);
  await act({ do: "event_edit", id: "alone", title: "Coffee" });
  assert.deepEqual(patched.at(-1), [{ summary: "Coffee" }, "none"]);
  await act({ do: "event_edit", id: "e5", start: "2027-01-01", end: "2027-01-02" });
  assert.deepEqual(patched.at(-1)[0].start, { date: "2027-01-01", dateTime: null, timeZone: null });
  assert.equal(patched.length, was + 3);
  for (const bad of [{ id: "theirs", title: "Mine" }, { id: "e5", title: " " }, { id: "e5", start: "2026-12-31T18:00:00Z", end: "2026-12-31T17:00:00Z" }, { id: "e5", guests: ["nobody"] }, { id: "../x", title: "a" }]) assert.ok((await act({ do: "event_edit", ...bad })).status >= 400, JSON.stringify(bad));
  assert.equal(patched.length, was + 3);
});

test("copies people in, and says no to a bad address among them", async () => {
  const was = sent.length;
  const r = await act({ do: "mail_send_more", once: randomUUID(), to: "asha@example.com", cc: "ravi@example.com", bcc: "me2@example.com", subject: "Hi", body: "Hello" });
  assert.deepEqual(r.sent, ["asha@example.com", "ravi@example.com", "me2@example.com"]);
  const raw = Buffer.from(sent.at(-1).raw, "base64url").toString();
  assert.match(raw, /\r\nCc: ravi@example\.com\r\nBcc: me2@example\.com\r\n/);
  assert.equal((await act({ do: "mail_send_more", once: randomUUID(), to: "asha@example.com", cc: "x\r\nBcc: evil", subject: "Hi", body: "Hello" })).status, 400);
  assert.equal(sent.length, was + 1);
});

test("it says plainly what's wrong, and forgets when told", async () => {
  mode = "off";
  assert.match((await act({ do: "me" })).problem, /isn't turned on/);
  mode = "";
  assert.equal((await act({ do: "everything" })).status, 400);
  ended = true;
  await call("PUT", "", { sealed: await seal({ client: "c", secret: "made-up-secret", refresh: REFRESH }) }, mac);
  assert.match((await act({ do: "me" })).problem, /ended the sign-in/);
  assert.equal((await call("DELETE", "", undefined, phone())).status, 404);
  assert.equal((await call("DELETE", "", undefined, mac)).status, 200);
  assert.equal((await act({ do: "me" })).status, 403);
});
