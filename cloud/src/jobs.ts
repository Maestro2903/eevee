import Anthropic from "@anthropic-ai/sdk";
import { DurableObject } from "cloudflare:workers";
import { DELEGATE, HELPER, LEAD } from "./prompts";

export interface JobsEnv {
  ANTHROPIC_API_KEY?: string;
  ANTHROPIC_URL?: string;
}

const LEADS_ON = "claude-sonnet-5-6";
const HELPS_ON = "claude-haiku-5-5";
const AT_ONCE = 2;
const WAITING = 6;
const A_DAY = 20;
const STEPS = 14;
const HELPERS_AT_ONCE = 4;
const HELPERS_IN_A_JOB = 6;
const HELPER_STEPS = 6;
const TRIES = 5;
const KEPT = 7 * 86_400_000;
const LONGEST = 8000;
const LAST = "This is your last step, so no tool will run any more. Write the finished piece with what you have, and say what is missing.";

type Content = Anthropic.Beta.BetaContentBlockParam[];
type Turn = Anthropic.Beta.BetaMessageParam;
type Helper = { name: string; state: "working" | "done" | "failed"; report?: string };
type Used = Record<string, { new: number; kept: number; again: number; written: number; searches: number }>;
type Job = {
  id: string; title: string; task: string; status: "working" | "done" | "failed"; step: string; summary: string; body: string;
  made: number; steps: number; tries: number; container: string | null; helpers: string; used: string; next: number;
};

const web = (searches: number, pages: number, most: number): Anthropic.Beta.BetaToolUnion[] => [
  { type: "web_search_20260318", name: "web_search", max_uses: searches },
  { type: "web_fetch_20260318", name: "web_fetch", max_uses: pages, max_content_tokens: most },
];

export class Jobs extends DurableObject<JobsEnv> {
  private readonly sql: SqlStorage;
  private readonly going = new Map<string, AbortController>();

