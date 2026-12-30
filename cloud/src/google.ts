import { DurableObject } from "cloudflare:workers";

export interface GoogleEnv {
  GOOGLE_URL?: string;
}

type Access = { client: string; secret: string; refresh: string };
type Part = { mimeType?: string; filename?: string; headers?: { name: string; value: string }[]; body?: { data?: string }; parts?: Part[] };
type Message = { id: string; threadId: string; labelIds?: string[]; snippet?: string; internalDate?: string; payload?: Part };
type When = { date?: string; dateTime?: string };
type Event = { id: string; summary?: string; description?: string; location?: string; start?: When; end?: When; attendees?: { email: string }[]; htmlLink?: string; status?: string; recurringEventId?: string; organizer?: { self?: boolean }; guestsCanModify?: boolean };
type File = { name: string; type: string; data: string };
type Asked = Record<string, unknown>;

const MOST = 26_000_000;
const MOST_TEXT = 20_000;
const A_DAY = 100;
const ID = /^[A-Za-z0-9_-]{1,200}$/;
const ADDRESS = /^[^@\s<>,;"]+@[^@\s<>,;"]+\.[^@\s<>,;"]+$/;
const TIME = /^\d{4}-\d\d-\d\d(T\d\d:\d\d(:\d\d)?(Z|[+-]\d\d:\d\d)?)?$/;

class Problem extends Error {
  constructor(message: string, readonly status = 400) {
    super(message);
  }
}

export class Google extends DurableObject<GoogleEnv> {
  private readonly sql: SqlStorage;
  private pass: { sealed: string; token: string; until: number } | null = null;

  constructor(ctx: DurableObjectState, env: GoogleEnv) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS held(one INTEGER PRIMARY KEY CHECK(one=1), sealed TEXT);
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);
      CREATE TABLE IF NOT EXISTS sent(id TEXT PRIMARY KEY, at INTEGER);`);
  }

  allow(phones: { id: string; pass: string }[]): void {
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM phone");
      for (const p of phones) this.sql.exec("INSERT OR REPLACE INTO phone VALUES(?,?)", p.id, p.pass);
    });
  }

  passOf(phone: string): string | null {
    return (this.sql.exec("SELECT pass FROM phone WHERE id=?", phone).toArray()[0]?.pass as string | undefined) ?? null;
  }

  hold(sealed: string): void {
    this.pass = null;
    this.sql.exec("INSERT OR REPLACE INTO held VALUES(1,?)", sealed);
  }

  forget(): void {
    this.pass = null;
    for (const table of ["held", "phone", "sent"]) this.sql.exec(`DELETE FROM ${table}`);
  }

  async act(key: string, asked: Asked): Promise<{ status: number; said: object }> {
    try {
      const token = await this.open(key);
      return { status: 200, said: await this.does(token, asked) };
    } catch (e) {
      if (e instanceof Problem) return { status: e.status, said: { problem: e.message } };
      console.error("google failed", e instanceof Error ? e.name : "unknown");
      return { status: 502, said: { problem: "Google couldn't be reached." } };
    }
  }

  private async open(key: string): Promise<string> {
    const sealed = this.sql.exec("SELECT sealed FROM held").toArray()[0]?.sealed as string | undefined;
    if (!sealed) throw new Problem("Google isn't connected. Connect it in Eevee's Settings on your Mac, under Accounts.", 409);
    const access = await unseal(key, sealed);
    if (!access) throw new Problem("This key doesn't open it. Connect Google again on your Mac.", 403);
    if (this.pass?.sealed === sealed && this.pass.until > Date.now()) return this.pass.token;
    const r = await fetch(`${this.env.GOOGLE_URL || "https://oauth2.googleapis.com"}/token`, {
      method: "POST", redirect: "manual",
      body: new URLSearchParams({ grant_type: "refresh_token", client_id: access.client, client_secret: access.secret, refresh_token: access.refresh }),
    });
    const given = (await r.json().catch(() => ({}))) as { access_token?: string; expires_in?: number; error?: string };
    if (given.error === "invalid_grant") throw new Problem("Google has ended the sign-in. Connect it again in Eevee's Settings on your Mac.", 409);
    if (!r.ok || !given.access_token) throw new Problem("Google didn't accept the sign-in. Connect it again on your Mac.", r.status >= 500 ? 502 : 409);
    this.pass = { sealed, token: given.access_token, until: Date.now() + ((given.expires_in ?? 3600) - 120) * 1000 };
    return given.access_token;
  }

  private does(token: string, asked: Asked): Promise<object> {
    switch (asked.do) {
      case "me": return this.me(token);
      case "mail_find": return this.find(token, text(asked.query, 500), Math.min(40, Math.max(1, Number(asked.limit) || 8)));
      case "mail_read": return this.read(token, id(asked.id));
      case "mail_send": case "mail_send_more": return this.send(token, asked);
      case "events": return this.events(token, asked);
      case "event_add": return this.add(token, asked);
      case "event_edit": return this.edit(token, asked);
      case "event_delete": return this.drop(token, id(asked.id));
      default: throw new Problem("Eevee's relay can't do that. Set it up again in Settings, so it's the newest.");
    }
  }

  private async call<T>(token: string, path: string, method = "GET", body?: object): Promise<T> {
    const mail = path.startsWith("/gmail/") || path.startsWith("/upload/gmail/");
    const base = this.env.GOOGLE_URL || (mail ? "https://gmail.googleapis.com" : "https://www.googleapis.com");
    const r = await fetch(base + path, {
      method, redirect: "manual", headers: { Authorization: `Bearer ${token}`, ...(body ? { "Content-Type": "application/json" } : {}) }, ...(body ? { body: JSON.stringify(body) } : {}),
    });
    if (r.status === 204) return {} as T;
    const said = (await r.json().catch(() => ({}))) as { error?: { message?: string; errors?: { reason?: string }[]; details?: { reason?: string }[] } };
    if (r.ok) return said as T;
    const why = [...(said.error?.errors ?? []), ...(said.error?.details ?? [])].map((e) => e.reason ?? "").join(" ");
    const what = mail ? "Gmail" : "Google Calendar";
    if (r.status === 401) {
      this.pass = null;
      throw new Problem("Google has ended the sign-in. Connect it again in Eevee's Settings on your Mac.", 409);
    }
    if (/accessNotConfigured|SERVICE_DISABLED/.test(why)) throw new Problem(`${what} isn't turned on for your Google connection yet. Choose Turn on Gmail and Calendar in Eevee's Settings on your Mac, under Accounts.`, 409);
    if (/insufficientPermissions|SCOPE_INSUFFICIENT/.test(why)) throw new Problem(`Eevee wasn't allowed to use ${what}. Connect Google again on your Mac and tick every box.`, 409);
    if (r.status === 429 || /rateLimitExceeded/i.test(why)) throw new Problem(`${what} is busy. Try again in a moment.`, 429);
    if (r.status === 404 || r.status === 410) throw new Problem("That isn't there any more.", 404);
    if (r.status >= 500) throw new Problem(`${what} couldn't be reached.`, 502);
    throw new Problem(`${what} refused that.`, 400);
  }

  private async me(token: string): Promise<object> {
    const { emailAddress } = await this.call<{ emailAddress: string }>(token, "/gmail/v1/users/me/profile");
    await this.call(token, "/calendar/v3/calendars/primary/events?maxResults=1&fields=summary");
    return { address: emailAddress };
  }

  private async find(token: string, query: string, limit: number): Promise<object> {
    const search = new URLSearchParams({ maxResults: String(limit), ...(query ? { q: query } : { labelIds: "INBOX" }) });
    const { messages = [] } = await this.call<{ messages?: { id: string }[] }>(token, `/gmail/v1/users/me/messages?${search}`);
    const heads = "format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date";
    const found: Message[] = [];
    for (let i = 0; i < messages.length; i += 6) {
      found.push(...(await Promise.all(messages.slice(i, i + 6).map((m) => this.call<Message>(token, `/gmail/v1/users/me/messages/${id(m.id)}?${heads}`)))));
    }
    return { items: found.map(row) };
  }

  private async read(token: string, which: string): Promise<object> {
    const m = await this.call<Message>(token, `/gmail/v1/users/me/messages/${which}?format=full`);
    const found = { plain: "", html: "", files: [] as string[] };
    look(m.payload, found);
    return {
      letter: {
        ...row(m), to: head(m, "To"), cc: head(m, "Cc"), text: (found.plain.trim() || words(found.html)).slice(0, MOST_TEXT), attachments: found.files,
        message_id: head(m, "Message-ID"), references: head(m, "References"), reply_to: address(head(m, "Reply-To") || head(m, "From")), thread: m.threadId,
      },
    };
  }

  private async send(token: string, asked: Asked): Promise<object> {
    const once = text(asked.once, 64);
    if (!/^[0-9a-f-]{36}$/.test(once)) throw new Problem("That email has no number of its own, so it wasn't sent.");
    const people = (given: unknown): string[] => text(given, 2000).split(/[,;]/).map((a) => address(a)).filter(Boolean);
    const to = people(asked.to), cc = people(asked.cc), bcc = people(asked.bcc), all = [...to, ...cc, ...bcc];
    if (!to.length || all.length > 20 || !all.every((a) => ADDRESS.test(a))) throw new Problem("Check the address. It doesn't look like an email address.");
    const body = text(asked.body, 100_000);
    if (!body.trim()) throw new Problem("The email is empty.");
    const files = (Array.isArray(asked.files) ? asked.files : []) as File[];
    if (!files.every((f) => typeof f?.name === "string" && typeof f.type === "string" && typeof f.data === "string" && /^[A-Za-z0-9+/=]*$/.test(f.data))) throw new Problem("A file couldn't be attached, so nothing was sent.");
    const answering = asked.reply_to ? await this.call<Message>(token, `/gmail/v1/users/me/messages/${id(asked.reply_to)}?format=metadata&metadataHeaders=Message-ID&metadataHeaders=References`) : null;
    const now = Date.now();
    this.sql.exec("DELETE FROM sent WHERE at < ?", now - 86_400_000);
    if (this.sql.exec("SELECT 1 FROM sent WHERE id=?", once).toArray().length) return { sent: all, again: true };
    if (this.sql.exec<{ n: number }>("SELECT count(*) n FROM sent").one().n >= A_DAY) throw new Problem(`That's ${A_DAY} emails in a day, which is Eevee's limit.`, 429);
    this.sql.exec("INSERT INTO sent VALUES(?,?)", once, now);
    const raw = letter(to, text(asked.subject, 500), body, files, answering && { id: head(answering, "Message-ID"), references: head(answering, "References") }, cc, bcc);
    try {
      await this.call(token, "/gmail/v1/users/me/messages/send", "POST", { raw: web(new TextEncoder().encode(raw)), ...(answering ? { threadId: answering.threadId } : {}) });
    } catch (e) {
      if (e instanceof Problem && e.status < 500) {
        this.sql.exec("DELETE FROM sent WHERE id=?", once);
        throw e;
      }
      throw new Problem("The email may not have been sent. Check Sent in Gmail before trying again.", 502);
    }
    return { sent: all };
  }

  private async events(token: string, asked: Asked): Promise<object> {
    const from = text(asked.from, 40), to = text(asked.to, 40);
    if (![from, to].every((t) => TIME.test(t) && /(Z|[+-]\d\d:\d\d)$/.test(t))) throw new Problem("That isn't a time.");
    const search = new URLSearchParams({ timeMin: from, timeMax: to, singleEvents: "true", orderBy: "startTime", maxResults: "50", ...(asked.query ? { q: text(asked.query, 200) } : {}) });
    const { items = [] } = await this.call<{ items?: Event[] }>(token, `/calendar/v3/calendars/primary/events?${search}`);
    return { items: items.filter((e) => e.status !== "cancelled").map(event) };
  }

  private async add(token: string, asked: Asked): Promise<object> {
    const title = text(asked.title, 300).trim(), start = text(asked.start, 40), end = text(asked.end, 40), zone = text(asked.zone, 60);
    if (!title || !TIME.test(start) || !TIME.test(end) || start.includes("T") !== end.includes("T")) throw new Problem("An event needs a name, a start and an end.");
    const guests = (Array.isArray(asked.guests) ? asked.guests : []).map((g) => address(text(g, 300)));
    if (guests.length > 20 || !guests.every((g) => ADDRESS.test(g))) throw new Problem("Check the guests' addresses.");
    const at = (t: string): object => (t.includes("T") ? { dateTime: t, ...(zone ? { timeZone: zone } : {}) } : { date: t });
    const made = await this.call<Event>(token, `/calendar/v3/calendars/primary/events?sendUpdates=${guests.length ? "all" : "none"}`, "POST", {
      summary: title, start: at(start), end: at(end), location: text(asked.where, 300) || undefined, description: text(asked.notes, 4000) || undefined,
      ...(guests.length ? { attendees: guests.map((email) => ({ email })) } : {}),
    });
    return { event: event(made) };
  }

  private async edit(token: string, asked: Asked): Promise<object> {
    const path = `/calendar/v3/calendars/primary/events/${id(asked.id)}`, now = await this.call<Event>(token, path);
    if (!mayChange(now)) throw new Problem("Someone else made that event, so only they can change it.", 409);
    const next: Record<string, unknown> = {};
    if (asked.title !== undefined) {
      next.summary = text(asked.title, 300).trim();
      if (!next.summary) throw new Problem("An event needs a name.");
    }
    if (asked.start !== undefined || asked.end !== undefined) {
      const start = text(asked.start, 40), end = text(asked.end, 40), zone = text(asked.zone, 60);
      if (!TIME.test(start) || !TIME.test(end) || start.includes("T") !== end.includes("T")) throw new Problem("An event needs a start and an end.");
      if (Date.parse(end) <= Date.parse(start)) throw new Problem("It has to end after it starts.");
      const at = (t: string): object => (t.includes("T") ? { dateTime: t, date: null, ...(zone ? { timeZone: zone } : {}) } : { date: t, dateTime: null, timeZone: null });
      Object.assign(next, { start: at(start), end: at(end) });
    }
    if (asked.where !== undefined) next.location = text(asked.where, 300);
    if (asked.guests !== undefined) {
      const guests = (Array.isArray(asked.guests) ? asked.guests : []).map((g) => address(text(g, 300)));
      if (guests.length > 100 || !guests.every((g) => ADDRESS.test(g))) throw new Problem("Check the guests' addresses.");
      next.attendees = guests.map((email) => now.attendees?.find((a) => a.email.toLowerCase() === email.toLowerCase()) ?? { email });
    }
    if (!Object.keys(next).length) return { event: event(now) };
    const told = now.attendees?.length || (next.attendees as unknown[] | undefined)?.length;
    return { event: event(await this.call<Event>(token, `${path}?sendUpdates=${told ? "all" : "none"}`, "PATCH", next)) };
  }

  private async drop(token: string, which: string): Promise<object> {
    await this.call(token, `/calendar/v3/calendars/primary/events/${which}?sendUpdates=all`, "DELETE");
    return { deleted: true };
  }
}

