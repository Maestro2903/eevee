import Anthropic from "@anthropic-ai/sdk";
import { DurableObject } from "cloudflare:workers";
import { type Answer, type Block, type Left, type Mind, type MindEnv, type Said, type Spent, LAST, LOOKS, Refused, Translator, chosen, pages, tooSmall } from "./minds";
import { DELEGATE, HELPER, LEAD } from "./prompts";

const AT_ONCE = 2;
const WAITING = 6;
const A_DAY = 20;
const STEPS = 14;
const MORE_STEPS = 24;
const CALLS_AT_ONCE = 6;
const HELPER_CALLS = 3;
const REQUESTS = 44;
const HELPERS_AT_ONCE = 4;
const HELPERS_IN_A_JOB = 6;
const HELPER_STEPS = 6;
const LONGEST_WAIT = 300_000;
const TRIES = 5;
const KEPT = 7 * 86_400_000;
const LONGEST = 8000;

type Content = Anthropic.Beta.BetaContentBlockParam[];
type Turn = Anthropic.Beta.BetaMessageParam;
type Helper = { name: string; state: "working" | "done" | "failed"; report?: string; why?: string; sources?: string[] };
type Used = Record<string, { new: number; kept: number; again: number; written: number; searches: number; mind?: string; cost?: number }>;
type Job = {
  id: string; title: string; task: string; status: "working" | "done" | "failed"; step: string; summary: string; body: string;
  made: number; steps: number; tries: number; container: string | null; helpers: string; used: string; next: number; mind: string; pages: string;
};

const web = (searches: number, pages: number, most: number, reads = true): Anthropic.Beta.BetaToolUnion[] => [
  { type: "web_search_20260318", name: "web_search", max_uses: searches },
  ...(reads ? [{ type: "web_fetch_20260318" as const, name: "web_fetch" as const, max_uses: pages, max_content_tokens: most }] : []),
];

export class Jobs extends DurableObject<MindEnv> {
  private readonly sql: SqlStorage;
  private readonly going = new Map<string, AbortController>();

