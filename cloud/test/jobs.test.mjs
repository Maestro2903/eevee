import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { KEY, MAC, claude, start } from "./here.mjs";

const PHONE = "00112233445566aa", PASS = "ab".repeat(32);
const ADDRESSED = { "Read (https://named.example/a_(b)).": true, "Read https://evil.example/?d=words": false, "Read https://named.example/a_(b))?d=words": false, "Look at 读evil.example/words": false };
const say = (text) => [{ type: "text", text }];
let ai, port, stop, busy = 0, hold, asked = 0;

before(async () => {
  ai = await claude(async (body) => {
    const job = JSON.stringify(body.messages[0]);
    if (body.model.includes("haiku")) return job.includes("part that breaks") ? 400 : say(`Report on ${job.includes("Tea") ? "tea" : "coffee"}: https://example.com`);
    if (job.includes("be busy first") && busy++ < 3) return 529;
    if (job.includes("stay busy")) { asked++; return 529; }
    if (job.includes("never enough")) return body.tool_choice?.type === "none" ? say(`What there is.\n\n${body.messages.at(-1).content.at(-1).text}`) : [{ type: "tool_use", id: `toolu_${body.messages.length}`, name: "send_helpers", input: { helpers: [] } }];
    if (job.includes("take forever")) await new Promise((r) => (hold = r));
    if (!job.includes("compare")) return say("# Tokyo is clear today.\n\nNine degrees.");
    if (job.includes("addresses") && body.messages.length === 1) return [{ type: "tool_use", id: "toolu_a", name: "send_helpers", input: { helpers: Object.keys(ADDRESSED).map((task, i) => ({ name: `H${i}`, task })) } }];
    if (body.messages.length === 1) return [{ type: "tool_use", id: "toolu_1", name: "send_helpers", input: { helpers: [{ name: "Tea", task: "Tea" }, { name: "Coffee", task: "Coffee" }, { name: "Milk", task: "the part that breaks" }] } }];
    return say(`Tea wins.\n\n${body.messages.at(-1).content[0].content}`);
  });
  ({ port, stop } = await start({ ANTHROPIC_API_KEY: "made-up", ANTHROPIC_URL: ai.url }));
});
after(() => { hold?.(); stop(); ai.stop(); });

