import assert from "node:assert/strict";
import { test } from "node:test";
import { CodexAdapter, codexArgs, codexForgetArgs, codexModels, codexThread } from "../providers/codex.mjs";

const ID = "01a2b2e5-886a-7d81-a2a0-569816e03e2f";
const servers = { mcpServers: { arcmod: { command: "/bin/sh", args: ["-c", "x"], env: { ARCMOD_TOKEN: "secret" } } } };
const turnTick = () => new Promise((done) => setTimeout(done, 0));

async function begin({ session, refuse = {}, ask = "Hi", theirs = { notes: { enabled: true } } } = {}) {
  const events = [];
  const written = [];
  let child;
  const feed = (...all) => all.forEach((each) => child.onLine(JSON.stringify(each)));
  const answers = {
    initialize: {}, "config/read": { config: { mcp_servers: theirs } }, "thread/start": { thread: { id: ID } }, "thread/resume": { thread: { id: ID } },
    "model/list": { data: [{ id: "gpt-a", displayName: "A" }, { id: "gpt-b", hidden: true }] }, "turn/start": { turn: { id: "t1" } }, "turn/interrupt": {},
  };
  const adapter = new CodexAdapter({
    command: "/codex", cwd: "/work", env: {},
    emit: (event) => events.push(event),
    spawn: async (asked) => {
      child = { ...asked, killed: false };
      return {
        begin() {},
        write: (text) => {
          const message = JSON.parse(text);
          written.push(message);
          if (message.id && message.method) queueMicrotask(() => feed(refuse[message.method] ? { id: message.id, error: refuse[message.method] } : { id: message.id, result: answers[message.method] }));
        },
        kill: async () => { child.killed = true; },
      };
    },
  });
  await adapter.start(null, { tools: ["snapshot"], instructions: "Be kind.", model: "gpt-a", effort: "low", session, servers });
  if (ask) adapter.send(ask);
  await turnTick();
  await turnTick();
  return { adapter, events, written, feed, child: () => child };
}
const item = (over, about) => ({ method: over ? "item/completed" : "item/started", params: { threadId: ID, item: about } });
const said = (delta) => ({ method: "item/agentMessage/delta", params: { threadId: ID, delta } });
const ended = (more) => ({ method: "turn/completed", params: { threadId: ID, turn: { id: "t1", status: "completed", error: null, ...more } } });
const kinds = (events) => events.filter(({ type }) => type !== "text" && type !== "models");

test("codex: the user's servers are off, ours is on, and no secret is an argument", async () => {
  const { written, child } = await begin();
  const { params } = written.find(({ method }) => method === "thread/start");
  assert.deepEqual(params.config.mcp_servers.notes, { enabled: false });
  assert.equal(params.config.mcp_servers.arcmod.env.ARCMOD_TOKEN, "secret");
  assert.equal(params.sandbox, "read-only");
  assert.equal(params.approvalPolicy, "never");
  assert.ok(!JSON.stringify(child().args).includes("secret"));
  for (const off of ["features.shell_tool=false", "features.unified_exec=false", "agents.enabled=false", 'web_search="disabled"']) assert.ok(codexArgs().includes(off), off);
  assert.deepEqual(codexThread({ cwd: "/work", instructions: "x", servers, theirs: ["a"] }).config.mcp_servers, { a: { enabled: false } }, "a chat without tools gets no server");
  // One of the user's that has our name can't take its place.
  assert.equal(codexThread({ cwd: "/work", instructions: "x", tools: ["snapshot"], servers, theirs: ["arcmod"] }).config.mcp_servers.arcmod.command, "/bin/sh");
});

