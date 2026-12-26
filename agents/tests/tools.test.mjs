import assert from "node:assert/strict";
import { test } from "node:test";
import { definitions, runTool, toolNames } from "../host/tools.mjs";

const text = "A line of words here.\n".repeat(4000);
const page = { read: async () => ({ title: "T", url: "https://a.com/", text }), screenshot: async () => "abcd" };
const run = (name, args, at = { pages: new Map([["user", page]]) }) => runTool({ kit: "chat", name, args, at });

test("chats get reading tools, and the way to a task", () => {
  assert.deepEqual(definitions("chat").map(({ name }) => name), ["snapshot", "screenshot", "start_task"]);
});

test("a wrong call names the right arguments", async () => {
  for (const [name, args, says] of [
    ["snapshot", { strat: 1 }, /no argument "strat".*start \(integer, optional\)/],
    ["snapshot", { start: "1" }, /start must be a whole number/],
    ["snapshot", { start: -1 }, /0 or more/],
    ["snapshot", [], /must be an object/],
    ["screenshot", { tab: 1 }, /tab must be a string/],
    ["screenshot", { tab: "user2" }, /no page "user2".*There is: user/],
    ["screenshot", { ref: "e1" }, /no argument "ref"/],
    ["click", {}, /no tool "click".*snapshot, screenshot/],
    ["constructor", {}, /no tool/],
    ["snapshot", { start: 9999999 }, /only \d+ characters/],
  ]) {
    const { isError, content } = await run(name, args);
    assert.equal(isError, true);
    assert.match(content[0].text, says);
  }
});

test("a long page comes in parts that together are all of it", async () => {
  let start = 0;
  let all = "";
  for (let i = 0; i < 10; i += 1) {
    const said = (await run("snapshot", { start })).content[0].text;
    all += said.slice(said.indexOf("\n\n") + 2);
    const next = said.match(/with start (\d+)/);
    if (!next) break;
    start = Number(next[1]);
  }
  assert.equal(all, text);
});

test("with no page shared, nothing is read", async () => {
  const { isError, content } = await run("snapshot", {}, { pages: new Map() });
  assert.equal(isError, true);
  assert.match(content[0].text, /shared no page/);
});

// MARK: tasks

const desk = (risk = "") => {
  const did = [];
  const note = (name) => (...args) => (did.push([name, ...args]), { moved: false, closed: false, notes: [] });
  return {
    did, click: note("click"), press: note("press"),
    look: async (tab, about) => (did.push(["look", about.how]), { label: "Send", risk, details: "", site: "a.com" }),
    type: async (tab, ref, words) => (did.push(["type", words]), words),
    open: async () => "t1", read: async () => ({ title: "T", url: "https://a.com/", text: "hello" }),
  };
};
const task = (name, args, at) => runTool({ kit: "task", name, args, at });

test("a task gets the full set", () => {
  assert.deepEqual(toolNames("task"), ["tabs_list", "tab_open", "navigate", "snapshot", "click", "type", "press_key", "scroll", "screenshot", "wait_for", "ask_user", "finish"]);
  const click = definitions("task").find(({ name }) => name === "click").inputSchema;
  assert.deepEqual(click.required, ["tab", "ref"]);
  assert.deepEqual(Object.keys(click.properties.ref), ["type", "description"]);
});

test("a task's wrong calls do nothing and name the right arguments", async () => {
  for (const [name, args, says] of [
    ["click", {}, /tab is missing.*tab \(string\), ref \(string\)/],
    ["click", { tab: "t1", ref: "12" }, /ref must be a ref from the latest snapshot/],
    ["click", { tab: 1, ref: "e1" }, /tab must be a string/],
    ["click", { tab: "t1", ref: "e1", force: true }, /no argument "force"/],
    ["type", { tab: "t1", ref: "e1", text: "x", submit: "yes" }, /submit must be a boolean/],
    ["press_key", { tab: "t1", key: "a" }, /one of: Enter/],
    ["scroll", { tab: "t1", direction: "left" }, /one of: down, up/],
    ["wait_for", { tab: "t1", text: "x", seconds: 900 }, /1 to 60/],
    ["tab_open", { url: " " }, /url is empty/],
    ["Bash", { command: "ls" }, /no tool "Bash"/],
    ["toString", {}, /no tool/],
  ]) {
    const at = { desk: desk() };
    const { isError, content } = await task(name, args, at);
    assert.equal(isError, true, name);
    assert.match(content[0].text, says);
    assert.deepEqual(at.desk.did, []);
  }
});

test("what sends or submits waits for an OK, and a no is final", async () => {
  for (const [name, args, last] of [["click", { tab: "t1", ref: "e1" }, "click"], ["type", { tab: "t1", ref: "e1", text: "x", submit: true }, "press"], ["press_key", { tab: "t1", key: "Enter" }, "press"], ["press_key", { tab: "t1", key: "Space" }, "press"]]) {
    const no = { desk: desk("commit"), permit: async () => false };
    const refused = await task(name, args, no);
    assert.equal(refused.isError, true);
    assert.match(refused.content[0].text, /said no/);
    assert.ok(!no.desk.did.some(([what]) => what === last), name);
    const asked = [];
    const yes = { desk: desk("submit"), permit: async (about) => asked.push(about.text) };
    assert.equal((await task(name, args, yes)).isError, undefined);
    assert.equal(yes.desk.did.at(-1)[0], last);
    assert.deepEqual(asked, ["Submit “Send” on a.com?"]);
  }
});

test("after Stop, a task's tools do nothing", async () => {
  const { isError, content } = await task("tab_open", { url: "https://a.com" }, null);
  assert.equal(isError, true);
  assert.match(content[0].text, /stopped/);
});

test("a chat reads any page that came with the message, by its name", async () => {
  const other = { ...page, read: async () => ({ title: "Other", url: "https://b.com/", text: "second" }) };
  const at = { pages: new Map([["user", page], ["user2", other]]) };
  assert.match((await run("snapshot", { tab: "user2" }, at)).content[0].text, /second/);
  assert.match((await run("snapshot", {}, at)).content[0].text, /A line of words/);
});