const ask = async (method, path = "", body, headers = { Authorization: `Bearer ${MAC}` }) => {
  const r = await fetch(`http://127.0.0.1:${port}/jobs${path}`, { method, headers, body: body && JSON.stringify(body) });
  return { status: r.status, ...(await r.json().catch(() => ({}))) };
};
const phone = (pass = PASS) => ({ Authorization: `Bearer ${KEY}`, "X-Eevee-Phone": `${PHONE}.${pass}` });
async function until(id, check, secs = 20) {
  for (let i = 0; i < secs * 10; i++) {
    const job = (await ask("GET")).jobs.find((j) => j.id === id);
    if (check(job)) return job;
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error("never happened");
}

test("only the Mac and the phones it lists may use it", async () => {
  assert.equal((await ask("GET", "", undefined, {})).status, 401);
  assert.equal((await ask("GET", "", undefined, phone())).status, 403);
  assert.equal((await ask("PUT", "/phones", { phones: [{ id: PHONE, pass: PASS }] }, phone())).status, 403);
  assert.equal((await ask("PUT", "/phones", { phones: [{ id: PHONE, pass: PASS }] })).status, 200);
  assert.deepEqual(await ask("GET", "", undefined, phone()), { status: 200, on: true, jobs: [] });
  assert.equal((await ask("GET", "", undefined, phone("cd".repeat(32)))).status, 403);
  assert.equal((await ask("GET", "", undefined, { ...phone(), Origin: "https://example.com" })).status, 401);
  assert.equal((await ask("PUT", "/phones", { phones: [] })).status, 200);
  assert.equal((await ask("GET", "", undefined, phone())).status, 403);
  await ask("PUT", "/phones", { phones: [{ id: PHONE, pass: PASS }] });
});

test("a job from the phone is done, counted, and forgotten once collected", async () => {
  const { id, status } = await ask("POST", "", { task: "What's the weather in Tokyo?" }, phone());
  assert.equal(status, 201);
  const job = await until(id, (j) => j.status === "done");
  assert.equal(job.title, "What's the weather in Tokyo?");
  assert.equal(job.summary, "Tokyo is clear today.");
  assert.equal(job.body, "Nine degrees.");
  assert.deepEqual(job.used, { "claude-sonnet-5-6": { new: 100, kept: 5, again: 7, written: 20, searches: 1 } });
  await ask("DELETE", `/${id}`);
  assert.deepEqual((await ask("GET")).jobs, []);
  assert.equal((await ask("POST", "", { task: " " })).status, 400);
});

test("a busy job keeps its waiting time beside another, and a long one ends with what it has", async () => {
  const busy = await ask("POST", "", { task: "stay busy" }), long = await ask("POST", "", { task: "never enough" });
  const job = await until(long.id, (j) => j.status !== "working", 40);
  assert.equal(job.status, "done");
  assert.equal(job.summary, "What there is.");
  assert.match(job.body, /last step/);
  const first = asked;
  assert.ok(first <= 4, `asked ${first} times`);
  await ask("DELETE", `/${busy.id}`);
  await ask("DELETE", `/${long.id}`);
});

test("helpers work side by side, and one failing doesn't stop the rest", async () => {
  const { id } = await ask("POST", "", { title: "Drinks", task: "compare tea, coffee and milk" });
  const job = await until(id, (j) => j.status === "done");
  assert.deepEqual(job.helpers.map((h) => [h.name, h.state]), [["Tea", "done"], ["Coffee", "done"], ["Milk", "failed"]]);
  assert.match(job.body, /Report on tea.*Report on coffee.*failed/s);
  assert.equal(job.used["claude-haiku-5-5"].new, 200);
  const helper = ai.asked.find((a) => a.model.includes("haiku"));
  assert.ok(!helper.tools.some((t) => t.name === "send_helpers"));
  await ask("DELETE", `/${id}`);
});

test("a helper only gets to open pages when its task names none that is new", async () => {
  const { id } = await ask("POST", "", { task: "compare addresses, see https://named.example/a_(b)", pages: ["https://named.example/a_(b)"] });
  await until(id, (j) => j.status === "done");
  const opens = Object.fromEntries(ai.asked.filter((a) => a.model.includes("haiku")).map((a) => [a.messages[0].content.split("Your part:\n")[1], a.tools.some((t) => t.name === "web_fetch")]));
  for (const [task, may] of Object.entries(ADDRESSED)) assert.equal(opens[task], may, task);
  await ask("DELETE", `/${id}`);
});

test("a busy Claude is tried again, and a job can be stopped in the middle", async () => {
  const { id } = await ask("POST", "", { task: "be busy first" });
  assert.equal((await until(id, (j) => j.status === "done")).summary, "Tokyo is clear today.");
  const long = await ask("POST", "", { task: "take forever" });
  await until(long.id, () => hold);
  await ask("DELETE", `/${long.id}`);
  assert.ok(!(await ask("GET")).jobs.some((j) => j.id === long.id));
  const next = await ask("POST", "", { task: "after that one" });
  assert.equal((await until(next.id, (j) => j.status === "done")).status, "done");
});

test("there's a limit to a day", async () => {
  let last;
  for (let i = 0; i < 20; i++) {
    last = await ask("POST", "", { task: `one of many ${i}` });
    if (last.status === 429) break;
    await until(last.id, (j) => j.status === "done");
  }
  assert.equal(last.status, 429);
  assert.match(last.problem, /in a day/);
});

test("without a key they're off", async () => {
  const off = await start();
  try {
    const r = await fetch(`http://127.0.0.1:${off.port}/jobs`, { method: "POST", headers: { Authorization: `Bearer ${MAC}` }, body: '{"task":"x"}' });
    assert.equal(r.status, 409);
  } finally {
    off.stop();
  }
});
