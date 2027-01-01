import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import WebSocket from "ws";
import { KEY, MAC, start } from "./here.mjs";

let port, stop;

before(async () => ({ port, stop } = await start()));
after(() => stop());

class End {
  static async join(role, headers = { Authorization: `Bearer ${role === "mac" ? MAC : KEY}` }) {
    const end = new End();
    end.got = [];
    end.waiting = [];
    end.socket = new WebSocket(`ws://127.0.0.1:${port}/link?role=${role}`, { headers });
    end.socket.on("message", (data, binary) => {
      const it = binary ? [...data] : data.toString() === "pong" ? "pong" : JSON.parse(data);
      const next = end.waiting.shift();
      next ? next(it) : end.got.push(it);
    });
    end.closed = new Promise((r) => end.socket.on("close", (code) => r(code)));
    end.status = await new Promise((r) => {
      end.socket.on("open", () => r(101));
      end.socket.on("unexpected-response", (_q, s) => r(s.statusCode));
      end.socket.on("error", () => {});
    });
    return end;
  }
  next() { return this.got.length ? Promise.resolve(this.got.shift()) : new Promise((r) => this.waiting.push(r)); }
  send(...bytes) { this.socket.send(Buffer.from(bytes)); }
  async leave() { this.socket.close(); await this.closed; }
}

test("only someone with the key gets in", async () => {
  for (const headers of [{}, { Authorization: "Bearer wrong" }, { Authorization: KEY }, { Authorization: `Bearer ${KEY}`, Origin: "https://example.com" }])
    assert.equal((await End.join("phone", headers)).status, 401);
  assert.equal((await End.join("other")).status, 400);
  assert.equal((await End.join("mac", { Authorization: `Bearer ${KEY}` })).status, 401);
  assert.equal((await fetch(`http://127.0.0.1:${port}/anything`)).status, 404);
});

test("each phone reaches the Mac, and the Mac reaches the one it means", async () => {
  const early = await End.join("phone");
  assert.deepEqual(await early.next(), { mac: false });
  const mac = await End.join("mac");
  assert.deepEqual(await mac.next(), { phones: [0] });
  assert.deepEqual(await early.next(), { mac: true });
  const second = await End.join("phone");
  assert.deepEqual(await second.next(), { mac: true });
  assert.deepEqual(await mac.next(), { phone: 1, on: true });
  early.send(7, 8);
  assert.deepEqual(await mac.next(), [0, 7, 8]);
  second.send(9);
  assert.deepEqual(await mac.next(), [1, 9]);
  mac.send(1, 5, 6);
  assert.deepEqual(await second.next(), [5, 6]);
  mac.send(3, 1);
  mac.send(0, 3);
  assert.deepEqual(await early.next(), [3]);
  early.socket.send("ping");
  assert.equal(await early.next(), "pong");
  await second.leave();
  assert.deepEqual(await mac.next(), { phone: 1, on: false });
  const again = await End.join("phone");
  assert.deepEqual(await mac.next(), { phone: 1, on: true });
  await mac.leave();
  assert.deepEqual(await early.next(), { mac: false });
  await Promise.all([early.leave(), again.leave()]);
});

test("a phone the Mac never answered makes room, and one it did stays", async () => {
  const mac = await End.join("mac");
  await mac.next();
  const known = await End.join("phone");
  assert.deepEqual(await mac.next(), { phone: 0, on: true });
  mac.socket.send(Buffer.from([0, 7]));
  await known.next(), await known.next();
  const strangers = [];
  for (let i = 0; i < 3; i++) strangers.push(await End.join("phone"));
  assert.equal((await End.join("phone")).status, 503);
  await new Promise((done) => setTimeout(done, 10_200));
  const paired = await End.join("phone");
  assert.notEqual(paired.status, 503);
  assert.equal(await strangers[0].closed, 4002);
  assert.equal(known.socket.readyState, 1);
  await Promise.all([known, paired, ...strangers.slice(1), mac].map((p) => p.leave()));
});

test("a phone the Mac says it doesn't know is let go at once", async () => {
  const mac = await End.join("mac");
  await mac.next();
  const removed = [];
  for (let i = 0; i < 4; i++) removed.push(await End.join("phone"));
  for (let i = 0; i < 4; i++) await mac.next();
  assert.equal((await End.join("phone")).status, 503);
  removed[2].send(1, 2);
  assert.deepEqual(await mac.next(), [2, 1, 2]);
  mac.send(2, 4);
  await removed[2].next();
  assert.deepEqual(await removed[2].next(), [4]);
  assert.equal(await removed[2].closed, 4002);
  assert.deepEqual(await mac.next(), { phone: 2, on: false });
  const paired = await End.join("phone");
  assert.equal(paired.status, 101);
  assert.deepEqual(await mac.next(), { phone: 2, on: true });
  await Promise.all([paired, removed[0], removed[1], removed[3], mac].map((p) => p.leave()));
});

test("a Mac that connects again takes over, and there's room for four phones", async () => {
  const old = await End.join("mac");
  await old.next();
  const mac = await End.join("mac");
  assert.equal(await old.closed, 4001);
  await mac.next();
  const phones = [];
  for (let i = 0; i < 4; i++) phones.push(await End.join("phone"));
  for (let i = 0; i < 4; i++) assert.deepEqual(await mac.next(), { phone: i, on: true });
  assert.equal((await End.join("phone")).status, 503);
  assert.deepEqual(await phones[0].next(), { mac: true });
  phones[0].socket.send(Buffer.alloc(1024 * 1024 + 1));
  assert.equal(await phones[0].closed, 1009);
  assert.deepEqual(await mac.next(), { phone: 0, on: false });
  await Promise.all([...phones.slice(1), mac].map((p) => p.leave()));
});
