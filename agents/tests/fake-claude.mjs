// Stands in for the claude CLI, so the tests use none of the plan. It speaks
// the same stream (see tests/streams), remembers sessions in a folder, and
// writes down each start.
//   "slow …"   a word every 50 ms       "markdown"  an answer with everything
//   "fail"     an error                 "die"       it exits mid-answer
//   "recall"   every message this session has heard
//   "use <tool> <json>"   calls a tool, through the real relay
//   "Tabs: …"  Tidy's question, sorted by a word in the titles
//   "Request: …"  asked for a name
//   "do <json>"   calls [[tool, args], …] in turn; "@words" as a ref is what
//                 has those words in the last snapshot
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import readline from "node:readline";

const [folder, ...args] = process.argv.slice(2);
const option = (name) => (args.includes(name) ? args[args.indexOf(name) + 1] : null);
const say = (event) => process.stdout.write(`${JSON.stringify({ ...event, session_id: session })}\n`);

const session = option("--resume") ?? randomUUID();
const memory = path.join(folder, `${session}.json`);
fs.appendFileSync(path.join(folder, "starts.jsonl"), `${JSON.stringify({ pid: process.pid, args, env: Object.keys(process.env), cwd: process.cwd(), resumed: option("--resume") })}\n`);

if (option("--resume") && !fs.existsSync(memory)) {
  say({ type: "result", subtype: "error_during_execution", is_error: true, errors: [`No conversation found with session ID: ${session}`] });
  process.exit(1);
}
const heard = fs.existsSync(memory) ? JSON.parse(fs.readFileSync(memory, "utf8")) : [];
let interrupted = false;

const MARKDOWN = "# Title\n\nSome **bold** and [a link](https://example.com/) and [a trap](javascript:alert(1)).\n\n- one\n- two\n\n```js\nlet a = '<img src=x onerror=boom()>';\n```\n\n<img src=x onerror=\"window.pwned = true\">\n\n![pic](https://example.com/spy.png)\n\n| a | b |\n|---|---|\n| 1 | 2 |";

// Just enough of an MCP client.
let relay = null;
function mcp(method, params) {
  if (!relay) {
    const { command, args: rest, env } = JSON.parse(fs.readFileSync(option("--mcp-config"), "utf8")).mcpServers.arcmod;
    const child = spawn(command, rest, { env: { ...process.env, ...env }, stdio: ["pipe", "pipe", "inherit"] });
    relay = { child, calls: 0, waiting: new Map() };
    readline.createInterface({ input: child.stdout }).on("line", (line) => {
      const { id, result, error } = JSON.parse(line);
      relay.waiting.get(id)?.(result ?? error);
    });
    mcp("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "fake", version: "1" } });
    child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" })}\n`);
  }
  const id = (relay.calls += 1);
  relay.child.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
  return new Promise((resolve) => relay.waiting.set(id, resolve));
}

const think = (thinking) => {
  say({ type: "stream_event", event: { type: "content_block_start", content_block: { type: "thinking" } } });
  for (const piece of thinking.match(/[\s\S]{1,9}/g)) say({ type: "stream_event", event: { type: "content_block_delta", delta: { type: "thinking_delta", thinking: piece } } });
};

let calls = 0;
async function use(name, input) {
  think(`Now I want **${name}**.`);
  const call = `t${(calls += 1)}`;
  say({ type: "assistant", message: { content: [{ type: "tool_use", id: call, name: `mcp__arcmod__${name}`, input }] } });
  const { content, isError } = await mcp("tools/call", { name, arguments: input });
  say({ type: "user", message: { content: [{ type: "tool_result", tool_use_id: call, content, is_error: isError }] } });
  const words = content.map((part) => part.text ?? `${part.mimeType} ${part.data.length} ${part.data.slice(0, 4)}`).join("\n");
  fs.appendFileSync(path.join(folder, "results.txt"), `${name}> ${words}\n`);
  return words;
}

async function doAll(steps) {
  const said = [];
  let seen = "";
  for (const [name, input] of steps) {
    if (interrupted) break;
    // It is for chats: asked again as a task, it has done its part.
    if (name === "start_task" && !option("--allowedTools")?.includes(name)) continue;
    if (input.ref?.startsWith("@")) {
      const words = input.ref.slice(1);
      input.ref = [...seen.matchAll(/\[((?:f\d+)?e\d+) ([^\]]*)\]/g)].find((each) => each[2].includes(words))?.[1] ?? "e9999";
    }
    const result = await use(name, input);
    if (result.includes("Address: ")) seen = result;
    said.push(`${name}> ${result}`);
  }
  return said.join("\n");
}

