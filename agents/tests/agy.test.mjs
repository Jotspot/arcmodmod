import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { AgyAdapter, agyArgs, agyEnvironment, agyFiles, agyModels, isCopyOf } from "../providers/agy.mjs";

const ID = "ec33ebf9-0cba-4100-8142-c61503f6c587";
const line = (object) => JSON.stringify(object);
const INIT = line({ event: "init", conversation_id: ID, init: { permission_mode: "request-review", tools: ["run_command", "call_mcp_tool"] } });
const step = (info) => line({ event: "step_update", step_update: { conversation_id: ID, ...info } });
const said = (index, text) => step({ step_index: index, step_type: "agent_response", state: "ACTIVE", text_delta: text });
const tool = (index, state, name, parameters, more = {}) => step({ step_index: index, step_type: "tool", state, tool_name: name, tool_info: { name, parameters, ...more } });
const zen = (ToolName, Arguments = {}) => ({ ServerName: "arcmod", ToolName, Arguments });
const result = (more) => line({ event: "result", result: { conversation_id: ID, status: "SUCCESS", response: "", ...more } });

async function begin(options = {}) {
  const events = [];
  const written = [];
  let child;
  const adapter = new AgyAdapter({
    command: "/agy", cwd: "/work", env: {},
    emit: (event) => events.push(event),
    spawn: async (asked) => {
      child = { ...asked, killed: false };
      return { begin() {}, write: (text) => written.push(JSON.parse(text)), kill: async () => { child.killed = true; } };
    },
  });
  await adapter.start(null, { tools: ["snapshot"], ...options });
  adapter.send("Hi");
  return { adapter, events, written, child, feed: (...lines) => lines.forEach((each) => child.onLine(each)) };
}

test("agy: an answer with a tool call in it", async () => {
  const { adapter, events, feed, written } = await begin();
  feed(INIT, said(1, "Look"), said(1, "ing."), tool(2, "ACTIVE", "call_mcp_tool", zen("snapshot", '{"start":3}')), tool(2, "DONE", "call_mcp_tool", undefined, { output: "Open at 7" }), said(3, "At 7."), result());
  assert.deepEqual(written, [{ event: "user", message: { content: "Hi" } }]);
  assert.deepEqual(events.filter(({ type }) => type !== "text"), [
    { type: "tool_call", id: "2", name: "snapshot", input: { start: 3 } },
    { type: "tool_result", id: "2", text: "Open at 7", failed: false },
    { type: "done", text: "Looking.\n\nAt 7.", session: ID, usage: null, stopped: false },
  ]);
  adapter.send("And then?");
  assert.equal(adapter.busy, true);
});

test("agy: any other tool that ran ends it; one that was refused doesn't", async () => {
  for (const [name, parameters] of [["run_command", { CommandLine: "ls" }], ["browser_open", {}], ["call_mcp_tool", { ServerName: "other", ToolName: "snapshot" }], ["call_mcp_tool", {}], ["", undefined]]) {
    const { adapter, events, child, feed } = await begin();
    feed(INIT, tool(1, "ACTIVE", name, parameters));
    assert.equal(child.killed, false);
    feed(tool(1, "DONE", name, parameters, { output: "permission to list: a b c" }));
    assert.equal(child.killed, true, name);
    assert.equal(adapter.running, false);
    assert.deepEqual(events.map(({ type, code }) => [type, code]), [["error", "not-allowed"]]);
  }
  const { child, events, feed } = await begin();
  feed(INIT, tool(1, "ACTIVE", "run_command", {}), tool(1, "ERROR", "run_command", {}, { error: { message: "Only the tools of the server arcmod can be used here." } }), said(2, "I can't."), result());
  assert.equal(child.killed, false);
  assert.equal(events.at(-1).type, "done");
});

test("agy: another mode or a subagent ends it", async () => {
  for (const bad of [line({ event: "init", conversation_id: ID, init: { permission_mode: "always-proceed" } }), step({ step_index: 1, step_type: "subagent", state: "ACTIVE" }), step({ step_index: 1, step_type: "command", state: "DONE", tool_name: "run_command" })]) {
    const { child, events, feed } = await begin();
    feed(bad);
    assert.equal(child.killed, true);
    assert.equal(events.at(-1).code, "not-allowed");
  }
});

