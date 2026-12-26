import assert from "node:assert/strict";
import fs from "node:fs";
import { test } from "node:test";
import { ClaudeAdapter, claudeArgs } from "../providers/claude.mjs";

const stream = (name) => fs.readFileSync(new URL(`./streams/${name}`, import.meta.url), "utf8").trim().split("\n");
const line = (object) => JSON.stringify(object);
const INIT = line({ type: "system", subtype: "init", session_id: "s1", tools: [], mcp_servers: [] });
const said = (text) => line({ type: "stream_event", session_id: "s1", event: { type: "content_block_delta", delta: { type: "text_delta", text } } });
const result = (more) => line({ type: "result", subtype: "success", is_error: false, session_id: "s1", result: "", ...more });

async function begin(options = {}) {
  const events = [];
  const written = [];
  let child;
  const adapter = new ClaudeAdapter({
    command: "/claude", cwd: "/work", env: {},
    emit: (event) => events.push(event),
    spawn: async (asked) => {
      child = { ...asked, killed: false };
      return { begin() {}, write: (text) => written.push(JSON.parse(text)), kill: async () => { child.killed = true; } };
    },
  });
  await adapter.start(null, { instructions: "Be brief.", ...options });
  return { adapter, events, written, child, feed: (...lines) => lines.forEach((each) => child.onLine(each)) };
}

const text = (events) => events.filter(({ type }) => type === "text").map((event) => event.text).join("");

test("a recorded conversation: answers, a stop, and an answer after it", async () => {
  const { adapter, events, feed, written } = await begin();
  const lines = stream("chat-2.1.337.jsonl");
  const ends = lines.flatMap((each, at) => (JSON.parse(each).type === "result" ? [at + 1] : []));
  assert.equal(ends.length, 4);
  let from = 0;
  ends.forEach((end, turn) => {
    adapter.send(`message ${turn}`);
    if (turn === 2) adapter.cancel();
    feed(...lines.slice(from, end));
    from = end;
  });
  const done = events.filter(({ type }) => type === "done");
  assert.deepEqual(done.map((event) => [event.text, event.stopped]), [["ok", false], ["Teal", false], ["one", true], ["back", false]]);
  assert.equal(new Set(done.map((event) => event.session)).size, 1);
  assert.equal(events.some(({ type }) => type === "error"), false);
  assert.equal(adapter.running, true);
  assert.deepEqual(written.filter((each) => each.type === "control_request").map((each) => each.request.subtype), ["initialize", "interrupt"]);
});

test("a recorded answer that read the page", async () => {
  const { adapter, events, feed } = await begin({ tools: ["snapshot"], config: "/c.json" });
  adapter.send("When does it open?");
  feed(...stream("tool-2.1.337.jsonl"));
  assert.deepEqual(events.filter(({ type }) => type !== "text").map(({ type, name, failed }) => [type, name ?? failed]), [["tool_call", "snapshot"], ["tool_result", false], ["done", undefined]]);
  assert.match(events.at(-1).text, /7:42/);
});

test("with our tools, any other tool or server still stops it", async () => {
  for (const init of [{ tools: ["mcp__arcmod__snapshot", "Bash"] }, { tools: ["mcp__arcmod__click"] }, { tools: [], mcp_servers: [{ name: "arcmod" }, { name: "other" }] }]) {
    const { adapter, events, feed } = await begin({ tools: ["snapshot"], config: "/c.json" });
    adapter.send("hi");
    feed(line({ type: "system", subtype: "init", ...init }));
    assert.equal(events.at(-1).code, "not-allowed");
  }
});

test("a session that is gone is said so, even between answers", async () => {
  const { adapter, events, feed } = await begin({ session: "old" });
  feed(...stream("session-gone-2.1.337.jsonl"));
  assert.deepEqual(events.map(({ type, code }) => [type, code]), [["error", "session-gone"]]);
  assert.equal(adapter.running, false);
});

test("a tool it wasn't given stops it", async () => {
  for (const event of [
    { type: "system", subtype: "init", tools: ["Bash"] },
    { type: "system", subtype: "init", tools: [], mcp_servers: [{ name: "other" }] },
    { type: "control_request", request_id: "1", request: { subtype: "can_use_tool", tool_name: "Write" } },
  ]) {
    const { adapter, events, feed, child } = await begin();
    adapter.send("hi");
    feed(line(event));
    assert.deepEqual(events.map(({ type, code }) => [type, code]), [["error", "not-allowed"]]);
    assert.equal(child.killed, true);
    assert.equal(adapter.running, false);
  }
});

