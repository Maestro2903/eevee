import { spawn } from "node:child_process";
import { once } from "node:events";
import { createServer as http } from "node:http";
import { createServer } from "node:net";

export const KEY = "a-made-up-key-that-is-long-enough-0123";
export const MAC = "another-made-up-key-only-for-the-mac-0123";

export async function start(vars = {}, at = 0) {
  const probe = createServer().listen(at);
  await once(probe, "listening");
  const port = probe.address().port;
  probe.close();
  const all = { LINK_KEY: KEY, MAC_KEY: MAC, ...vars };
  const server = spawn("node_modules/.bin/wrangler", ["dev", "--local", "--port", port, "--persist-to", `.wrangler/test-${port}`, "--inspector-port", "0",
    ...Object.entries(all).flatMap(([k, v]) => ["--var", `${k}:${v}`]), "--log-level", "warn", "--show-interactive-dev-session=false"],
    { env: { ...process.env, WRANGLER_SEND_METRICS: "false", CI: "1" }, stdio: "ignore", detached: true });
  const stop = () => process.kill(-server.pid, "SIGTERM");
  for (let i = 0; i < 200; i++) {
    if (await fetch(`http://127.0.0.1:${port}/health`).then((r) => r.ok, () => false)) return { port, stop };
    await new Promise((r) => setTimeout(r, 100));
  }
  stop();
  throw new Error("the relay didn't start");
}

export async function claude(reply) {
  const asked = [];
  const server = http(async (req, res) => {
    let text = "";
    for await (const part of req) text += part;
    const body = JSON.parse(text);
    asked.push(body);
    const made = await reply(body, asked.length);
    if (typeof made === "number") {
      res.writeHead(made, { "content-type": "application/json" });
      return res.end(JSON.stringify({ type: "error", error: { type: "api_error", message: "no" } }));
    }
    const calls = made.some((b) => b.type === "tool_use");
    const message = { id: `msg_${asked.length}`, type: "message", role: "assistant", model: body.model, content: made, stop_reason: calls ? "tool_use" : "end_turn", stop_sequence: null,
      usage: { input_tokens: 100, output_tokens: 20, cache_creation_input_tokens: 5, cache_read_input_tokens: 7, server_tool_use: { web_search_requests: 1 } } };
    if (!body.stream) {
      res.writeHead(200, { "content-type": "application/json" });
      return res.end(JSON.stringify(message));
    }
    res.writeHead(200, { "content-type": "text/event-stream" });
    const tell = (type, data) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    tell("message_start", { message: { ...message, content: [], stop_reason: null } });
    made.forEach((b, index) => {
      tell("content_block_start", { index, content_block: b.type === "text" ? { type: "text", text: "" } : { ...b, input: {} } });
      tell("content_block_delta", { index, delta: b.type === "text" ? { type: "text_delta", text: b.text } : { type: "input_json_delta", partial_json: JSON.stringify(b.input) } });
      tell("content_block_stop", { index });
    });
    tell("message_delta", { delta: { stop_reason: message.stop_reason, stop_sequence: null }, usage: message.usage });
    tell("message_stop", {});
    res.end();
  }).listen(0, "127.0.0.1");
  await once(server, "listening");
  return { asked, url: `http://127.0.0.1:${server.address().port}`, stop: () => { server.closeAllConnections(); server.close(); } };
}
