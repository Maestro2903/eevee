import { DurableObject } from "cloudflare:workers";

type Phone = { id: string; pass: string };
type Same = (a: string, b: string) => Promise<boolean>;
type Item = { id: string; seq: number; sealed: string; gone?: true };

const SEALED = /^[A-Za-z0-9_-]{40,1000000}$/;
const ID = /^[0-9a-f]{32}$/;
const TAG = /^[0-9a-f]{32}$/;
const MOST_CHATS = 3000;
const MOST_ROWS = 30_000;
const MOST_ANSWER = 1_500_000;

export class Chats extends DurableObject {
  private readonly sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: object) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS chat(id TEXT PRIMARY KEY, seq INTEGER NOT NULL UNIQUE, sealed TEXT NOT NULL, gone INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS count(one INTEGER PRIMARY KEY CHECK (one = 1), seq INTEGER NOT NULL, born TEXT NOT NULL, lock TEXT NOT NULL);
      INSERT OR IGNORE INTO count VALUES(1, 0, lower(hex(randomblob(16))), '');
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);`);
  }

  allow(phones: Phone[], lock: string): void {
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("UPDATE count SET lock = ?", lock);
      this.sql.exec("DELETE FROM phone");
      for (const p of phones) this.sql.exec("INSERT OR REPLACE INTO phone VALUES(?,?)", p.id, p.pass);
    });
  }

  passOf(phone: string): string | null {
    return (this.sql.exec("SELECT pass FROM phone WHERE id=?", phone).toArray()[0]?.pass as string | undefined) ?? null;
  }

  lock(): string {
    return this.sql.exec("SELECT lock FROM count").one().lock as string;
  }

  after(seq: number): { items: Item[]; more: boolean; born: string } {
    const items: Item[] = [], born = this.sql.exec("SELECT born FROM count").one().born as string;
    let size = 0;
    for (const row of this.sql.exec("SELECT id, seq, sealed, gone FROM chat WHERE seq > ? ORDER BY seq", seq)) {
      const sealed = row.sealed as string;
      size += sealed.length;
      if (items.length && (size > MOST_ANSWER || items.length >= 500)) return { items, more: true, born };
      items.push({ id: row.id as string, seq: row.seq as number, sealed, ...(row.gone ? { gone: true as const } : {}) });
    }
    return { items, more: false, born };
  }

  hold(id: string, sealed: string, was: number, gone: boolean): { seq: number } | { problem: "changed" | "gone" | "full"; sealed?: string } {
    return this.ctx.storage.transactionSync(() => {
      const now = this.sql.exec("SELECT seq, sealed, gone FROM chat WHERE id=?", id).toArray()[0];
      if (now?.gone) return gone ? { seq: now.seq as number } : { problem: "gone", sealed: now.sealed as string };
      if (!gone && ((now?.seq as number | undefined) ?? 0) !== was) return { problem: "changed" };
      if (!now) {
        const n = this.sql.exec("SELECT COUNT(*) AS every, COUNT(CASE WHEN gone = 0 THEN 1 END) AS here FROM chat").one();
        if ((n.every as number) >= MOST_ROWS || (!gone && (n.here as number) >= MOST_CHATS)) return { problem: "full" };
      }
      const seq = this.sql.exec("UPDATE count SET seq = seq + 1 RETURNING seq").one().seq as number;
      this.sql.exec("INSERT OR REPLACE INTO chat VALUES(?,?,?,?)", id, seq, sealed, gone ? 1 : 0);
      return { seq };
    });
  }

  forget(lock: string): string {
    return this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM chat");
      this.sql.exec("UPDATE count SET seq = 0, born = lower(hex(randomblob(16))), lock = ?", lock);
      return this.sql.exec("SELECT born FROM count").one().born as string;
    });
  }
}

export async function chats(request: Request, stub: DurableObjectStub<Chats>, mac: boolean, same: Same): Promise<Response> {
  const url = new URL(request.url), path = url.pathname.split("/").slice(2), say = (what: object, status = 200) => Response.json(what, { status, headers: { "Cache-Control": "no-store" } });
  if (!mac) {
    const [phone = "", pass = ""] = (request.headers.get("X-Eevee-Phone") ?? "").split(".");
    const known = /^[0-9a-f]{16}$/.test(phone) ? await stub.passOf(phone) : null;
    if (!known || !(await same(pass, known))) return say({ problem: "This iPhone may not see your chats here. Turn it on in Eevee's Settings on your Mac, under iPhone." }, 403);
  }
  const [first = "", ...rest] = path, lock = request.headers.get("X-Eevee-Lock") ?? "";
  if (first !== "phones" && request.method !== "DELETE" && (!TAG.test(lock) || lock !== (await stub.lock()))) return say({ problem: "Your chats have a new lock. Connect to your Mac once to get it." }, 423);
  if (!first && request.method === "GET") {
    const after = Number(url.searchParams.get("after") ?? 0);
    return Number.isSafeInteger(after) && after >= 0 ? say(await stub.after(after)) : say({ problem: "Not allowed" }, 400);
  }
  if (!first && request.method === "DELETE" && mac) {
    if (!TAG.test(lock)) return say({ problem: "Not allowed" }, 400);
    return say({ ok: true, born: await stub.forget(lock) });
  }
  if (rest.length || request.method !== "PUT") return say({ problem: "Not found" }, 404);
  if (Number(request.headers.get("Content-Length") ?? 0) > 1_010_000) return say({ problem: "That's too large." }, 413);
  if (first === "phones") {
    const phones = ((await request.json().catch(() => null)) as { phones?: Phone[] } | null)?.phones;
    if (!mac || !Array.isArray(phones) || phones.length > 8 || !TAG.test(lock) || !phones.every((p) => /^[0-9a-f]{16}$/.test(p?.id) && /^[0-9a-f]{64}$/.test(p?.pass))) return say({ problem: "Not allowed" }, 400);
    await stub.allow(phones, lock);
    return say({ ok: true });
  }
  if (!ID.test(first)) return say({ problem: "Not found" }, 404);
  const given = (await request.json().catch(() => null)) as { sealed?: unknown; was?: unknown; gone?: unknown } | null;
  if (typeof given?.sealed !== "string" || !SEALED.test(given.sealed) || !Number.isSafeInteger(given.was)) return say({ problem: "Not allowed" }, 400);
  const held = await stub.hold(first, given.sealed, given.was as number, given.gone === true);
  if ("seq" in held) return say(held);
  return held.problem === "full" ? say({ problem: "There's no room for more chats." }, 507) : say(held, held.problem === "gone" ? 410 : 409);
}
