import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { KEY, MAC, start } from "./here.mjs";

const PHONE = "00112233445566aa", PASS = "ab".repeat(32), SEALED = "A".repeat(80);
let port, stop;

before(async () => ({ port, stop } = await start()));
after(() => stop?.());

const ask = (method, path = "", { key = MAC, phone, body, headers = {} } = {}) => fetch(`http://127.0.0.1:${port}/keys${path}`, {
  method, headers: { Authorization: `Bearer ${key}`, ...(phone ? { "X-Eevee-Phone": phone } : {}), ...headers }, ...(body ? { body: JSON.stringify(body) } : {}),
});

test("only the Mac puts keys here, and only in turn", async () => {
  assert.equal((await ask("GET", "/ai")).status, 404);
  assert.equal((await ask("PUT", "/ai", { key: "no".repeat(20), body: { sealed: SEALED, was: 0 } })).status, 401);
  assert.equal((await ask("PUT", "/ai", { headers: { Origin: "https://evil.example" }, body: { sealed: SEALED, was: 0 } })).status, 401);
  assert.deepEqual(await (await ask("PUT", "/ai", { body: { sealed: SEALED, was: 0 } })).json(), { turn: 1 });
  assert.equal((await ask("PUT", "/ai", { body: { sealed: "B".repeat(80), was: 0 } })).status, 409, "an old copy never writes over a newer one");
  assert.deepEqual(await (await ask("GET", "/ai")).json(), { sealed: SEALED, turn: 1 });
  for (const body of [{ sealed: "short", was: 1 }, { sealed: `${SEALED} {}`, was: 1 }, { sealed: SEALED }, { was: 1 }]) assert.equal((await ask("PUT", "/ai", { body })).status, 400);
  for (const path of ["/other", "/ai/x", "/__proto__"]) assert.equal((await ask("PUT", path, { body: { sealed: SEALED, was: 0 } })).status, 404);
  assert.equal((await ask("GET", "/ai")).headers.get("cache-control"), "no-store");
});

test("an iPhone reads only the AI and voice keys, and only while it's allowed", async () => {
  await ask("PUT", "/mac", { body: { sealed: "C".repeat(80), was: 0 } });
  const mine = { key: KEY, phone: `${PHONE}.${PASS}` };
  assert.equal((await ask("GET", "/ai", mine)).status, 403);
  assert.equal((await ask("PUT", "/phones", { body: { phones: [{ id: "../x", pass: PASS }] } })).status, 400);
  assert.equal((await ask("PUT", "/phones", { body: { phones: [{ id: PHONE, pass: PASS }] } })).status, 200);
  assert.equal((await (await ask("GET", "/ai", mine)).json()).sealed, SEALED);
  assert.equal((await ask("GET", "/mac", mine)).status, 403, "never the Mac's own box");
  assert.equal((await ask("GET", "/ai", { key: KEY })).status, 403);
  assert.equal((await ask("GET", "/ai", { key: KEY, phone: `${PHONE}.${"cd".repeat(32)}` })).status, 403);
  for (const [method, path, body] of [["PUT", "/ai", { sealed: SEALED, was: 1 }], ["DELETE", "", undefined], ["PUT", "/phones", { phones: [] }]]) assert.equal((await ask(method, path, { ...mine, body })).status, 403);
  await ask("PUT", "/phones", { body: { phones: [] } });
  assert.equal((await ask("GET", "/ai", mine)).status, 403, "taken away at once");
});

test("everything can be deleted", async () => {
  assert.equal((await ask("DELETE", "/")).status, 200);
  for (const box of ["/ai", "/mac"]) assert.equal((await ask("GET", box)).status, 404);
});
