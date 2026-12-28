import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { MODELS, answering } from "../host/models.mjs";
import { nameAnswer, nameQuestion } from "../host/names.mjs";

const root = new URL("..", import.meta.url).pathname;
const read = (file) => fs.readFileSync(path.join(root, file), "utf8");
const code = ["host/agent-host.mjs", ...fs.readdirSync(path.join(root, "window")).filter((file) => file !== "settings-view.mjs").map((file) => `window/${file}`), "main.mjs", "../mods/local/Agents.m"].map(read).join("\n");

test("every setting on the panel is read somewhere", () => {
  const names = [...read("window/settings-view.mjs").matchAll(/\{ name: "([^"]+)"/g)].map(([, name]) => name);
  assert.ok(names.length > 12);
  assert.equal(new Set(names).size, names.length);
  for (const name of names) assert.ok(code.includes(`"${name}"`) || code.includes(`agents.${name}"`), `${name} does nothing`);
});

test("a name is a few words, and anything else is none", () => {
  assert.equal(nameAnswer(' "Kettle Comparison." \n'), "Kettle Comparison");
  for (const said of ["", "Sure!\nKettles", "x".repeat(41), "I would be glad to help you with that now"]) assert.equal(nameAnswer(said), "", said);
  assert.equal(nameQuestion("Do\n this", { title: "Re: Dinner" }), "Page in front: Re: Dinner\nRequest: Do this");
});

test("each provider's usual model is one that can be chosen", () => {
  for (const [provider, { usual, models }] of Object.entries(MODELS)) assert.ok(models.some(({ id }) => id === usual), provider);
});

test("the settings show who answers here, and a model that only the CLI lists", async () => {
  const saved = { "agents.provider.usual": "codex", "agents.codex.model": "gpt-from-the-list" };
  globalThis.Services = { prefs: { getStringPref: (name, usual) => saved[name] ?? usual, getBoolPref: (name, usual) => saved[name] ?? usual, setStringPref: (name, value) => (saved[name] = value), setBoolPref() {} } };
  const { settingsView } = await import("../window/settings-view.mjs");
  const made = [];
  const createElement = (tag) => {
    const element = { tag, children: [], append: (...all) => element.children.push(...all), addEventListener: (_, run) => (element.run = run) };
    made.push(element);
    return element;
  };
  const row = (words) => made.find(({ children }) => children[0]?.textContent === words).children[1];
  settingsView({ createElement });
  assert.equal(row("New messages go to").value, "auto");
  assert.match(row("New messages go to").children[0].textContent, /Codex/);
  assert.equal(row("Claude’s model").value, "sonnet");
  assert.equal(row("Codex’s model").value, "gpt-from-the-list");
  assert.ok(row("Codex’s model").children.some(({ value }) => value === "gpt-from-the-list"));
  Object.assign(row("Claude’s model"), { value: "opus" }).run();
  assert.equal(saved["agents.model"], "opus");
  saved["agents.provider"] = "claude";
  made.length = 0;
  settingsView({ createElement });
  assert.equal(row("New messages go to").value, "claude");
});

test("Max's order and switches decide who answers", async () => {
  const saved = { "agents.provider.usual": "agy", "agents.provider.off": "codex" };
  globalThis.Services = { prefs: { getStringPref: (name, usual) => saved[name] ?? usual, getBoolPref: (_, usual) => usual } };
  assert.equal(answering(), "agy", "the first in the order");
  for (const none of ["auto", "", "codex", "constructor"]) {
    saved["agents.provider"] = none;
    assert.equal(answering(), "agy", `"${none}" isn't a choice that counts`);
  }
  saved["agents.provider"] = "claude";
  assert.equal(answering(), "claude", "one that was chosen and is on");
  const { settingsView } = await import("../window/settings-view.mjs");
  const made = [];
  settingsView({ createElement: () => { const element = { append() {}, addEventListener() {} }; made.push(element); return element; } });
  const words = made.map(({ textContent }) => textContent).filter(Boolean);
  assert.ok(words.includes("Claude’s model") && words.includes("Gemini’s model"));
  assert.ok(!words.some((each) => each === "Codex" || each.startsWith("Codex’s")), "one that's off is still listed");
});
