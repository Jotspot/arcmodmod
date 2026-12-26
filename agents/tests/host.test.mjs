import assert from "node:assert/strict";
import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { ChatStore, titleOf } from "../host/chat-store.mjs";

const io = {
  read: async (file) => JSON.parse(await fs.readFile(file, "utf8")),
  write: async (file, object) => fs.writeFile(file, JSON.stringify(object)),
  remove: (file) => fs.rm(file, { force: true }),
  list: async (folder) => (await fs.readdir(folder)).map((name) => path.join(folder, name)),
  makeFolder: (folder) => fs.mkdir(folder, { recursive: true }),
};

async function open(folder) {
  const store = new ChatStore({ io, folder });
  await store.open();
  return store;
}

test("chats come back after a restart, newest first", async () => {
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), "za-"));
  const store = await open(folder);
  const one = store.create("one", "First\nchat", 1);
  store.add(one, { role: "user", text: "First\nchat" }, 1);
  const two = store.create("two", "Second", 2);
  store.add(two, { role: "user", text: "Second" }, 2);
  store.add(one, { role: "assistant", text: "Hi" }, 3);
  await store.flush();

  const again = await open(folder);
  assert.deepEqual(again.list().map(({ id, title }) => [id, title]), [["one", "First"], ["two", "Second"]]);
  assert.deepEqual((await again.get("one")).messages.map(({ text }) => text), ["First\nchat", "Hi"]);
});

test("a chat that was being answered when ArcMod crashed says so, once", async () => {
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), "za-"));
  const store = await open(folder);
  const chat = store.create("cut", "Buy tea", 1);
  chat.busy = true;
  store.add(chat, { role: "user", text: "Buy tea" }, 1);
  store.add(store.create("whole", "Hi", 2), { role: "user", text: "Hi" }, 2);
  await store.flush();

  for (let start = 0; start < 2; start += 1) {
    const again = await open(folder);
    await again.flush();
    assert.deepEqual(again.list().map(({ id, updated, busy, cut }) => [id, updated, busy, cut]), [["whole", 2, undefined, undefined], ["cut", 1, undefined, true]]);
    const { busy, messages } = await again.get("cut");
    assert.equal(busy, undefined);
    assert.deepEqual(messages.map(({ role, cut }) => [role, cut]), [["user", undefined], ["assistant", true]]);
  }
});

test("a broken index is made again; a broken chat is only itself lost", async () => {
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), "za-"));
  const store = await open(folder);
  store.add(store.create("good", "Good"), { role: "user", text: "Good" });
  store.add(store.create("bad", "Bad"), { role: "user", text: "Bad" });
  await store.flush();
  await fs.writeFile(path.join(folder, "index.json"), "[{");
  await fs.writeFile(path.join(folder, "bad.json"), "{");
  const again = await open(folder);
  assert.deepEqual(again.list().map(({ id }) => id), ["good"]);
  assert.equal(await again.get("bad"), null);
});

test("a deleted chat stays deleted when its answer comes late", async () => {
  const folder = await fs.mkdtemp(path.join(os.tmpdir(), "za-"));
  const store = await open(folder);
  const chat = store.create("gone", "Gone");
  store.add(chat, { role: "user", text: "Gone" });
  store.remove("gone");
  store.add(chat, { role: "assistant", text: "late" });
  await store.flush();
  assert.deepEqual(await fs.readdir(folder), ["index.json"]);
  assert.deepEqual(store.list(), []);
});

test("titles are one short line", () => {
  assert.equal(titleOf("  Hello   there \nmore"), "Hello there");
  assert.equal(titleOf("x".repeat(90)).length, 60);
});
