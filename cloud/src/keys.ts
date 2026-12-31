import { DurableObject } from "cloudflare:workers";

type Phone = { id: string; pass: string };
type Login = { name: string; sealed: string; turn: number };
type Same = (a: string, b: string) => Promise<boolean>;

const BOXES = ["ai", "mac"];
const SEALED = /^[A-Za-z0-9_-]{40,200000}$/;
const NAME = /^[a-z0-9_-]{1,60}$/;
const TAG = /^[0-9a-f]{32}$/;
const MOST_LOGINS = 60;

export class Keys extends DurableObject {
  private readonly sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: object) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS held(box TEXT PRIMARY KEY, sealed TEXT, turn INTEGER);
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);
      CREATE TABLE IF NOT EXISTS login(name TEXT PRIMARY KEY, sealed TEXT NOT NULL, turn INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS sharer(id TEXT PRIMARY KEY, pass TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS latch(one INTEGER PRIMARY KEY CHECK (one = 1), tag TEXT NOT NULL, turn INTEGER NOT NULL);
      INSERT OR IGNORE INTO latch VALUES(1, '', 0);`);
  }

  allow(phones: Phone[]): void {
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM phone");
      for (const p of phones) this.sql.exec("INSERT OR REPLACE INTO phone VALUES(?,?)", p.id, p.pass);
    });
  }

  passOf(phone: string): string | null {
    return (this.sql.exec("SELECT pass FROM phone WHERE id=?", phone).toArray()[0]?.pass as string | undefined) ?? null;
  }

  read(box: string): { sealed: string; turn: number } | null {
    const row = this.sql.exec("SELECT sealed, turn FROM held WHERE box=?", box).toArray()[0];
    return row ? { sealed: row.sealed as string, turn: row.turn as number } : null;
  }

  hold(box: string, sealed: string, was: number): number | null {
    return this.ctx.storage.transactionSync(() => {
      const now = this.read(box)?.turn ?? 0;
      if (now !== was) return null;
      this.sql.exec("INSERT OR REPLACE INTO held VALUES(?,?,?)", box, sealed, now + 1);
      return now + 1;
    });
  }

  share(phones: Phone[], tag: string, was: number | null): boolean {
    return this.ctx.storage.transactionSync(() => {
      if (was !== null && this.turn() !== was) return false;
      if (this.tag() !== tag) this.sql.exec("DELETE FROM login");
      this.sql.exec("UPDATE latch SET tag = ?", tag);
      this.sql.exec("DELETE FROM sharer");
      for (const p of phones) this.sql.exec("INSERT OR REPLACE INTO sharer VALUES(?,?)", p.id, p.pass);
      return true;
    });
  }

  turn(): number {
    return this.sql.exec("SELECT turn FROM latch").one().turn as number;
  }

  tag(): string {
    return this.sql.exec("SELECT tag FROM latch").one().tag as string;
  }

  sharerPass(phone: string): string | null {
    return (this.sql.exec("SELECT pass FROM sharer WHERE id=?", phone).toArray()[0]?.pass as string | undefined) ?? null;
  }

  logins(name = ""): Login[] {
    const rows = name ? this.sql.exec("SELECT name, sealed, turn FROM login WHERE name=?", name) : this.sql.exec("SELECT name, sealed, turn FROM login ORDER BY name");
    return rows.toArray().map((r) => ({ name: r.name as string, sealed: r.sealed as string, turn: r.turn as number }));
  }

  allLogins(): { items: Login[]; turn: number } {
    return this.ctx.storage.transactionSync(() => ({ items: this.logins(), turn: this.turn() }));
  }

  login(name: string, sealed: string, was: number, tag: string, phone: string): number | "changed" | "gone" | "full" | "lock" {
    return this.ctx.storage.transactionSync(() => {
      if (this.tag() !== tag || (phone && this.sharerPass(phone) === null)) return "lock";
      const now = this.logins(name)[0];
      if (!now && phone) return "gone";
      if ((now?.turn ?? 0) !== was) return "changed";
      if (!now && (this.sql.exec("SELECT COUNT(*) AS n FROM login").one().n as number) >= MOST_LOGINS) return "full";
      this.sql.exec("UPDATE latch SET turn = turn + 1");
      const turn = this.turn();
      this.sql.exec("INSERT OR REPLACE INTO login VALUES(?,?,?)", name, sealed, turn);
      return turn;
    });
  }

  signOut(name: string, tag: string, was: number | null): boolean {
    return this.ctx.storage.transactionSync(() => {
      const now = this.logins(name)[0];
      if (this.tag() !== tag || (now && was !== null && now.turn !== was)) return false;
      this.sql.exec("DELETE FROM login WHERE name=?", name);
      return true;
    });
  }

  forget(): void {
    for (const table of ["held", "phone"]) this.sql.exec(`DELETE FROM ${table}`);
  }
}

const phonesIn = (given: { phones?: Phone[] } | null): Phone[] | null => {
  const phones = given?.phones;
  return Array.isArray(phones) && phones.length <= 8 && phones.every((p) => /^[0-9a-f]{16}$/.test(p?.id) && /^[0-9a-f]{64}$/.test(p?.pass)) ? phones : null;
};

export async function logins(request: Request, stub: DurableObjectStub<Keys>, mac: boolean, same: Same): Promise<Response> {
  const path = new URL(request.url).pathname.split("/").slice(2), say = (what: object, status = 200) => Response.json(what, { status, headers: { "Cache-Control": "no-store" } });
  const [first = ""] = path, name = path.length === 1 && NAME.test(first) ? first : "", tag = request.headers.get("X-Eevee-Lock") ?? "";
  let id = "";
  if (!mac) {
    const [phone = "", pass = ""] = (request.headers.get("X-Eevee-Phone") ?? "").split(".");
    const known = /^[0-9a-f]{16}$/.test(phone) ? await stub.sharerPass(phone) : null;
    if (!known || !(await same(pass, known))) return say({ problem: "This iPhone may not use your accounts. Turn it on in Eevee's Settings on your Mac, under iPhone." }, 403);
    id = phone;
  }
  if (!TAG.test(tag)) return say({ problem: "Not allowed" }, 400);
  if (Number(request.headers.get("Content-Length") ?? 0) > 210_000) return say({ problem: "That's too large." }, 413);
  const given = request.method === "PUT" ? ((await request.json().catch(() => null)) as { phones?: Phone[]; sealed?: unknown; was?: unknown } | null) : null;
  if (mac && first === "phones" && path.length === 1 && request.method === "PUT") {
    const phones = phonesIn(given);
    if (!phones) return say({ problem: "Not allowed" }, 400);
    if (given?.was !== undefined && !Number.isSafeInteger(given.was)) return say({ problem: "Not allowed" }, 400);
    return (await stub.share(phones, tag, (given?.was as number | undefined) ?? null)) ? say({ ok: true }) : say({ problem: "They were changed somewhere else." }, 409);
  }
  if ((await stub.tag()) !== tag) return say({ problem: "These were locked again." }, 423);
  if (request.method === "GET" && !first && path.length <= 1) return say({ ...(await stub.allLogins()) });
  if (!name || name === "phones") return say({ problem: "Not found" }, 404);
  if (request.method === "GET") {
    const [one] = await stub.logins(name);
    return one ? say(one) : say({ problem: "That account isn't here." }, 404);
  }
  if (request.method === "DELETE" && mac) {
    const was = new URL(request.url).searchParams.get("was");
    if (was !== null && !/^\d{1,15}$/.test(was)) return say({ problem: "Not allowed" }, 400);
    return (await stub.signOut(name, tag, was === null ? null : Number(was))) ? say({ ok: true }) : say({ problem: "It was changed somewhere else." }, 409);
  }
  if (request.method !== "PUT") return say({ problem: "Not found" }, 404);
  if (typeof given?.sealed !== "string" || !SEALED.test(given.sealed) || !Number.isSafeInteger(given.was)) return say({ problem: "Not allowed" }, 400);
  const turn = await stub.login(name, given.sealed, given.was as number, tag, id);
  if (typeof turn === "number") return say({ turn });
  const why = { changed: ["It was changed somewhere else.", 409], gone: ["That account isn't here.", 404], full: ["There are too many accounts.", 507], lock: ["These were locked again.", 423] } as const;
  return say({ problem: why[turn][0] }, why[turn][1]);
}

export async function keys(request: Request, stub: DurableObjectStub<Keys>, mac: boolean, same: Same): Promise<Response> {
  const path = new URL(request.url).pathname.split("/").slice(2), say = (what: object, status = 200) => Response.json(what, { status, headers: { "Cache-Control": "no-store" } });
  if (!mac) {
    const [phone = "", pass = ""] = (request.headers.get("X-Eevee-Phone") ?? "").split(".");
    const known = /^[0-9a-f]{16}$/.test(phone) ? await stub.passOf(phone) : null;
    if (!known || !(await same(pass, known))) return say({ problem: "This iPhone may not use your keys. Turn it on in Eevee's Settings on your Mac, under iPhone." }, 403);
    if (path.length !== 1 || path[0] !== "ai" || request.method !== "GET") return say({ problem: "Not allowed" }, 403);
  }
  const [first = ""] = path, box = path.length === 1 && BOXES.includes(first) ? first : "";
  if (box && request.method === "GET") {
    const held = await stub.read(box);
    return held ? say(held) : say({ problem: "There are no keys here." }, 404);
  }
  if (!path[0] && request.method === "DELETE") {
    await stub.forget();
    return say({ ok: true });
  }
  if (request.method !== "PUT") return say({ problem: "Not found" }, 404);
  if (Number(request.headers.get("Content-Length") ?? 0) > 210_000) return say({ problem: "That's too large." }, 413);
  const given = (await request.json().catch(() => null)) as { phones?: Phone[]; sealed?: unknown; was?: unknown } | null;
  if (path[0] === "phones" && path.length === 1) {
    const phones = phonesIn(given);
    if (!phones) return say({ problem: "Not allowed" }, 400);
    await stub.allow(phones);
    return say({ ok: true });
  }
  if (!box) return say({ problem: "Not found" }, 404);
  if (typeof given?.sealed !== "string" || !SEALED.test(given.sealed) || !Number.isSafeInteger(given.was)) return say({ problem: "Not allowed" }, 400);
  const turn = await stub.hold(box, given.sealed, given.was as number);
  return turn === null ? say({ problem: "They were changed somewhere else." }, 409) : say({ turn });
}