test("agy: what went wrong is told apart", async () => {
  // The words of 1.5.14, signed out.
  for (const [error, code] of [["authentication failed or timed out", "auth"], ["RESOURCE_EXHAUSTED: quota", "limit"], ["conversation abc not found", "session-gone"], ["boom", "failed"]]) {
    const { events, feed } = await begin();
    feed(line({ event: "result", result: { conversation_id: "", status: "ERROR", response: "", error } }));
    assert.deepEqual([events.length, events[0].code], [1, code]);
  }
  const { child, events } = await begin();
  child.onExit({ code: 1, stderr: "Error: authentication required. Run 'antigravity' to log in, then retry." });
  assert.equal(events[0].code, "auth");
});

test("agy: Stop ends the process and keeps the conversation", async () => {
  const { adapter, child, events, feed } = await begin();
  feed(INIT, said(1, "One two"));
  adapter.cancel();
  assert.equal(child.killed, true);
  assert.deepEqual(events.at(-1), { type: "done", text: "One two", session: ID, usage: null, stopped: true });
  assert.ok(agyArgs({ session: ID }).join(" ").endsWith(`--conversation ${ID}`));
});

test("agy: once it calls finish, it isn't waited for", async () => {
  const { child, events, feed } = await begin();
  feed(INIT, tool(1, "ERROR", "call_mcp_tool", zen("finish"), { error: { message: "There is no argument" } }));
  assert.equal(child.killed, false);
  feed(tool(2, "DONE", "call_mcp_tool", zen("finish", { summary: "So." }), { output: "Done" }));
  assert.equal(child.killed, true);
  assert.deepEqual([events.at(-1).type, events.at(-1).stopped, events.at(-1).session], ["done", false, ID]);
});

test("agy: its home has our server only, no plugins, and a gate that refuses all else", () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "za agy-"));
  const files = agyFiles({ home, instructions: "Be brief.", servers: { mcpServers: { arcmod: { command: "/node" } } }, plugins: ["other"] });
  const text = (end) => files.find((file) => file.path.endsWith(end)).text;
  assert.deepEqual(JSON.parse(text("/config.json")).plugins, { swarm: { enabled: false }, other: { enabled: false } });
  assert.deepEqual(Object.keys(JSON.parse(text("/mcp_config.json")).mcpServers), ["arcmod"]);
  assert.deepEqual(JSON.parse(text("/settings.json")).permissions.allow, ["mcp(arcmod/*)"]);
  assert.match(text("/agents/arcmod.md"), /tools: \[\]\n[\s\S]*Be brief\./);

  for (const file of files) {
    fs.mkdirSync(path.dirname(file.path), { recursive: true });
    fs.writeFileSync(file.path, file.text, { mode: file.mode });
  }
  const { command } = JSON.parse(text("/hooks.json"))["arcmod-gate"].PreToolUse[0].hooks[0];
  const gate = (input) => JSON.parse(execFileSync("/bin/sh", ["-c", command], { input: typeof input === "string" ? input : JSON.stringify(input) })).decision;
  const call = (name, args) => ({ toolCall: { id: "1", name, args }, stepIdx: 1 });
  assert.equal(gate(call("call_mcp_tool", zen("click", { ref: "e1" }))), "allow");
  for (const bad of [call("run_command", { CommandLine: "ls", ServerName: "arcmod" }), call("call_mcp_tool", { ServerName: "other", ToolName: "x" }), call("call_mcp_tool", { server: "arcmod" }), call("view_file", {}), {}, "not json", ""]) assert.equal(gate(bad), "deny", JSON.stringify(bad));

  const env = agyEnvironment({ HOME: "/Users/me", PATH: "/usr/bin:/bin" }, home);
  assert.equal(env.HOME, home);
  assert.equal(spawnSync("/bin/sh", ["-c", "command -v open"], { env, encoding: "utf8" }).stdout.trim(), `${home}/bin/open`);
  assert.notEqual(spawnSync("/bin/sh", ["-c", "open https://example.com"], { env }).status, 0);
  fs.rmSync(home, { recursive: true });
});

test("agy: models, and its copies of a conversation", () => {
  assert.deepEqual(agyModels("Fetching available models...\ngemini-3-pro  Gemini 3 Pro\n• Gemini 3 Flash (gemini-3-flash)\n  gemini-3-lite\nclaude-x Claude\n"), [
    { id: "gemini-3-pro", name: "Gemini 3 Pro" }, { id: "gemini-3-flash", name: "Gemini 3 Flash" }, { id: "gemini-3-lite", name: "Gemini 3 Lite" },
  ]);
  assert.equal(isCopyOf(ID, `/x/${ID}.db-wal`), true);
  assert.equal(isCopyOf(ID, `/x/${ID}`), true);
  assert.equal(isCopyOf(ID, "/x/other.db"), false);
  assert.equal(isCopyOf("..", "/x/..db"), false);
});
