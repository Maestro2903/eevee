import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { KEY, MAC, start } from "./here.mjs";

const PHONE = "00112233445566aa", PASS = "ab".repeat(32), ONE = "1".repeat(32), TWO = "2".repeat(32), SEALED = "A".repeat(80), LOCK = "ab".repeat(16), NEW = "cd".repeat(16);
const mine = { key: KEY, phone: `${PHONE}.${PASS}` };
let port, stop;

before(async () => {
  ({ port, stop } = await start());
  assert.equal((await ask("GET")).status, 423, "not before the Mac said which lock it is");
  assert.equal((await ask("PUT", "/phones", { body: { phones: [] } })).status, 200);
});
after(() => stop?.());

const ask = (method, path = "", { key = MAC, phone, body, lock = LOCK, headers = {} } = {}) => fetch(`http://127.0.0.1:${port}/chats${path}`, {
  method, headers: { Authorization: `Bearer ${key}`, "X-Eevee-Lock": lock, ...(phone ? { "X-Eevee-Phone": phone } : {}), ...headers }, ...(body ? { body: JSON.stringify(body) } : {}),
});
const put = (id, was, more = {}, sealed = SEALED) => ask("PUT", `/${id}`, { ...more, body: { sealed, was } });

test("a chat is kept in turn, and each change is fetched once", async () => {
  assert.deepEqual(await (await put(ONE, 0)).json(), { seq: 1 });
  assert.equal((await put(ONE, 0)).status, 409, "an old copy never writes over a newer one");
  assert.deepEqual(await (await put(TWO, 0)).json(), { seq: 2 });
  assert.deepEqual(await (await put(ONE, 1, {}, "B".repeat(80))).json(), { seq: 3 });
  const { born, ...rest } = await (await ask("GET", "?after=0")).json();
  assert.match(born, /^[0-9a-f]{32}$/);
  assert.deepEqual(rest, { items: [{ id: TWO, seq: 2, sealed: SEALED }, { id: ONE, seq: 3, sealed: "B".repeat(80) }], more: false });
  assert.deepEqual((await (await ask("GET", "?after=2")).json()).items.map((i) => i.id), [ONE]);
  for (const bad of [{ sealed: "short", was: 0 }, { sealed: `${SEALED} {}`, was: 0 }, { sealed: SEALED }, { was: 0 }]) assert.equal((await ask("PUT", `/${ONE}`, { body: bad })).status, 400);
  for (const path of ["/xyz", `/${ONE}/x`, "/__proto__"]) assert.equal((await ask("PUT", path, { body: { sealed: SEALED, was: 0 } })).status, 404, path);
  for (const after of ["-1", "x", "1.5"]) assert.equal((await ask("GET", `?after=${after}`)).status, 400);
});

test("a deleted chat stays deleted", async () => {
  const end = "E".repeat(60);
  assert.equal((await ask("DELETE", `/${TWO}`)).status, 404, "only with something the other device can check");
  assert.deepEqual(await (await ask("PUT", `/${TWO}`, { body: { sealed: end, was: 0, gone: true } })).json(), { seq: 4 });
  assert.deepEqual(await (await ask("PUT", `/${TWO}`, { body: { sealed: SEALED, was: 4, gone: true } })).json(), { seq: 4 }, "once is enough");
  const no = await put(TWO, 2);
  assert.equal(no.status, 410);
  assert.equal((await no.json()).sealed, end);
  assert.equal((await put(TWO, 4)).status, 410, "not even by one who knows its turn");
  assert.deepEqual((await (await ask("GET", "?after=3")).json()).items, [{ id: TWO, seq: 4, sealed: end, gone: true }]);
});

test("an iPhone sees them only while it's allowed", async () => {
  assert.equal((await ask("GET", "", mine)).status, 403);
  assert.equal((await ask("PUT", "/phones", { body: { phones: [{ id: PHONE, pass: PASS }] } })).status, 200);
  assert.equal((await ask("GET", "", mine)).status, 200);
  assert.equal((await put("3".repeat(32), 0, mine)).status, 200);
  assert.equal((await ask("GET", "", { key: KEY })).status, 403);
  assert.equal((await ask("GET", "", { key: KEY, phone: `${PHONE}.${"cd".repeat(32)}` })).status, 403);
  assert.equal((await ask("PUT", "/phones", { ...mine, body: { phones: [{ id: PHONE, pass: PASS }] } })).status, 400);
  assert.equal((await ask("DELETE", "", mine)).status, 404, "a phone can't wipe all of them at once");
  assert.equal((await ask("GET", "", { headers: { Origin: "https://evil.example" } })).status, 401);
  await ask("PUT", "/phones", { body: { phones: [] } });
  assert.equal((await ask("GET", "", mine)).status, 403, "taken away at once");
});

test("many big chats come in parts", async () => {
  for (let i = 0; i < 4; i++) assert.equal((await put(`${i}`.repeat(31) + "f", 0, {}, "C".repeat(700_000))).status, 200);
  const got = [];
  for (let after = 0, more = true; more; ) {
    const part = await (await ask("GET", `?after=${after}`)).json();
    got.push(...part.items); ({ more } = part); after = part.items.at(-1).seq;
  }
  assert.equal(new Set(got.map((i) => i.id)).size, got.length);
  assert.equal(got.length, 7);
  assert.equal((await put("9".repeat(32), 0, {}, "C".repeat(1_000_100))).status, 400);
});

test("everything can be deleted, and a new lock shuts the old one out", async () => {
  await ask("PUT", "/phones", { body: { phones: [{ id: PHONE, pass: PASS }] } });
  const { born } = await (await ask("GET")).json();
  assert.equal((await ask("DELETE", "", { lock: "x" })).status, 400);
  const wiped = await (await ask("DELETE", "", { lock: NEW })).json();
  assert.equal((await ask("GET", "", mine)).status, 423);
  assert.equal((await put(ONE, 0, mine)).status, 423, "nothing under the old lock gets in");
  const now = await (await ask("GET", "", { ...mine, lock: NEW })).json();
  assert.deepEqual(now.items, []);
  assert.equal(now.born, wiped.born);
  assert.notEqual(now.born, born, "so every device knows to send its chats again");
});
