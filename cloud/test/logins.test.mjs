import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { KEY, MAC, start } from "./here.mjs";

const PHONE = "00112233445566aa", PASS = "ab".repeat(32), SEALED = "A".repeat(80), OTHER = "B".repeat(80), LOCK = "ab".repeat(16), NEW = "cd".repeat(16);
const mine = { key: KEY, phone: `${PHONE}.${PASS}` };
let port, stop;

before(async () => {
  ({ port, stop } = await start());
  assert.equal((await ask("GET")).status, 423, "not before the Mac said which lock it is");
  assert.equal((await ask("PUT", "/phones", { body: { phones: [] } })).status, 200);
});
after(() => stop?.());

const ask = (method, path = "", { key = MAC, phone, body, lock = LOCK, headers = {} } = {}) => fetch(`http://127.0.0.1:${port}/logins${path}`, {
  method, headers: { Authorization: `Bearer ${key}`, "X-Eevee-Lock": lock, ...(phone ? { "X-Eevee-Phone": phone } : {}), ...headers }, ...(body ? { body: JSON.stringify(body) } : {}),
});
const put = (name, was, more = {}, sealed = SEALED) => ask("PUT", `/${name}`, { ...more, body: { sealed, was } });

test("one account changes in turn, whoever changes it", async () => {
  assert.equal((await ask("GET", "", mine)).status, 403, "not before the Mac allowed it");
  assert.equal((await ask("PUT", "/phones", { body: { phones: [{ id: PHONE, pass: PASS }] } })).status, 200);
  const { turn } = await (await put("spotify", 0)).json();
  assert.equal((await put("spotify", 0)).status, 409);
  const next = await (await put("spotify", turn, mine, OTHER)).json();
  assert.ok(next.turn > turn, "an iPhone may renew a sign-in");
  assert.equal((await put("spotify", turn)).status, 409, "and the Mac finds out before it uses the old one");
  assert.deepEqual(await (await ask("GET", "/spotify")).json(), { name: "spotify", sealed: OTHER, turn: next.turn });
  assert.deepEqual((await (await ask("GET", "", mine)).json()).items.map((i) => i.name), ["spotify"]);
});

test("only the Mac adds and takes away accounts", async () => {
  assert.equal((await put("plug-a", 0, mine)).status, 404);
  assert.equal((await ask("DELETE", "/spotify", mine)).status, 404);
  assert.equal((await ask("PUT", "/phones", { ...mine, body: { phones: [] } })).status, 404);
  const { turn } = await (await ask("GET", "/spotify")).json();
  assert.equal((await ask("DELETE", `/spotify?was=${turn - 1}`)).status, 409, "not over a sign-in the Mac hasn't read");
  assert.equal((await ask("DELETE", "/spotify?was=x")).status, 400);
  assert.equal((await ask("DELETE", `/spotify?was=${turn}`)).status, 200);
  assert.equal((await put("spotify", turn, mine)).status, 404, "an account that was taken away isn't brought back by an iPhone");
  const again = await (await put("spotify", 0)).json();
  assert.ok(again.turn > turn, "an old turn never fits a new sign-in");
  for (const path of ["/UPPER", "/a/b", "/..", "/a%20b"]) assert.equal((await ask("PUT", path, { body: { sealed: SEALED, was: 0 } })).status, 404, path);
  for (const bad of [{ sealed: "short", was: 0 }, { sealed: SEALED }, { sealed: SEALED, was: 1.5 }]) assert.equal((await ask("PUT", "/x", { body: bad })).status, 400);
});

test("a new lock empties it, and the old one opens nothing", async () => {
  const { turn } = await (await ask("GET")).json();
  await put("late", 0);
  assert.equal((await ask("PUT", "/phones", { lock: NEW, body: { phones: [], was: turn } })).status, 409, "not over something the Mac hasn't read");
  assert.equal((await ask("GET")).status, 200);
  assert.equal((await ask("PUT", "/phones", { lock: NEW, body: { phones: [], was: "x" } })).status, 400);
  assert.equal((await ask("PUT", "/phones", { lock: NEW, body: { phones: [], was: turn + 1 } })).status, 200);
  assert.equal((await ask("GET")).status, 423);
  assert.equal((await put("spotify", 0)).status, 423);
  assert.deepEqual((await (await ask("GET", "", { lock: NEW })).json()).items, []);
  assert.equal((await ask("GET", "", { ...mine, lock: NEW })).status, 403);
  assert.equal((await ask("GET", "", { lock: "" })).status, 400);
  assert.equal((await ask("GET", "", { lock: NEW, headers: { Origin: "https://evil.example" } })).status, 401);
});

test("the keys' own boxes know nothing of it", async () => {
  const there = (path, method = "GET") => fetch(`http://127.0.0.1:${port}/keys${path}`, { method, headers: { Authorization: `Bearer ${MAC}` } });
  await put("notion", 0, { lock: NEW });
  assert.equal((await there("/notion")).status, 404);
  assert.equal((await there("", "DELETE")).status, 200);
  assert.equal((await (await ask("GET", "", { lock: NEW })).json()).items.length, 1, "keys moving back to the Mac leaves the accounts");
});
