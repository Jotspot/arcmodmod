import assert from "node:assert/strict";
import { test } from "node:test";
import { limitWords, mostUsed } from "../host/usage.mjs";

const NOW = new Date(2026, 11, 20, 12).getTime();
const at = (hours) => NOW + hours * 3600000;
const text = (session, week) => JSON.stringify({ session, week });

test("the limits in words, without what has been reset since", () => {
  const [session, week] = limitWords(text({ used: 0.29, resetsAt: at(2) }, { used: 1, resetsAt: at(72) }), NOW);
  assert.match(session, /^5-hour limit: 29% used, resets at 2:00.PM$/);
  assert.match(week, /^Weekly limit: 100% used, resets Wednesday at 12:00.PM$/);
  assert.deepEqual(limitWords(text({ used: 0.5, resetsAt: at(-1) }), NOW), []);
  for (const broken of ["", "{", "null", "[]", '{"session":{"used":"9"}}']) assert.deepEqual(limitWords(broken, NOW), [], broken);
});

test("it is shown without asking only once a limit is near", () => {
  assert.equal(mostUsed(text({ used: 0.79, resetsAt: at(1) }, { used: 0.1, resetsAt: at(9) }), NOW), "");
  assert.equal(mostUsed(text({ used: 0.1, resetsAt: at(1) }, { used: 0.859, resetsAt: at(9) }), NOW), "85%");
  assert.equal(mostUsed(text({ used: 0.99, resetsAt: at(-1) }), NOW), "");
});
