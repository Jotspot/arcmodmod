import { expect, test } from "bun:test";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { instantOpenRowBridge as bridge, instantOpenRowBridgeAddress as base, instantOpenRowOriginal as original,
  instantOpenRowReplacement as replacement, instantOpenRowSite as site, instantOpenRowSymbol as symbol, patchLocalMode } from "./patch-local-mode";

const signed = (value: number, bits: number): bigint => BigInt(value >= 2 ** (bits - 1) ? value - 2 ** bits : value);
const target = (word: number, pc: bigint): bigint => pc + signed(word & 0x3ffffff, 26) * 4n;
const shown = site + 4n, omitted = 0x102b1b3a8n;

// Execute the bridge's control flow with deliberately clobbered C return registers. No Arc code is run.
const route = (nativeOn: boolean, helperPresent: boolean, answer: number): { pc: bigint; calls: number } => {
  let pc = base, x0 = 0n, calls = 0;
  for (let steps = 0; steps < 16 && pc >= base && pc < base + 40n; steps++) {
    const word = bridge.readUInt32LE(Number(pc - base));
    const next = pc + 4n;
    if (word >>> 26 === 5) { pc = target(word, pc); continue; }
    if (word >>> 26 === 0x25) {
      expect(target(word, pc)).toBe(0x1035ad624n);
      expect(x0).toBe(-2n);
      x0 = helperPresent ? 0x12340000n : 0n;
    } else if (word === 0xd63f0000) {
      expect(x0).toBe(0x12340000n);
      calls++;
      x0 = BigInt(answer);
    } else if (word === 0x92800020) x0 = -2n;
    else if ((word & 0x9f00001f) === 0x10000001) {
      const offset = ((word >>> 5 & 0x7ffff) << 2) | (word >>> 29 & 3);
      expect(pc + signed(offset, 21)).toBe(base + 40n);
    } else if (word >>> 24 === 0xb4) {
      if (!x0) { pc += signed(word >>> 5 & 0x7ffff, 19) * 4n; continue; }
    } else if (word >>> 24 === 0x36 || word >>> 24 === 0x37) {
      const register = word & 31;
      const bit = Number((register === 26 ? BigInt(nativeOn) : x0) & 1n);
      if (bit === (word >>> 24 & 1)) { pc += signed(word >>> 5 & 0x3fff, 14) * 4n; continue; }
    } else throw new Error(`unexpected bridge instruction ${word.toString(16)}`);
    pc = next;
  }
  return { pc, calls };
};

test("native off, missing helper, and live on/off settings take the native continuations", () => {
  expect(route(false, true, 1)).toEqual({ pc: omitted, calls: 0 });
  expect(route(true, false, 0)).toEqual({ pc: shown, calls: 0 });
  expect(route(true, true, 1)).toEqual({ pc: shown, calls: 1 });
  expect(route(true, true, 0)).toEqual({ pc: omitted, calls: 1 });
  expect(route(true, true, 0x100)).toEqual({ pc: omitted, calls: 1 });
  expect(route(true, true, 1)).toEqual({ pc: shown, calls: 1 });
  expect(target(replacement.readUInt32LE(0), site)).toBe(base);
  expect(replacement.subarray(4)).toEqual(original.subarray(4));
});

test("the runtime checks exactly the emitted patch and bridge", () => {
  const source = readFileSync(join(import.meta.dir, "../mods/local/InstantOpenRow.m"), "utf8");
  const words = (text: string): Buffer => {
    const values = [...text.matchAll(/0x([0-9a-f]+)/g)].map((match) => Number.parseInt(match[1]!, 16));
    const bytes = Buffer.alloc(values.length * 4);
    values.forEach((value, i) => bytes.writeUInt32LE(value, i * 4));
    return bytes;
  };
  expect(words(source.match(/site\[\] = \{([^}]+)\}/)![1]!)).toEqual(replacement);
  expect(words(source.match(/bridge = \{\s*\{([^}]+)\}/)![1]!)).toEqual(bridge.subarray(0, 40));
  expect(bridge.subarray(40, 40 + symbol.length + 1)).toEqual(Buffer.from(`${symbol}\0`));
  expect(source).toContain(`"${symbol}"`);
});

const arc = join(import.meta.dir, "../bin/Arc.arm64");
test.skipIf(!existsSync(arc))("the real image accepts the fingerprints, is idempotent, and rejects changed site or padding", () => {
  const image = readFileSync(arc);
  const offset = Number(site - 0x100000000n), padding = Number(base - 0x100000000n);
  expect(image.subarray(offset, offset + original.length)).toEqual(original);
  expect(image.subarray(padding, padding + bridge.length)).toEqual(Buffer.alloc(bridge.length));
  const patched = patchLocalMode(image);
  expect(patched.subarray(offset, offset + replacement.length)).toEqual(replacement);
  expect(patched.subarray(padding, padding + bridge.length)).toEqual(bridge);
  expect(patchLocalMode(patched)).toEqual(patched);
  for (const at of [offset, padding]) {
    const changed = Buffer.from(image);
    changed[at] = changed[at]! ^ 1;
    expect(() => patchLocalMode(changed)).toThrow("fingerprint mismatch");
    expect(changed[at]).toBe(image[at]! ^ 1);
  }
  // Both sides of the new site remain native, including the one-candidate and empty-array construction.
  expect(patched.subarray(offset + 4, 0x2b1b468)).toEqual(image.subarray(offset + 4, 0x2b1b468));
});
