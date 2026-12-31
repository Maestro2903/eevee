import { DurableObject } from "cloudflare:workers";

type Phone = { id: string; pass: string };
type Same = (a: string, b: string) => Promise<boolean>;

const BOXES = ["ai", "mac"];
const SEALED = /^[A-Za-z0-9_-]{40,200000}$/;

export class Keys extends DurableObject {
  private readonly sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: object) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS held(box TEXT PRIMARY KEY, sealed TEXT, turn INTEGER);
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);`);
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

  forget(): void {
    for (const table of ["held", "phone"]) this.sql.exec(`DELETE FROM ${table}`);
  }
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
    const phones = given?.phones;
    if (!Array.isArray(phones) || phones.length > 8 || !phones.every((p) => /^[0-9a-f]{16}$/.test(p?.id) && /^[0-9a-f]{64}$/.test(p?.pass))) return say({ problem: "Not allowed" }, 400);
    await stub.allow(phones);
    return say({ ok: true });
  }
  if (!box) return say({ problem: "Not found" }, 404);
  if (typeof given?.sealed !== "string" || !SEALED.test(given.sealed) || !Number.isSafeInteger(given.was)) return say({ problem: "Not allowed" }, 400);
  const turn = await stub.hold(box, given.sealed, given.was as number);
  return turn === null ? say({ problem: "They were changed somewhere else." }, 409) : say({ turn });
}
