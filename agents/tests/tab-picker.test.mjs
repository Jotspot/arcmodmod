import assert from "node:assert/strict";
import { test } from "node:test";
import { matching } from "../window/tab-picker.mjs";

const tabs = [["This tab", "Pull requests"], ["Sourdough Bread", "theloaf.com"], ["Red kettle", "shop.example"], ["zen-browser/desktop", "github.com"], ["Café Lisboa", "maps.example"], ["My bread notes", "notes.example"]].map(([name, about]) => ({ name, about }));
const names = (typed) => matching(tabs, typed).map(({ name }) => name);

test("nothing typed is everything, in its order", () => {
  assert.deepEqual(matching(tabs, ""), tabs);
  assert.deepEqual(matching(tabs, "  "), tabs);
});

test("titles and sites are searched, the best first", () => {
  assert.deepEqual(names("github"), ["zen-browser/desktop"]);
  assert.deepEqual(names("bread"), ["Sourdough Bread", "My bread notes"]);
  assert.deepEqual(names("my br"), ["My bread notes"]);
  assert.deepEqual(names("RED"), ["Red kettle"]);
});

test("letters left out, first letters and accents are forgiven", () => {
  assert.equal(names("gthb")[0], "zen-browser/desktop");
  assert.equal(names("rk")[0], "Red kettle");
  assert.deepEqual(names("cafe"), ["Café Lisboa"]);
});

test("several words must each be there, so a sentence fits nothing", () => {
  assert.deepEqual(names("kettle red"), ["Red kettle"]);
  assert.deepEqual(names("sam said so"), []);
  assert.deepEqual(names("zzz"), []);
});