function text(given: unknown, most: number): string {
  return typeof given === "string" ? given.slice(0, most) : "";
}

function id(given: unknown): string {
  if (typeof given !== "string" || !ID.test(given)) throw new Problem("That isn't there any more.", 404);
  return given;
}

function head(m: { payload?: Part }, name: string): string {
  return (m.payload?.headers?.find((h) => h.name.toLowerCase() === name.toLowerCase())?.value ?? "").replace(/[\r\n]+/g, " ").slice(0, 4000);
}

function address(from: string): string {
  const open = from.lastIndexOf("<"), close = from.indexOf(">", open);
  return (open >= 0 && close > open ? from.slice(open + 1, close) : from).trim();
}

function row(m: Message): object {
  const from = head(m, "From"), open = from.lastIndexOf("<");
  const name = (open > 0 ? from.slice(0, open) : "").trim().replace(/^"|"$/g, "");
  return {
    id: m.id, from: name || address(from), address: address(from), subject: head(m, "Subject"), date: new Date(Number(m.internalDate ?? 0)).toISOString(),
    unread: m.labelIds?.includes("UNREAD") ?? false, text: plain(m.snippet ?? ""),
  };
}

function mayChange(e: Event): boolean {
  return e.organizer?.self !== false || !!e.guestsCanModify;
}