// Tidy's question: shops in one group, and what is called a recipe in another.
function sorted(text) {
  const of = (word) => [...text.matchAll(/^(\d+)\. (.*) \(/gm)].filter(([, , title]) => title.includes(word)).map(([, at]) => Number(at));
  return JSON.stringify({ groups: [{ name: "Shops", tabs: of("Shop") }, { name: "Recipes", tabs: of("Recipe") }] });
}

async function answer(whole) {
  // The question comes last, after what goes along with it.
  const text = whole.split(/\/>\n\n|<\/selected_text>\n\n/).at(-1);
  heard.push(whole === text ? text : whole);
  fs.writeFileSync(memory, JSON.stringify(heard));
  interrupted = false;
  say({ type: "system", subtype: "init", tools: [], mcp_servers: [] });
  if (text.startsWith("fail")) return say({ type: "result", subtype: "success", is_error: true, result: "API Error: overloaded" });
  const reply = text.startsWith("Page: ") ? `Summed up: ${text.split("\n")[0].slice(6)}.\nclock | Time | Five minutes at most\nprice | Price | 12 pounds\nodd | Else | Not an icon it was given` : text.startsWith("Pages:") ? "Named by Haiku" : /^Request: /m.test(text) ? "Named by Haiku" : text.startsWith("Tabs:") ? sorted(text) : text.startsWith("slow") ? "word ".repeat(60) : text.startsWith("markdown") ? MARKDOWN : text.startsWith("use") ? await use(text.split(" ")[1], JSON.parse(text.split(" ").slice(2).join(" ") || "{}")) : text.startsWith("do ") ? await doAll(JSON.parse(text.slice(3))) : text.startsWith("recall") ? heard.join(" / ") : `You said: ${text}`;
  const pieces = text.startsWith("slow") ? reply.match(/\S+ /g) : reply.match(/[\s\S]{1,9}/g);
  say({ type: "stream_event", event: { type: "content_block_start", content_block: { type: "text" } } });
  for (const [at, piece] of pieces.entries()) {
    if (interrupted) return say({ type: "result", subtype: "error_during_execution", is_error: true, terminal_reason: "aborted_streaming" });
    if (text.startsWith("die") && at === 1) process.exit(3);
    say({ type: "stream_event", event: { type: "content_block_delta", delta: { type: "text_delta", text: piece } } });
    await new Promise((go) => setTimeout(go, /^(slow|Page: Flow\n)/.test(text) ? 50 : 1));
  }
  say({ type: "result", subtype: "success", is_error: false, result: reply, usage: {} });
}

readline.createInterface({ input: process.stdin })
  .on("line", (line) => {
    const message = JSON.parse(line);
    if (message.type === "user") answer(message.message.content[0].text);
    else if (message.request?.subtype === "interrupt") interrupted = true;
    else if (message.request?.subtype === "get_usage") {
      const resets_at = new Date(Date.now() + 3600000).toISOString();
      say({ type: "control_response", response: { subtype: "success", request_id: message.request_id, response: { rate_limits: { five_hour: { utilization: heard.at(-1)?.endsWith("how much") ? 84 : 20, resets_at }, seven_day: { utilization: 12, resets_at } } } } });
    }
  })
  .on("close", () => process.exit(0));
