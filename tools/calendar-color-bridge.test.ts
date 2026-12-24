import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { calendarColorBridge as bridge, calendarColorBridgeAddress as base, calendarColorSites as sites, calendarColorSymbol as symbol } from "./calendar-color-bridge";
import { patchLocalMode } from "./patch-local-mode";

const target = (word: number, pc: bigint): bigint => pc + BigInt.asIntN(26, BigInt(word & 0x3ffffff)) * 4n;
const word = (at: number): number => bridge.readUInt32LE(at);

test("each site calls Arc's color helper, and then the bridge, at the entry for its register", () => {
  for (const { address, original, replacement } of sites) {
    expect(target(original.readUInt32LE(0), address)).toBe(0x1009a946cn);
    const entry = target(replacement.readUInt32LE(0), address);
    expect(entry).toBe(address === 0x10018ef78n ? base + 8n : base);
    // mov x9, x22 for the outline; mov x9, x19 for the fill
    expect(word(Number(entry - base))).toBe(address === 0x10018ef78n ? 0xaa1603e9 : 0xaa1303e9);
  }
});

test("the bridge calls Arc's helper, then dlsym with the helper's name", () => {
  expect(target(word(4), base + 4n)).toBe(base + 12n);
  expect(target(word(24), base + 24n)).toBe(0x1009a946cn);
  expect(target(word(40), base + 40n)).toBe(0x1035ad624n);
  const name = 36 + (word(36) >>> 5 & 0x7ffff) * 4;
  expect(bridge.subarray(name, name + symbol.length + 1)).toEqual(Buffer.from(`${symbol}\0`));
  expect(readFileSync(join(import.meta.dir, "../mods/local/CalendarColors.m"), "utf8")).toContain(`void *${symbol}(void *color, const uintptr_t *event)`);
});

test("a changed site is refused", () => {
  expect(() => patchLocalMode(Buffer.alloc(64))).toThrow();
});
