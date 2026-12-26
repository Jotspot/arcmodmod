import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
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