test("codex: an answer with a tool call in it", async () => {
  const { events, feed, written, adapter } = await begin();
  const call = { type: "mcpToolCall", id: "c1", server: "arcmod", tool: "snapshot", arguments: { start: 3 } };
  feed(item(false, { type: "agentMessage", id: "m1" }), said("Look"), said("ing."), item(false, { ...call, status: "inProgress" }), item(true, { ...call, status: "completed", result: { content: [{ type: "text", text: "Open at 7" }] } }), item(false, { type: "agentMessage", id: "m2" }), said("At 7."), ended());
  assert.equal(written.find(({ method }) => method === "turn/start").params.input[0].text, "Hi");
  assert.deepEqual(kinds(events), [
    { type: "tool_call", id: "c1", name: "snapshot", input: { start: 3 } },
    { type: "tool_result", id: "c1", text: "Open at 7", failed: false },
    { type: "done", text: "Looking.\n\nAt 7.", session: ID, usage: null, stopped: false },
  ]);
  assert.deepEqual(events.find(({ type }) => type === "models").models, [{ id: "gpt-a", name: "A" }]);
  adapter.send("And then?");
  assert.equal(adapter.busy, true);
});

test("codex: anything it wasn't given ends it", async () => {
  const bad = [
    item(false, { type: "commandExecution", id: "x", command: "ls" }),
    item(false, { type: "mcpToolCall", id: "x", server: "notes", tool: "read" }),
    item(true, { type: "fileChange", id: "x", status: "completed" }),
    item(false, { type: "webSearch", id: "x" }),
    item(false, { type: "subAgentActivity", id: "x" }),
    { method: "item/started", params: { threadId: "another", item: { type: "agentMessage" } } },
    { method: "mcpServer/startupStatus/updated", params: { threadId: ID, name: "notes", status: "starting" } },
    { id: 9, method: "item/commandExecution/requestApproval", params: {} },
  ];
  for (const each of bad) {
    const { events, feed, child, adapter } = await begin();
    feed(each);
    assert.equal(child().killed, true, JSON.stringify(each));
    assert.equal(adapter.running, false);
    assert.equal(events.at(-1).code, "not-allowed");
  }
  const { child, feed, events } = await begin();
  feed(item(false, { type: "fileChange", id: "x", status: "inProgress" }), item(true, { type: "fileChange", id: "x", status: "failed" }), ended());
  assert.equal(child().killed, false, "a change the sandbox refused is no reason to end");
  assert.equal(events.at(-1).type, "done");
});

test("codex: stopping, before and after it was asked", async () => {
  const { adapter, events, feed, written } = await begin();
  feed(said("One"));
  adapter.cancel();
  await turnTick();
  assert.deepEqual(written.at(-1).params, { threadId: ID, turnId: "t1" });
  feed(ended({ status: "interrupted" }));
  assert.deepEqual(kinds(events).at(-1), { type: "done", text: "One", session: ID, usage: null, stopped: true });
});

test("codex: what goes wrong is told apart", async () => {
  const limit = await begin();
  limit.feed({ method: "account/rateLimits/updated", params: { rateLimits: { primary: { usedPercent: 100, resetsAt: 5 }, secondary: { usedPercent: 40, resetsAt: 9 } } } }, ended({ status: "failed", error: { message: "x", codexErrorInfo: "usageLimitExceeded" } }));
  assert.deepEqual([limit.events.at(-1).code, limit.events.at(-1).resetsAt], ["limit", 5000]);
  const out = await begin();
  out.feed(ended({ status: "failed", error: { message: "x", codexErrorInfo: "unauthorized" } }));
  assert.equal(out.events.at(-1).code, "auth");
  const gone = await begin({ session: ID, ask: null, refuse: { "thread/resume": { message: `no rollout found for thread id ${ID}` } } });
  assert.equal(gone.events.at(-1).code, "session-gone");
  // Something is wrong before anyone asks: the first message hears of it.
  const early = await begin({ refuse: { "thread/start": { message: "bad settings" } } });
  assert.deepEqual([early.events.at(-1).code, early.events.at(-1).message, early.adapter.running], ["failed", "bad settings", false]);
  const died = await begin();
  died.child().onExit({ code: 2, stderr: "boom" });
  assert.equal(died.events.at(-1).code, "exited");
});

test("codex: only a real id is deleted", () => {
  assert.deepEqual(codexForgetArgs(ID), ["delete", "--force", ID]);
  assert.equal(codexForgetArgs("--help"), null);
  assert.deepEqual(codexModels(null), []);
});