test("a tool's name it got wrong is let go, unless something ran", async () => {
  const call = (name) => line({ type: "assistant", message: { content: [{ type: "tool_use", id: "1", name, input: {} }] } });
  const back = (content, is_error) => line({ type: "user", message: { content: [{ type: "tool_result", tool_use_id: "1", content, is_error }] } });
  const { adapter, events, feed } = await begin({ tools: ["click"], config: "/c.json" });
  adapter.send("hi");
  feed(call("click"), back("<tool_use_error>Error: No such tool available: click</tool_use_error>", true), said("Done"), result());
  assert.deepEqual(events.map(({ type }) => type), ["text", "done"]);
  for (const [name, ...answer] of [["click", "ok", false], ["Bash", "uid=501", false], ["Read", "permission denied", true]]) {
    const again = await begin({ tools: ["click"], config: "/c.json" });
    again.adapter.send("hi");
    again.feed(call(name), back(...answer));
    assert.equal(again.events.at(-1).code, "not-allowed");
    assert.equal(again.child.killed, true);
  }
});

test("the plan's use is heard in both of its forms, also between answers", async () => {
  const { adapter, events, written, feed } = await begin();
  adapter.askUsage();
  assert.equal(written.at(-1).request.subtype, "get_usage");
  feed(line({ type: "control_response", response: { subtype: "success", response: { rate_limits: { five_hour: { utilization: 9, resets_at: "2026-12-20T10:30:00+00:00" }, seven_day: null } } } }));
  feed(line({ type: "rate_limit_event", rate_limit_info: { status: "allowed", unifiedWindows: { five_hour: { utilization: 0.08, resetsAt: 1797762600 }, seven_day: { utilization: 0.01, resetsAt: 1798340400 } } } }));
  feed(line({ type: "control_response", response: { subtype: "error", error: "no such request" } }), line({ type: "control_response", response: { response: { rate_limits: { five_hour: { utilization: null } } } } }));
  assert.deepEqual(events, [
    { type: "usage", windows: { session: { used: 0.09, resetsAt: 1797762600000 } } },
    { type: "usage", windows: { session: { used: 0.08, resetsAt: 1797762600000 }, week: { used: 0.01, resetsAt: 1798340400000 } } },
  ]);
  await adapter.stop();
  adapter.askUsage();
});

test("failures are told apart", async () => {
  const cases = [
    [[line({ type: "assistant", error: "authentication_failed", message: { content: [] } }), result({ is_error: true, result: "Please run /login" })], "auth"],
    [[line({ type: "rate_limit_event", rate_limit_info: { status: "rejected", resetsAt: 1797674400 } }), result({ is_error: true, result: "limit" })], "limit"],
    [[result({ is_error: true, result: "API Error: 529 Overloaded" })], "failed"],
  ];
  for (const [lines, code] of cases) {
    const { adapter, events, feed } = await begin();
    adapter.send("hi");
    feed(INIT, said("Half"), ...lines);
    const error = events.at(-1);
    assert.equal(error.code, code);
    assert.equal(error.text, "Half");
    if (code === "limit") assert.equal(error.resetsAt, 1797674400000);
    if (code === "failed") assert.match(error.message, /Overloaded/);
    assert.equal(adapter.busy, false);
  }
});

test("a process that ends mid-answer is an error; one that was canceled isn't", async () => {
  const died = await begin();
  died.adapter.send("hi");
  died.feed(INIT, said("Half"));
  died.child.onExit({ code: 1, stderr: "boom" });
  assert.equal(died.events.at(-1).code, "exited");
  assert.match(died.events.at(-1).message, /boom/);

  const canceled = await begin();
  canceled.adapter.send("hi");
  canceled.feed(INIT, said("Half"));
  canceled.adapter.cancel();
  canceled.child.onExit({ code: 1, stderr: "" });
  assert.deepEqual([canceled.events.at(-1).type, canceled.events.at(-1).text], ["done", "Half"]);
});

test("noise, unknown events and late lines change nothing", async () => {
  const { adapter, events, feed, child } = await begin();
  adapter.send("hi");
  feed("not json", line({ type: "something_new" }), INIT, said("A"), result());
  assert.equal(text(events), "A");
  await adapter.stop();
  const count = events.length;
  child.onLine(said("late"));
  child.onExit({ code: 0, stderr: "" });
  assert.equal(events.length, count);
});

test("it gets no tools, servers or customizations", () => {
  const args = claudeArgs({ model: "sonnet", session: "s1", instructions: "x" });
  assert.equal(args[args.indexOf("--tools") + 1], "");
  for (const flag of ["--strict-mcp-config", "--disable-slash-commands"]) assert.ok(args.includes(flag));
  assert.equal(args[args.indexOf("--setting-sources") + 1], "");
  assert.equal(args[args.indexOf("--permission-prompts") + 1], "none");
  assert.equal(args[args.indexOf("--mcp-config") + 1], '{"mcpServers":{}}');
  assert.ok(!args.includes("--allowedTools"));
  const reading = claudeArgs({ instructions: "x", tools: ["snapshot"], config: "/c.json" });
  assert.equal(reading[reading.indexOf("--mcp-config") + 1], "/c.json");
  assert.equal(reading[reading.indexOf("--allowedTools") + 1], "mcp__arcmod__snapshot");
  assert.equal(args[args.indexOf("--resume") + 1], "s1");
  assert.ok(!args.includes("--bare"));
});