  constructor(ctx: DurableObjectState, env: JobsEnv) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS job(id TEXT PRIMARY KEY, title TEXT, task TEXT, status TEXT, step TEXT, summary TEXT DEFAULT '', body TEXT DEFAULT '',
        made INTEGER, steps INTEGER DEFAULT 0, tries INTEGER DEFAULT 0, container TEXT, helpers TEXT DEFAULT '{}', used TEXT DEFAULT '{}');
      CREATE TABLE IF NOT EXISTS turn(job TEXT, n INTEGER, role TEXT, content TEXT, PRIMARY KEY(job, n));
      CREATE TABLE IF NOT EXISTS begun(at INTEGER);
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);`);
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('job') WHERE name='next'").toArray().length) this.sql.exec("ALTER TABLE job ADD COLUMN next INTEGER NOT NULL DEFAULT 0");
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

  async list() {
    if (this.one("SELECT count(*) n FROM job WHERE status='working'") && !this.going.size && (await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now());
    return this.sql.exec<Job>("SELECT * FROM job ORDER BY made").toArray().map((j) => ({
      id: j.id, title: j.title, status: j.status, step: j.step, summary: j.summary, body: j.body, made: j.made / 1000,
      helpers: (Object.values(JSON.parse(j.helpers)) as Helper[]).map(({ name, state }) => ({ name, state, step: "" })),
      used: JSON.parse(j.used) as Used,
    }));
  }

  async start(title: string, task: string): Promise<{ id: string } | { problem: string }> {
    const now = Date.now();
    this.sql.exec("DELETE FROM begun WHERE at < ?", now - 86_400_000);
    if (this.one("SELECT count(*) n FROM job WHERE status='working'") >= WAITING) return { problem: `${WAITING} jobs are already waiting in the cloud. One has to finish first.` };
    if (this.one("SELECT count(*) n FROM begun") >= A_DAY) return { problem: `That's ${A_DAY} cloud jobs in a day, which is the limit. Try again tomorrow, or on your Mac.` };
    const id = crypto.randomUUID();
    const today = new Date(now).toLocaleDateString("en-GB", { weekday: "long", day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("INSERT INTO begun VALUES(?)", now);
      this.sql.exec("INSERT INTO job(id,title,task,status,step,made) VALUES(?,?,?,'working','Getting started',?)", id, title, task, now);
      this.say(id, "user", [{ type: "text", text: `The job:\n${task}\n\nToday is ${today}.` }]);
    });
    await this.ctx.storage.setAlarm(now);
    return { id };
  }

  forget(id: string): void {
    this.going.get(id)?.abort();
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM job WHERE id=?", id);
      this.sql.exec("DELETE FROM turn WHERE job=?", id);
    });
  }

  override async alarm(): Promise<void> {
    for (const { id } of this.sql.exec<{ id: string }>("SELECT id FROM job WHERE status!='working' AND made < ?", Date.now() - KEPT).toArray()) this.forget(id);
    const first = this.sql.exec<Job>("SELECT * FROM job WHERE status='working' ORDER BY made LIMIT ?", AT_ONCE).toArray();
    await Promise.all(first.filter((job) => job.next <= Date.now()).map((job) => this.advance(job)));
    const next = this.sql.exec<{ next: number }>("SELECT next FROM job WHERE status='working' ORDER BY made LIMIT ?", AT_ONCE).toArray().map((j) => j.next);
    if (next.length) await this.ctx.storage.setAlarm(Math.max(Date.now(), Math.min(...next)));
    else if (this.one("SELECT count(*) n FROM job")) await this.ctx.storage.setAlarm(Date.now() + 86_400_000);
  }

  private async advance(job: Job): Promise<void> {
    const stop = new AbortController();
    this.going.set(job.id, stop);
    try {
      await this.step(job, stop.signal);
      this.set(job.id, { tries: 0, next: 0 });
    } catch (e) {
      if (stop.signal.aborted) return;
      const again = e instanceof Anthropic.APIConnectionError || (e instanceof Anthropic.APIError && (e.status === undefined || e.status === 429 || e.status >= 500));
      if (again && job.tries + 1 < TRIES) {
        this.set(job.id, { tries: job.tries + 1, step: "Claude is busy. Trying again soon", next: Date.now() + 5000 * 2 ** job.tries });
        return;
      }
      this.end(job.id, "failed", why(e));
    } finally {
      this.going.delete(job.id);
    }
  }

  private async step(job: Job, signal: AbortSignal): Promise<void> {
    const claude = new Anthropic({ apiKey: this.env.ANTHROPIC_API_KEY ?? "", baseURL: this.env.ANTHROPIC_URL || undefined, maxRetries: 1 });
    const turns = this.sql.exec<{ role: string; content: string }>("SELECT role, content FROM turn WHERE job=? ORDER BY n", job.id).toArray()
      .map((t) => ({ role: t.role, content: JSON.parse(t.content) }) as Turn);
    const last = turns.at(-1)!;
    const calls = last.role === "assistant" ? (last.content as Content).filter((b) => b.type === "tool_use") : [];
    if (calls.length) {
      this.say(job.id, "user", await this.send(claude, job, calls, signal));
      return;
    }
    const final = job.steps + 1 >= STEPS && last.role === "user";
    const reply = await claude.beta.messages
      .stream({
        model: LEADS_ON, max_tokens: 32_000, system: LEAD, messages: final ? [...turns.slice(0, -1), { ...last, content: [...(last.content as Content), { type: "text", text: LAST }] }] : turns,
        ...(final ? { tool_choice: { type: "none" as const } } : {}), tools: [...web(8, 6, 20_000), DELEGATE],
        output_config: { effort: "medium" }, cache_control: { type: "ephemeral" }, betas: ["server-side-fallback-2026-07-01"], fallbacks: "default",
        ...(job.container ? { container: job.container } : {}),
      }, { signal })
      .finalMessage();
    if (!this.alive(job.id)) return;
    this.count(job.id, reply.model, reply.usage);
    this.say(job.id, "assistant", reply.content as Content);
    this.set(job.id, { steps: job.steps + 1, container: reply.container?.id ?? job.container });
    if (reply.stop_reason === "refusal") throw new Problem("Claude declined this job.");
    if (reply.stop_reason === "tool_use" || reply.stop_reason === "pause_turn") {
      if (job.steps + 1 >= STEPS) throw new Problem("The job grew too long to finish. Try asking for a smaller piece.");
      this.set(job.id, { step: reply.stop_reason === "tool_use" ? "Sending out helpers" : "Searching the web" });
      return;
    }
    const text = after(reply.content);
    if (!text) throw new Problem("The job grew too long to finish. Try asking for a smaller piece.");
    const [first = "", ...rest] = text.split("\n");
    this.end(job.id, "done", first.replace(/^[ #*]+|[ #*]+$/g, ""), `${rest.join("\n").trim()}${reply.stop_reason === "end_turn" ? "" : "\n\n*It was cut short here.*"}`);
  }

  private async send(claude: Anthropic, job: Job, calls: Content, signal: AbortSignal): Promise<Content> {
    const answers: Content = [];
    for (const call of calls) {
      if (call.type !== "tool_use") continue;
      const given = (call.input as { helpers?: unknown }).helpers;
      const team = Array.isArray(given) ? (given.filter((h) => typeof h?.name === "string" && typeof h?.task === "string") as { name: string; task: string }[]) : [];
      const state = JSON.parse(this.row(job.id)?.helpers ?? "{}") as Record<string, Helper>;
      const sent = Object.keys(state).filter((k) => !k.startsWith(call.id)).length;
      const most = Math.min(HELPERS_AT_ONCE, HELPERS_IN_A_JOB - sent);
      if (call.name !== DELEGATE.name || !team.length || team.length > most) {
        const text = most <= 0 ? "This job has used all its helpers. Finish it with what you have." : team.length ? `That's too many. You can send ${most} now.` : "That call wasn't complete. Try it again.";
        answers.push({ type: "tool_result", tool_use_id: call.id, content: text, is_error: true });
        continue;
      }
      const show = (key: string, helper: Helper) => {
        const now = JSON.parse(this.row(job.id)?.helpers ?? "{}") as Record<string, Helper>;
        now[key] = helper;
        const busy = Object.values(now).filter((h) => h.state === "working").length;
        this.set(job.id, { helpers: JSON.stringify(now), step: busy ? `${busy} of ${Object.keys(now).length} helpers at work` : "Putting it together" });
      };
      const found = await Promise.all(team.map(async (h, i) => {
        const key = `${call.id}-${i}`, name = h.name.trim().slice(0, 40), before = state[key];
        if (before?.report) return { helper: name, report: before.report };
        show(key, { name, state: "working" });
        try {
          const report = await this.help(claude, job.id, h.task, signal);
          show(key, { name, state: "done", report });
          return { helper: name, report };
        } catch (e) {
          show(key, { name, state: "failed" });
          return { helper: name, failed: why(e) };
        }
      }));
      answers.push({ type: "tool_result", tool_use_id: call.id, content: JSON.stringify(found), is_error: found.every((f) => "failed" in f) });
    }
    return answers;
  }

  private async help(claude: Anthropic, job: string, task: string, signal: AbortSignal): Promise<string> {
    const messages: Turn[] = [{ role: "user", content: `Today is ${new Date().toDateString()}.\n\nYour part:\n${task}` }];
    let container: string | undefined;
    for (let step = 0; step < HELPER_STEPS && this.alive(job); step++) {
      const reply = await claude.beta.messages.create({
        model: HELPS_ON, max_tokens: 8000, system: HELPER, messages, tools: web(3, 3, 12_000), output_config: { effort: "low" }, cache_control: { type: "ephemeral" },
        ...(container ? { container } : {}),
      }, { signal });
      this.count(job, reply.model, reply.usage);
      if (reply.stop_reason === "refusal") throw new Problem("Claude declined this part.");
      if (reply.stop_reason !== "pause_turn") {
        const report = after(reply.content);
        if (!report) throw new Problem("It came back with nothing.");
        return report;
      }
      messages.push({ role: "assistant", content: reply.content as Content });
      container = reply.container?.id ?? container;
    }
    throw new Problem("It ran out of steps.");
  }

  private one(query: string): number {
    return this.sql.exec<{ n: number }>(query).one().n;
  }

  private row(id: string): Job | undefined {
    return this.sql.exec<Job>("SELECT * FROM job WHERE id=?", id).toArray()[0];
  }

  private alive(id: string): boolean {
    return this.row(id)?.status === "working";
  }

  private say(job: string, role: string, content: Content): void {
    if (this.row(job)) this.sql.exec("INSERT INTO turn SELECT ?1, coalesce(max(n),0)+1, ?2, ?3 FROM turn WHERE job=?1", job, role, JSON.stringify(content));
  }

  private set(id: string, values: Partial<Job>): void {
    const names = Object.keys(values) as (keyof Job)[];
    this.sql.exec(`UPDATE job SET ${names.map((n) => `${n}=?`).join(",")} WHERE id=?`, ...names.map((n) => values[n] ?? null), id);
  }

  private end(id: string, status: Job["status"], summary: string, body = ""): void {
    this.set(id, { status, summary, body, step: "" });
    this.sql.exec("DELETE FROM turn WHERE job=?", id);
  }

  private count(id: string, model: string, u: Anthropic.Beta.BetaUsage): void {
    const used = JSON.parse(this.row(id)?.used ?? "{}") as Used, m = (used[model] ??= { new: 0, kept: 0, again: 0, written: 0, searches: 0 });
    m.new += u.input_tokens;
    m.kept += u.cache_creation_input_tokens ?? 0;
    m.again += u.cache_read_input_tokens ?? 0;
    m.written += u.output_tokens;
    m.searches += u.server_tool_use?.web_search_requests ?? 0;
    this.set(id, { used: JSON.stringify(used) });
  }
}

class Problem extends Error {}

function why(e: unknown): string {
  if (e instanceof Problem) return e.message;
  if (e instanceof Anthropic.AuthenticationError || e instanceof Anthropic.PermissionDeniedError) return "Claude refused the key. Turn cloud agents off and on again in Eevee's Settings on your Mac, under iPhone.";
  if (e instanceof Anthropic.APIError && /credit|billing/i.test(e.message)) return "Your Claude account is out of credit.";
  if (e instanceof Anthropic.APIError) return "Claude couldn't be reached.";
  console.error("job failed", e instanceof Error ? e.name : "unknown");
  return "Something went wrong with this job.";
}

function after(content: Anthropic.Beta.BetaContentBlock[]): string {
  const last = content.findLastIndex((b) => b.type.endsWith("tool_result"));
  return content.slice(last + 1).map((b) => (b.type === "text" ? b.text : "")).join("").trim();
}

export async function jobs(request: Request, stub: DurableObjectStub<Jobs>, on: boolean, mac: boolean, same: (a: string, b: string) => Promise<boolean>): Promise<Response> {
  const path = new URL(request.url).pathname.split("/").slice(2), say = (what: object, status = 200) => Response.json(what, { status, headers: { "Cache-Control": "no-store" } });
  if (!mac) {
    const [phone = "", pass = ""] = (request.headers.get("X-Eevee-Phone") ?? "").split(".");
    const known = /^[0-9a-f]{16}$/.test(phone) ? await stub.passOf(phone) : null;
    if (!known || !(await same(pass, known))) return say({ problem: "This iPhone isn't paired." }, 403);
  }
  if (path[0] === "phones" && request.method === "PUT") {
    const given = mac ? ((await body(request)) as { phones?: unknown }).phones : null;
    if (!Array.isArray(given) || given.length > 8 || !given.every((p) => /^[0-9a-f]{16}$/.test(p?.id) && /^[0-9a-f]{64}$/.test(p?.pass))) return say({ problem: "Not allowed" }, 403);
    await stub.allow(given);
    return say({ ok: true });
  }
  if (!path[0]) {
    if (request.method === "GET") return say({ on, jobs: await stub.list() });
    if (request.method === "POST") {
      if (!on) return say({ problem: "Cloud agents are off. Turn them on in Eevee's Settings on your Mac, under iPhone." }, 409);
      const { title, task } = (await body(request)) as { title?: unknown; task?: unknown };
      if (typeof task !== "string" || !task.trim() || task.length > LONGEST) return say({ problem: "That's empty, or too long for a cloud job." }, 400);
      const name = (typeof title === "string" && title.trim()) || task.trim().split("\n")[0]!;
      const made = await stub.start(name.length > 60 ? `${name.slice(0, 57).trimEnd()}…` : name, task.trim());
      return say(made, "problem" in made ? 429 : 201);
    }
  } else if (request.method === "DELETE" && /^[0-9a-f-]{36}$/.test(path[0])) {
    await stub.forget(path[0]);
    return say({ ok: true });
  }
  return say({ problem: "Not found" }, 404);
}

async function body(request: Request): Promise<object> {
  if (Number(request.headers.get("Content-Length") ?? 0) > 64_000) return {};
  const given: unknown = await request.json().catch(() => null);
  return given && typeof given === "object" ? given : {};
}
