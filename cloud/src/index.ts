import { DurableObject } from "cloudflare:workers";
import { type Chats, chats } from "./chats";
import { type Google, type GoogleEnv, google } from "./google";
import { type Jobs, jobs } from "./jobs";
import { type Keys, keys, logins } from "./keys";
import { type MindEnv, chosen } from "./minds";

export { Chats } from "./chats";
export { Google } from "./google";
export { Jobs } from "./jobs";
export { Keys } from "./keys";

interface Env extends MindEnv, GoogleEnv {
  LINK: DurableObjectNamespace<Link>;
  JOBS: DurableObjectNamespace<Jobs>;
  GOOGLE: DurableObjectNamespace<Google>;
  KEYS: DurableObjectNamespace<Keys>;
  CHATS: DurableObjectNamespace<Chats>;
  LINK_KEY: string;
  MAC_KEY: string;
}

const PHONES = 4;
const MOST_BYTES = 1024 * 1024;
const TO_ANSWER = 10_000;
const UNKNOWN = 4;
const NOT_KNOWN = "The Mac doesn't know this phone";

type Who = { role: "mac" } | { role: "phone"; slot: number; since: number; answered: boolean };

export default {
  async fetch(request, env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/health") return Response.json({ ok: true, service: "eevee-link", version: 10 });
    const work = /^\/jobs(\/|$)/.test(url.pathname);
    const mail = /^\/google(\/|$)/.test(url.pathname);
    const held = /^\/keys(\/|$)/.test(url.pathname);
    const talk = /^\/chats(\/|$)/.test(url.pathname);
    const accounts = /^\/logins(\/|$)/.test(url.pathname);
    if (!work && !mail && !held && !talk && !accounts && url.pathname !== "/link") return new Response("Not found", { status: 404 });
    if (request.headers.has("Origin")) return new Response("Not allowed", { status: 401 });
    const mac = await allowed(request, env.MAC_KEY);
    if (!mac && !(await allowed(request, env.LINK_KEY))) return new Response("Not allowed", { status: 401 });
    if (work) return jobs(request, env.JOBS.get(env.JOBS.idFromName("home")), Boolean(chosen(env)), mac, same, env.AGENT_URL);
    if (mail) return google(request, env.GOOGLE.get(env.GOOGLE.idFromName("home")), mac, same);
    if (held) return keys(request, env.KEYS.get(env.KEYS.idFromName("home")), mac, same);
    if (accounts) return logins(request, env.KEYS.get(env.KEYS.idFromName("home")), mac, same);
    if (talk) return chats(request, env.CHATS.get(env.CHATS.idFromName("home")), mac, same);
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return new Response("Expected a WebSocket", { status: 426 });
    const role = url.searchParams.get("role");
    if (role !== "mac" && role !== "phone") return new Response("Which end is this?", { status: 400 });
    if ((role === "mac") !== mac) return new Response("Not allowed", { status: 401 });
    return env.LINK.get(env.LINK.idFromName("home")).fetch(request);
  },
} satisfies ExportedHandler<Env>;

async function allowed(request: Request, key: string | undefined): Promise<boolean> {
  const sent = request.headers.get("Authorization") ?? "";
  return key !== undefined && key.length >= 32 && sent.startsWith("Bearer ") && same(sent.slice(7), key);
}

async function same(one: string, other: string): Promise<boolean> {
  const digest = (text: string) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  const [a, b] = await Promise.all([digest(one), digest(other)]);
  return crypto.subtle.timingSafeEqual(a, b);
}

export class Link extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  override async fetch(request: Request): Promise<Response> {
    const role = new URL(request.url).searchParams.get("role");
    const { 0: theirs, 1: ours } = new WebSocketPair();
    if (role === "mac") {
      for (const old of this.ctx.getWebSockets("mac")) old.close(4001, "This Mac connected again");
      this.ctx.acceptWebSocket(ours, ["mac"]);
      ours.serializeAttachment({ role } satisfies Who);
      const phones = this.phones();
      ours.send(JSON.stringify({ phones: [...phones.keys()] }));
      for (const phone of phones.values()) tell(phone, { mac: true });
    } else {
      const taken = this.phones();
      let slot = [...Array(PHONES).keys()].find((n) => !taken.has(n));
      if (slot === undefined) {
        for (const [n, phone] of taken) {
          const who = phone.deserializeAttachment() as Who;
          if (who.role !== "phone" || who.answered || Date.now() - who.since < TO_ANSWER) continue;
          phone.close(4002, NOT_KNOWN);
          slot = n;
          break;
        }
      }
      if (slot === undefined) return new Response("Too many phones are connected", { status: 503 });
      this.ctx.acceptWebSocket(ours, ["phone"]);
      ours.serializeAttachment({ role: "phone", slot, since: Date.now(), answered: false } satisfies Who);
      const mac = this.mac();
      tell(ours, { mac: mac !== undefined });
      if (mac) tell(mac, { phone: slot, on: true });
    }
    return new Response(null, { status: 101, webSocket: theirs });
  }

  override webSocketMessage(socket: WebSocket, message: string | ArrayBuffer): void {
    if (typeof message === "string") return;
    if (message.byteLength === 0 || message.byteLength > MOST_BYTES) return socket.close(1009, "Too big");
    const who = socket.deserializeAttachment() as Who;
    if (who.role === "phone") {
      const framed = new Uint8Array(message.byteLength + 1);
      framed[0] = who.slot;
      framed.set(new Uint8Array(message), 1);
      const mac = this.mac();
      if (mac) pass(mac, framed);
    } else {
      const bytes = new Uint8Array(message);
      const phone = this.phones().get(bytes[0]!);
      if (!phone || bytes.length < 2) return;
      if (bytes.length === 2 && bytes[1] === UNKNOWN) {
        pass(phone, bytes.subarray(1));
        return phone.close(4002, NOT_KNOWN);
      }
      const known = phone.deserializeAttachment() as Who;
      if (known.role === "phone" && !known.answered) phone.serializeAttachment({ ...known, answered: true } satisfies Who);
      pass(phone, bytes.subarray(1));
    }
  }

  override webSocketClose(socket: WebSocket, code: number): void {
    try {
      socket.close(code === 1005 || code === 1006 ? 1000 : code);
    } catch {}
    this.left(socket);
  }

  override webSocketError(socket: WebSocket): void {
    this.left(socket);
  }

  private left(socket: WebSocket): void {
    const who = socket.deserializeAttachment() as Who | null;
    if (who?.role === "phone") {
      const mac = this.mac();
      if (mac && !this.phones(socket).has(who.slot)) tell(mac, { phone: who.slot, on: false });
    } else if (who && !this.mac(socket)) {
      for (const phone of this.phones().values()) tell(phone, { mac: false });
    }
  }

  private mac(except?: WebSocket): WebSocket | undefined {
    return this.ctx.getWebSockets("mac").find((s) => s !== except && s.readyState === WebSocket.OPEN);
  }

  private phones(except?: WebSocket): Map<number, WebSocket> {
    const out = new Map<number, WebSocket>();
    for (const s of this.ctx.getWebSockets("phone")) {
      const who = s.deserializeAttachment() as Who | null;
      if (s !== except && s.readyState === WebSocket.OPEN && who?.role === "phone") out.set(who.slot, s);
    }
    return out;
  }
}

function tell(socket: WebSocket, what: object): void {
  pass(socket, JSON.stringify(what));
}

function pass(socket: WebSocket, data: string | Uint8Array): void {
  try {
    socket.send(data);
  } catch {}
}