  constructor(ctx: DurableObjectState, env: MindEnv) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS job(id TEXT PRIMARY KEY, title TEXT, task TEXT, status TEXT, step TEXT, summary TEXT DEFAULT '', body TEXT DEFAULT '',
        made INTEGER, steps INTEGER DEFAULT 0, tries INTEGER DEFAULT 0, container TEXT, helpers TEXT DEFAULT '{}', used TEXT DEFAULT '{}');
      CREATE TABLE IF NOT EXISTS turn(job TEXT, n INTEGER, role TEXT, content TEXT, PRIMARY KEY(job, n));
      CREATE TABLE IF NOT EXISTS aid(job TEXT, key TEXT, turns TEXT, asks INTEGER DEFAULT 0, tries INTEGER DEFAULT 0, PRIMARY KEY(job, key));
      CREATE TABLE IF NOT EXISTS begun(at INTEGER);
      CREATE TABLE IF NOT EXISTS phone(id TEXT PRIMARY KEY, pass TEXT);`);
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('job') WHERE name='next'").toArray().length) this.sql.exec("ALTER TABLE job ADD COLUMN next INTEGER NOT NULL DEFAULT 0");
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('job') WHERE name='mind'").toArray().length) this.sql.exec("ALTER TABLE job ADD COLUMN mind TEXT NOT NULL DEFAULT ''");
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('job') WHERE name='pages'").toArray().length) this.sql.exec("ALTER TABLE job ADD COLUMN pages TEXT NOT NULL DEFAULT '[]'");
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

  async start(title: string, task: string, given: string[] = []): Promise<{ id: string } | { problem: string }> {
    const now = Date.now();
    this.sql.exec("DELETE FROM begun WHERE at < ?", now - 86_400_000);
    if (this.one("SELECT count(*) n FROM job WHERE status='working'") >= WAITING) return { problem: `${WAITING} jobs are already waiting in the cloud. One has to finish first.` };
    if (this.one("SELECT count(*) n FROM begun") >= A_DAY) return { problem: `That's ${A_DAY} cloud jobs in a day, which is the limit. Try again tomorrow, or on your Mac.` };
    const id = crypto.randomUUID();
    const today = new Date(now).toLocaleDateString("en-GB", { weekday: "long", day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });
    this.ctx.storage.transactionSync(() => {
      this.sql.exec("INSERT INTO begun VALUES(?)", now);
      this.sql.exec("INSERT INTO job(id,title,task,status,step,made,pages) VALUES(?,?,?,'working','Getting started',?,?)", id, title, task, now, JSON.stringify(given));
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
      this.sql.exec("DELETE FROM aid WHERE job=?", id);
    });
  }

  override async alarm(): Promise<void> {
    for (const { id } of this.sql.exec<{ id: string }>("SELECT id FROM job WHERE status!='working' AND made < ?", Date.now() - KEPT).toArray()) this.forget(id);
    const first = this.sql.exec<Job>("SELECT * FROM job WHERE status='working' ORDER BY made LIMIT ?", AT_ONCE).toArray();
    const left = { n: REQUESTS };
    await Promise.all(first.filter((job) => job.next <= Date.now()).map((job) => this.advance(job, left)));
    const next = this.sql.exec<{ next: number }>("SELECT next FROM job WHERE status='working' ORDER BY made LIMIT ?", AT_ONCE).toArray().map((j) => j.next);
    if (next.length) await this.ctx.storage.setAlarm(Math.max(Date.now(), Math.min(...next)));
    else if (this.one("SELECT count(*) n FROM job")) await this.ctx.storage.setAlarm(Date.now() + 86_400_000);
  }

  private async advance(given: Job, left: Left): Promise<void> {
    const stop = new AbortController(), mind = chosen(this.env);
    this.going.set(given.id, stop);
    try {
      if (!mind) throw new Problem("Cloud agents were turned off before this was done.");
      const job = this.fits(given, mind);
      const wait = mind.id === "claude" ? await this.step(job, mind, stop.signal) : await this.stepOn(job, mind, stop.signal, left);
      this.set(job.id, { tries: 0, next: wait ? Date.now() + wait : 0 });
    } catch (e) {
      if (stop.signal.aborted) return;
      const again = e instanceof Refused ? e.passes : e instanceof Anthropic.APIConnectionError || (e instanceof Anthropic.APIError && (e.status === undefined || e.status === 429 || e.status >= 500));
      if (again && given.tries + 1 < TRIES) {
        const wait = e instanceof Refused ? Math.min(e.wait, LONGEST_WAIT) : 0;
        this.set(given.id, { tries: given.tries + 1, step: `${mind?.name} is busy. Trying again soon`, next: Date.now() + Math.max(wait, pause(given.tries)) });
        return;
      }
      this.end(given.id, "failed", why(e, mind?.name ?? "The AI"));
    } finally {
      this.going.delete(given.id);
    }
  }

  private fits(job: Job, mind: Mind): Job {
    const now = mind.id === "claude" ? "claude" : `${mind.id}::${mind.lead}`;
    if (job.mind === now || (!job.mind && now === "claude")) return job;
    if (job.mind || job.steps) this.ctx.storage.transactionSync(() => {
      this.sql.exec("DELETE FROM turn WHERE job=? AND n>1", job.id);
      this.sql.exec("DELETE FROM aid WHERE job=?", job.id);
      this.set(job.id, { steps: 0, container: null, helpers: "{}", step: "Getting started" });
    });
    this.set(job.id, { mind: now });
    return this.row(job.id) ?? job;
  }

  private turns<T>(id: string): T[] {
    return this.sql.exec<{ role: string; content: string }>("SELECT role, content FROM turn WHERE job=? ORDER BY n", id).toArray().map((t) => ({ role: t.role, content: JSON.parse(t.content) }) as T);
  }

  private async step(job: Job, mind: Mind, signal: AbortSignal): Promise<number> {
    const claude = new Anthropic({ apiKey: mind.key, baseURL: this.env.ANTHROPIC_URL || undefined, maxRetries: 1 });
    const turns = this.turns<Turn>(job.id), last = turns.at(-1)!;
    const calls = last.role === "assistant" ? (last.content as Content).filter((b) => b.type === "tool_use") : [];
    if (calls.length) {
      const answers: Block[] = [];
      for (const call of calls) answers.push(await this.send(job, call, (task) => this.help(claude, mind, job.id, task, signal, names(task, [...given(job), ...met(turns)]))));
      this.say(job.id, "user", answers);
      return 0;
    }
    const final = job.steps + 1 >= STEPS && last.role === "user";
    const reply = await claude.beta.messages
      .stream({
        model: mind.lead, max_tokens: 32_000, system: LEAD, messages: final ? [...turns.slice(0, -1), { ...last, content: [...(last.content as Content), { type: "text", text: LAST }] }] : turns,
        ...(final ? { tool_choice: { type: "none" as const } } : {}), tools: [...web(8, 6, 20_000), DELEGATE],
        output_config: { effort: "medium" }, cache_control: { type: "ephemeral" }, betas: ["server-side-fallback-2026-07-01"], fallbacks: "default",
        ...(job.container ? { container: job.container } : {}),
      }, { signal })
      .finalMessage();
    if (!this.alive(job.id)) return 0;
    this.count(job.id, reply.model, reply.usage);
    this.say(job.id, "assistant", reply.content as Content);
    this.set(job.id, { steps: job.steps + 1, container: reply.container?.id ?? job.container });
    if (reply.stop_reason === "refusal") throw new Problem("Claude declined this job.");
    if (reply.stop_reason === "tool_use" || reply.stop_reason === "pause_turn") {
      if (job.steps + 1 >= STEPS) throw new Problem(TOO_LONG);
      this.set(job.id, { step: reply.stop_reason === "tool_use" ? "Sending out helpers" : "Searching the web" });
      return 0;
    }
    this.finish(job.id, after(reply.content), reply.stop_reason === "end_turn");
    return 0;
  }

  private async stepOn(job: Job, mind: Mind, signal: AbortSignal, left: Left): Promise<number> {
    const ai = new Translator(mind, (model, used) => this.add(job.id, model, used, mind.id), signal, left, this.env.AGENT_URL);
    const turns = this.turns<Said>(job.id), last = turns.at(-1)!, calls = last.role === "assistant" ? uses(last) : [];
    const known = new Set([...given(job), ...sources(turns)]);
    if (calls.length) {
      const reports = new Map<string, Block>();
      let waiting = false, wait = 0;
      for (const call of calls) {
        if (call.name !== DELEGATE.name) continue;
        const back = await this.round(job, call, ai, mind, known, signal);
        if (typeof back === "number") (waiting = true), (wait = Math.max(wait, back));
        else reports.set(call.id, back);
      }
      if (!waiting) this.say(job.id, "user", await this.carry(calls, ai, known, CALLS_AT_ONCE, reports));
      return wait;
    }
    const reply = await ai.ask(mind.lead, LEAD, turns, [...ai.looks(known), DELEGATE], "medium", 16_000, job.steps + 1 >= MORE_STEPS);
    if (!this.alive(job.id)) return 0;
    this.say(job.id, "assistant", reply.content);
    this.set(job.id, { steps: job.steps + 1 });
    if (reply.stop === "refused") throw new Problem(`${mind.name} declined this job.`);
    if (reply.stop === "calls") {
      if (reply.final) throw new Problem(TOO_LONG);
      this.set(job.id, { step: reply.content.some((b) => b.type === "tool_use" && b.name === DELEGATE.name) ? "Sending out helpers" : "Searching the web" });
      return 0;
    }
    this.finish(job.id, said(reply), reply.stop === "end");
    return 0;
  }

  private async carry(calls: Use[], ai: Translator, known: Set<string>, most: number, done: Map<string, Block> = new Map()): Promise<Block[]> {
    const looks = calls.filter((c) => LOOKS.some((t) => t.name === c.name));
    const found = new Map(await Promise.all(looks.slice(0, most).map(async (c) => [c.id, await ai.look(c, known)] as const)));
    return calls.map((c) => done.get(c.id) ?? found.get(c.id)
      ?? { type: "tool_result", tool_use_id: c.id, is_error: true, content: looks.includes(c) ? `Only ${most} at once. Ask for this again if you still need it.` : "There's no such tool." });
  }

  private async round(job: Job, call: Use, ai: Translator, mind: Mind, known: Set<string>, signal: AbortSignal): Promise<Block | number> {
    if (signal.aborted || !this.alive(job.id)) throw new Problem("It was stopped.");
    const team = this.team(job, call);
    if (!Array.isArray(team)) return team;
    const before = this.helpers(job.id);
    team.forEach((h, i) => {
      if (before[`${call.id}-${i}`]) return;
      this.sql.exec("INSERT OR REPLACE INTO aid(job,key,turns) VALUES(?,?,?)", job.id, `${call.id}-${i}`, JSON.stringify([{ role: "user", content: [{ type: "text", text: part(h.task) }] }]));
      this.show(job.id, `${call.id}-${i}`, { name: h.name, state: "working" });
    });
    const waits = await Promise.all(team.map(async (h, i) => {
      const key = `${call.id}-${i}`;
      if (this.helpers(job.id)[key]?.state !== "working") return 0;
      try {
        const report = await this.helpOn(ai, mind, job.id, key, known);
        if (report) this.show(job.id, key, { name: h.name, state: "done", ...report });
        return 0;
      } catch (e) {
        if (signal.aborted) return 0;
        const tries = this.sql.exec<{ tries: number }>("SELECT tries FROM aid WHERE job=? AND key=?", job.id, key).toArray()[0]?.tries ?? 0;
        if (e instanceof Refused && e.passes && tries + 1 < TRIES) {
          this.sql.exec("UPDATE aid SET tries=? WHERE job=? AND key=?", tries + 1, job.id, key);
          return Math.max(Math.min(e.wait, LONGEST_WAIT), pause(tries));
        }
        this.show(job.id, key, { name: h.name, state: "failed", why: why(e, mind.name) });
        return 0;
      }
    }));
    const now = team.map((_, i) => this.helpers(job.id)[`${call.id}-${i}`]);
    if (now.some((h) => h?.state === "working")) return Math.max(...waits);
    return { type: "tool_result", tool_use_id: call.id, content: JSON.stringify(now.map((h) => (h?.report ? { helper: h.name, report: h.report } : { helper: h?.name, failed: h?.why }))), is_error: now.every((h) => !h?.report), sources: [...new Set(now.flatMap((h) => h?.sources ?? []))] };
  }

  private finish(id: string, text: string, whole: boolean): void {
    if (!text) throw new Problem(TOO_LONG);
    const [first = "", ...rest] = text.split("\n");
    this.end(id, "done", first.replace(/^[ #*]+|[ #*]+$/g, ""), `${rest.join("\n").trim()}${whole ? "" : "\n\n*It was cut short here.*"}`);
  }

  private helpers(id: string): Record<string, Helper> {
    return JSON.parse(this.row(id)?.helpers ?? "{}") as Record<string, Helper>;
  }

  private show(id: string, key: string, helper: Helper): void {
    const now = { ...this.helpers(id), [key]: helper }, busy = Object.values(now).filter((h) => h.state === "working").length;
    this.set(id, { helpers: JSON.stringify(now), step: busy ? `${busy} of ${Object.keys(now).length} helpers at work` : "Putting it together" });
  }

  private team(job: Job, call: { id: string; name: string; input: unknown }): { name: string; task: string }[] | Block {
    const given = (call.input as { helpers?: unknown }).helpers;
    const team = Array.isArray(given) ? (given.filter((h) => typeof h?.name === "string" && typeof h?.task === "string") as { name: string; task: string }[]) : [];
    const sent = Object.keys(this.helpers(job.id)).filter((k) => !k.startsWith(call.id)).length, most = Math.min(HELPERS_AT_ONCE, HELPERS_IN_A_JOB - sent);
    if (call.name === DELEGATE.name && team.length && team.length <= most) return team.map((h) => ({ name: h.name.trim().slice(0, 40), task: h.task }));
    const text = most <= 0 ? "This job has used all its helpers. Finish it with what you have." : team.length ? `That's too many. You can send ${most} now.` : "That call wasn't complete. Try it again.";
    return { type: "tool_result", tool_use_id: call.id, content: text, is_error: true };
  }

  private async send(job: Job, call: { id: string; name: string; input: unknown }, help: (task: string) => Promise<string>): Promise<Block> {
    const team = this.team(job, call);
    if (!Array.isArray(team)) return team;
    const state = this.helpers(job.id);
    const found = await Promise.all(team.map(async ({ name, task }, i) => {
      const key = `${call.id}-${i}`, before = state[key];
      if (before?.report) return { helper: name, report: before.report };
      this.show(job.id, key, { name, state: "working" });
      try {
        const report = await help(task);
        this.show(job.id, key, { name, state: "done", report });
        return { helper: name, report };
      } catch (e) {
        this.show(job.id, key, { name, state: "failed" });
        return { helper: name, failed: why(e, "Claude") };
      }
    }));
    return { type: "tool_result", tool_use_id: call.id, content: JSON.stringify(found), is_error: found.every((f) => "failed" in f) };
  }

  private async help(claude: Anthropic, mind: Mind, job: string, task: string, signal: AbortSignal, reads: boolean): Promise<string> {
    const messages: Turn[] = [{ role: "user", content: part(task) }];
    let container: string | undefined;
    for (let step = 0; step < HELPER_STEPS && this.alive(job); step++) {
      const reply = await claude.beta.messages.create({
        model: mind.help, max_tokens: 8000, system: HELPER, messages, tools: web(3, 3, 12_000, reads), output_config: { effort: "low" }, cache_control: { type: "ephemeral" },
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

  private async helpOn(ai: Translator, mind: Mind, job: string, key: string, allowed: Set<string>): Promise<{ report: string; sources: string[] } | null> {
    const row = this.sql.exec<{ turns: string; asks: number }>("SELECT turns, asks FROM aid WHERE job=? AND key=?", job, key).toArray()[0];
    if (!row) throw new Problem("It was stopped.");
    const turns = JSON.parse(row.turns) as Said[], last = turns.at(-1)!, calls = last.role === "assistant" ? uses(last) : [];
    const known = new Set([...allowed, ...sources(turns)]);
    const keep = (asks: number) => { this.sql.exec("UPDATE aid SET turns=?, asks=?, tries=0 WHERE job=? AND key=?", JSON.stringify(turns), asks, job, key); return null; };
    if (calls.length) {
      turns.push({ role: "user", content: await this.carry(calls, ai, known, HELPER_CALLS) });
      return keep(row.asks);
    }
    const reply = await ai.ask(mind.help, HELPER, turns, ai.looks(known), "low", 8000, row.asks + 1 >= HELPER_STEPS);
    if (reply.stop === "refused") throw new Problem(`${mind.name} declined this part.`);
    if (reply.stop === "calls") {
      if (reply.final) throw new Problem("It ran out of steps.");
      turns.push({ role: "assistant", content: reply.content });
      return keep(row.asks + 1);
    }
    const report = said(reply);
    if (!report) throw new Problem("It came back with nothing.");
    return { report, sources: sources(turns) };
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

  private say(job: string, role: string, content: Content | Block[]): void {
    if (this.row(job)) this.sql.exec("INSERT INTO turn SELECT ?1, coalesce(max(n),0)+1, ?2, ?3 FROM turn WHERE job=?1", job, role, JSON.stringify(content));
  }

  private set(id: string, values: Partial<Job>): void {
    const names = Object.keys(values) as (keyof Job)[];
    this.sql.exec(`UPDATE job SET ${names.map((n) => `${n}=?`).join(",")} WHERE id=?`, ...names.map((n) => values[n] ?? null), id);
  }

  private end(id: string, status: Job["status"], summary: string, body = ""): void {
    this.set(id, { status, summary, body, step: "" });
    this.sql.exec("DELETE FROM turn WHERE job=?", id);
    this.sql.exec("DELETE FROM aid WHERE job=?", id);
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

  private add(id: string, model: string, u: Spent, mind: string): void {
    const used = JSON.parse(this.row(id)?.used ?? "{}") as Used, m = (used[model] ??= { new: 0, kept: 0, again: 0, written: 0, searches: 0, mind });
    m.new += u.new;
    m.again += u.again;
    m.written += u.written;
    if (u.cost !== undefined) m.cost = (m.cost ?? 0) + u.cost;
    this.set(id, { used: JSON.stringify(used) });
  }
}

type Use = Extract<Block, { type: "tool_use" }>;
const TOO_LONG = "The job grew too long to finish. Try asking for a smaller piece.";

class Problem extends Error {}

const pause = (tries: number): number => 5000 * 2 ** tries;
const uses = (turn: Said): Use[] => turn.content.filter((b): b is Use => b.type === "tool_use");
const said = (reply: Answer): string => reply.content.map((b) => (b.type === "text" ? b.text : "")).join("").trim();
const part = (task: string): string => `Today is ${new Date().toDateString()}.\n\nYour part:\n${task}`;

const given = (job: Job): string[] => JSON.parse(job.pages || "[]") as string[];

function met(turns: Turn[]): string[] {
  return turns.flatMap((t) => (Array.isArray(t.content) ? t.content : [])).flatMap((b) => (b.type === "web_search_tool_result" && Array.isArray(b.content) ? b.content.map((r) => r.url) : []));
}

export function names(task: string, known: string[]): boolean {
  const plain = (url: string) => url.replace(/^https?:\/\/(www\.)?|^www\./i, "").replace(/\/$/, ""), all = new Set(known.map(plain));
  return task.split(/\s+/).every((word) => {
    if (!/:\/|www\.|[\p{L}\p{N}-]\.\p{L}{2,}[/?#:]/iu.test(word)) return true;
    for (let bare = word.replace(/^[("'“‘<[*]+/, ""); bare; bare = bare.slice(0, -1)) {
      if (all.has(plain(bare))) return true;
      if (!/[)\].,;:!?"'”’>*]$/.test(bare)) return false;
    }
    return false;
  });
}

function sources(turns: Said[]): string[] {
  return turns.flatMap((t) => t.content).flatMap((b) => (b.type === "tool_result" ? b.sources ?? [] : []));
}

function why(e: unknown, name: string): string {
  if (e instanceof Problem) return e.message;
  const refused = `${name} refused the key. Turn cloud agents off and on again in Eevee's Settings on your Mac, under iPhone.`;
  if (e instanceof Refused) {
    const limit = tooSmall(e.message);
    if (limit) return `Your ${name} plan allows ${limit} tokens a minute, and a job needs more than that. Choose a bigger plan at ${name}, or another AI for cloud agents.`;
    if (e.ended || e.status === 402) return `Your ${name} account is out of credit.`;
    if (e.status === 401 || e.status === 403) return refused;
    if (e.status === 404) return `${name} doesn't have the model that was chosen. Choose another one on your Mac, then turn cloud agents off and on again.`;
    return e.status === 429 ? `${name} says you've reached its limit for now. Try again later.` : e.passes ? `${name} couldn't be reached.` : `${name} didn't take this job.`;
  }
  if (e instanceof Anthropic.AuthenticationError || e instanceof Anthropic.PermissionDeniedError) return refused;
  if (e instanceof Anthropic.APIError && /credit|billing/i.test(e.message)) return "Your Claude account is out of credit.";
  if (e instanceof Anthropic.APIError) return "Claude couldn't be reached.";
  console.error("job failed", e instanceof Error ? e.name : "unknown");
  return "Something went wrong with this job.";
}

function after(content: Anthropic.Beta.BetaContentBlock[]): string {
  const last = content.findLastIndex((b) => b.type.endsWith("tool_result"));
  return content.slice(last + 1).map((b) => (b.type === "text" ? b.text : "")).join("").trim();
}

export async function jobs(request: Request, stub: DurableObjectStub<Jobs>, on: boolean, mac: boolean, same: (a: string, b: string) => Promise<boolean>, test = ""): Promise<Response> {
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
      const { title, task, pages: named } = (await body(request)) as { title?: unknown; task?: unknown; pages?: unknown };
      if (typeof task !== "string" || !task.trim() || task.length > LONGEST) return say({ problem: "That's empty, or too long for a cloud job." }, 400);
      const name = (typeof title === "string" && title.trim()) || task.trim().split("\n")[0]!;
      const made = await stub.start(name.length > 60 ? `${name.slice(0, 57).trimEnd()}…` : name, task.trim(), pages(named, test));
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