function event(e: Event): object {
  return {
    id: e.id, title: e.summary ?? "Busy", start: e.start?.dateTime ?? e.start?.date ?? "", end: e.end?.dateTime ?? e.end?.date ?? "", all_day: !e.start?.dateTime,
    where: e.location ?? "", notes: words(e.description ?? "").slice(0, 1000), guests: (e.attendees ?? []).map((a) => a.email).slice(0, 100), repeats: !!e.recurringEventId, can_change: mayChange(e),
  };
}

function look(part: Part | undefined, found: { plain: string; html: string; files: string[] }, deep = 0): void {
  if (!part || deep > 12) return;
  if (part.filename) found.files.push(part.filename.slice(0, 200));
  else if (part.mimeType === "text/plain") found.plain += read(part.body?.data);
  else if (part.mimeType === "text/html") found.html += read(part.body?.data);
  for (const p of part.parts ?? []) look(p, found, deep + 1);
}

function read(data: string | undefined): string {
  return data ? new TextDecoder().decode(bytes(data)) : "";
}

function bytes(data: string): Uint8Array {
  return Uint8Array.from(atob(data.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
}

function base64(data: Uint8Array): string {
  let out = "";
  for (let i = 0; i < data.length; i += 8190) out += btoa(String.fromCharCode(...data.subarray(i, i + 8190)));
  return out;
}

function web(data: Uint8Array): string {
  return base64(data).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const NAMED: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", rsquo: "’", lsquo: "‘", ldquo: "“", rdquo: "”", ndash: "–", mdash: "—", hellip: "…" };

function plain(markup: string): string {
  return markup.replace(/&(#x[0-9a-f]{1,6}|#\d{1,7}|[a-z]{2,8});/gi, (all, name: string) => {
    if (name[0] !== "#") return NAMED[name.toLowerCase()] ?? all;
    const code = name[1]?.toLowerCase() === "x" ? parseInt(name.slice(2), 16) : Number(name.slice(1));
    return code > 0 && code < 0x110000 && !(code >= 0xd800 && code < 0xe000) ? String.fromCodePoint(code) : "";
  });
}

function words(markup: string): string {
  const out: string[] = [], low = markup.toLowerCase();
  let at = 0;
  while (at < markup.length) {
    const tag = markup.indexOf("<", at);
    if (tag < 0) { out.push(markup.slice(at)); break; }
    out.push(markup.slice(at, tag));
    const hidden = ["style", "script", "head", "title"].find((n) => low.startsWith(n, tag + 1) && !/[a-z]/.test(low[tag + 1 + n.length] ?? ""));
    const from = hidden ? low.indexOf(`</${hidden}`, tag) : tag;
    const close = from < 0 ? -1 : markup.indexOf(">", from);
    if (close < 0) break;
    if (/^<\/?(p|div|br|tr|li|h[1-6])\b/.test(low.slice(tag, tag + 6))) out.push("\n");
    at = close + 1;
  }
  return plain(out.join("")).replace(/[^\S\n]+/g, " ").split("\n").map((l) => l.trim()).join("\n").replace(/\n{3,}/g, "\n\n").trim();
}

function said(line: string): string {
  const clean = line.replace(/[\r\n]+/g, " ").trim();
  if (/^[\x20-\x7e]*$/.test(clean)) return clean;
  const out: string[] = [];
  let part = "";
  for (const c of clean) {
    if (new TextEncoder().encode(part + c).length > 42) { out.push(part); part = ""; }
    part += c;
  }
  return [...out, part].map((p) => `=?UTF-8?B?${base64(new TextEncoder().encode(p))}?=`).join("\r\n ");
}

function folded(data: string): string {
  return data.replace(/.{76}/g, "$&\r\n");
}

export function letter(to: string[], subject: string, body: string, files: File[], answering: { id: string; references: string } | null, cc: string[] = [], bcc: string[] = []): string {
  const heads = [`To: ${to.join(", ")}`, ...(cc.length ? [`Cc: ${cc.join(", ")}`] : []), ...(bcc.length ? [`Bcc: ${bcc.join(", ")}`] : []), `Subject: ${said(subject)}`, "MIME-Version: 1.0"];
  if (answering && /^<[^\s<>]+>$/.test(answering.id)) {
    const before = answering.references.match(/<[^\s<>]+>/g) ?? [];
    heads.push(`In-Reply-To: ${answering.id}`, `References: ${[...before.slice(-20), answering.id].join("\r\n ")}`);
  }
  const main = `Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${folded(base64(new TextEncoder().encode(body.replace(/\r?\n/g, "\r\n"))))}\r\n`;
  if (!files.length) return `${heads.join("\r\n")}\r\n${main}`;
  const edge = `eevee-${crypto.randomUUID()}`;
  const parts = files.map((f) => {
    const type = /^[a-z0-9.+-]+\/[a-z0-9.+-]+$/i.test(f.type) ? f.type : "application/octet-stream";
    return `Content-Type: ${type}\r\nContent-Transfer-Encoding: base64\r\nContent-Disposition: attachment; filename*=UTF-8''${encodeURIComponent(f.name.slice(0, 200)).replace(/['()*]/g, (c) => `%${c.charCodeAt(0).toString(16)}`)}\r\n\r\n${folded(f.data)}\r\n`;
  });
  return `${heads.join("\r\n")}\r\nContent-Type: multipart/mixed; boundary="${edge}"\r\n\r\n${[main, ...parts].map((p) => `--${edge}\r\n${p}`).join("")}--${edge}--\r\n`;
}

async function unseal(key: string, sealed: string): Promise<Access | null> {
  try {
    const raw = bytes(key), all = bytes(sealed);
    if (raw.length !== 32 || all.length < 29) return null;
    const opener = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["decrypt"]);
    const open = await crypto.subtle.decrypt({ name: "AES-GCM", iv: all.subarray(0, 12), additionalData: new TextEncoder().encode("eevee google 1") }, opener, all.subarray(12));
    const access = JSON.parse(new TextDecoder().decode(open)) as Access;
    return [access.client, access.secret, access.refresh].every((v) => typeof v === "string" && v) ? access : null;
  } catch {
    return null;
  }
}

export async function google(request: Request, stub: DurableObjectStub<Google>, mac: boolean, same: (a: string, b: string) => Promise<boolean>): Promise<Response> {
  const path = new URL(request.url).pathname.split("/").slice(2), say = (what: object, status = 200) => Response.json(what, { status, headers: { "Cache-Control": "no-store" } });
  if (!mac) {
    const [phone = "", pass = ""] = (request.headers.get("X-Eevee-Phone") ?? "").split(".");
    const known = /^[0-9a-f]{16}$/.test(phone) ? await stub.passOf(phone) : null;
    if (!known || !(await same(pass, known))) return say({ problem: "This iPhone may not use Google. Turn it on in Eevee's Settings on your Mac, under iPhone." }, 403);
  }
  const length = Number(request.headers.get("Content-Length") ?? 0);
  if (length > MOST) return say({ problem: "That's too large to email." }, 413);
  const given = request.method === "GET" || request.method === "DELETE" ? {} : ((await request.json().catch(() => null)) as Asked | null);
  if (!given || typeof given !== "object") return say({ problem: "Not allowed" }, 400);
  if (mac && path[0] === "phones" && request.method === "PUT") {
    const phones = given.phones as { id: string; pass: string }[];
    if (!Array.isArray(phones) || phones.length > 8 || !phones.every((p) => /^[0-9a-f]{16}$/.test(p?.id) && /^[0-9a-f]{64}$/.test(p?.pass))) return say({ problem: "Not allowed" }, 400);
    await stub.allow(phones);
    return say({ ok: true });
  }
  if (mac && !path[0] && request.method === "PUT") {
    if (typeof given.sealed !== "string" || !/^[A-Za-z0-9_-]{40,8000}$/.test(given.sealed)) return say({ problem: "Not allowed" }, 400);
    await stub.hold(given.sealed);
    return say({ ok: true });
  }
  if (mac && !path[0] && request.method === "DELETE") {
    await stub.forget();
    return say({ ok: true });
  }
  if (path[0] || request.method !== "POST") return say({ problem: "Not found" }, 404);
  const { status, said } = await stub.act(request.headers.get("X-Eevee-Key") ?? "", given);
  return say(said, status);
}
