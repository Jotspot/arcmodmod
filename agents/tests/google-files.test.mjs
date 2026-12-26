import assert from "node:assert/strict";
import { test } from "node:test";
import { exportOf } from "../window/google-files.mjs";

const ID = "195j9eDD3ccgjQRttHhJPymLJUCOUjs-jmwTrekvdjFE";
const to = (address) => exportOf(address)?.url ?? null;

test("a file's own text is at its export address, for the same account", () => {
  assert.equal(to(`https://docs.google.com/document/d/${ID}/edit?tab=t.0#heading=h.1`), `https://docs.google.com/document/d/${ID}/export?format=txt`);
  assert.equal(to(`https://docs.google.com/document/u/1/d/${ID}/edit`), `https://docs.google.com/document/u/1/d/${ID}/export?format=txt`);
  assert.equal(to(`https://docs.google.com/a/school.org/document/d/${ID}/edit`), `https://docs.google.com/a/school.org/document/d/${ID}/export?format=txt`);
  assert.equal(to(`https://docs.google.com/spreadsheets/d/${ID}/edit?gid=1#gid=42`), `https://docs.google.com/spreadsheets/d/${ID}/export?format=csv&gid=42`);
  assert.equal(to(`https://docs.google.com/presentation/d/${ID}/edit#slide=id.p`), `https://docs.google.com/presentation/d/${ID}/export/txt`);
});

test("nothing else has one", () => {
  for (const address of [
    "https://docs.google.com/document/u/0/",
    `https://docs.google.com/forms/d/${ID}/edit`,
    `https://docs.google.com.evil.com/document/d/${ID}/edit`,
    `https://evil.com/document/d/${ID}/edit`,
    `http://docs.google.com/document/d/${ID}/edit`,
    "https://docs.google.com/document/d/e/2PACX-short/pub",
    "nonsense",
  ]) assert.equal(to(address), null, address);
});
