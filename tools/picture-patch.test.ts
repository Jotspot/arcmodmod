import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";

// The patched executable isn't in this checkout, so this reads the instruction that patch-local-mode.ts writes.
test("a click on a video's little window asks whether it takes keys before Arc comes to the front", () => {
  const source = readFileSync(join(import.meta.dir, "patch-local-mode.ts"), "utf8");
  const hex = (name: string, pattern: RegExp): Buffer => Buffer.from(source.match(pattern)?.[1] ?? name, "hex");
  const before = hex("original", /pictureActivates = Buffer\.from\("([0-9a-f]+)"/).readUInt32LE(4);
  const after = hex("replacement", /pictureStays\.set\(Buffer\.from\("([0-9a-f]+)"/).readUInt32LE(0);
  const load = (word: number) => ({ rest: (word & ~(0xfff << 10)) >>> 0, offset: ((word >>> 10) & 0xfff) * 8 });
  expect(load(before)).toEqual({ rest: 0xf94002b7, offset: 0x28 });
  expect(load(after)).toEqual({ rest: 0xf94002b7, offset: 0x20 });
});
