import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { documentsPatches, nativeBridge as bridge, nativeBridgeAddress as base, nativeSites } from "./documents-bridge";

const word = (index: number): number => bridge.readUInt32LE(index * 4);
const at = (index: number): bigint => base + BigInt(index * 4);
const target = (value: number, pc: bigint): bigint => pc + BigInt.asIntN(26, BigInt(value & 0x3ffffff)) * 4n;
const names = Object.keys(nativeSites) as (keyof typeof nativeSites)[];
const common = names.length * 2;

test("each of Arc's functions goes to its own entry, which names its place in ArcModNative", () => {
  names.forEach((name, i) => {
    const site = documentsPatches.find(({ address }) => address === nativeSites[name]);
    expect(target(site?.replacement.readUInt32LE(0) ?? 0, nativeSites[name])).toBe(at(i * 2));
    expect(word(i * 2)).toBe((0x52800000 | (i << 5) | 17) >>> 0);
    expect(target(word(i * 2 + 1), at(i * 2 + 1))).toBe(at(common));
  });
});

test("ArcModNative has as many functions", () => {
  const source = readFileSync(join(import.meta.dir, "../mods/local/Easels.m"), "utf8");
  const table = /ArcModNative\[\] = \{([^}]*)\}/.exec(source)?.[1] ?? "";
  expect(table.match(/\(const void \*\)/g)?.length).toBe(names.length);
});

test("it asks dlsym for the table, and gives every register back", () => {
  expect(target(word(common + 9), at(common + 9))).toBe(0x1035ad624n);
  const name = (common + 8) * 4 + ((word(common + 8) >>> 5) & 0x7ffff) * 4;
  expect(bridge.subarray(name, name + 13)).toEqual(Buffer.from("ArcModNative\0"));
  // Each pair that was stored is loaded again from the same place: the two instructions differ in one bit.
  for (const pair of [0, 1, 2, 3]) expect((word(common + 13 + pair) ^ word(common + 2 + pair)) >>> 0).toBe(0x00400000);
});

test("nothing reaches into the bridges of an earlier build, or into another patch", () => {
  expect(base + BigInt(bridge.length)).toBeLessThanOrEqual(0x104153940n);
  const sorted = [...documentsPatches].sort((a, b) => (a.address < b.address ? -1 : 1));
  sorted.forEach((patch, i) => {
    expect(patch.original.length).toBe(patch.replacement.length);
    const next = sorted[i + 1];
    if (next) expect(patch.address + BigInt(patch.original.length)).toBeLessThanOrEqual(next.address);
  });
});

test("where Arc asks who's signed in, nobody leads to the user's own notes and Easels", () => {
  // The address of the check, where it goes without a user in Arc, and where it goes here.
  const checks: readonly [string, bigint, bigint, bigint][] = [
    ["Send To's list of Easels", 0x1002dd11cn, 0x1002dd04cn, 0x1002dd0a8n],
    ["Delete Easel", 0x102e95084n, 0x102e950d8n, 0x102e95058n],
  ];
  const cbzTarget = (value: number, pc: bigint): bigint => pc + BigInt.asIntN(19, BigInt((value >>> 5) & 0x7ffff)) * 4n;
  for (const [name, address, before, after] of checks) {
    const patch = documentsPatches.find((p) => p.address === address);
    const [from, to] = [patch?.original.readUInt32LE(0) ?? 0, patch?.replacement.readUInt32LE(0) ?? 0];
    expect([name, cbzTarget(from, address), cbzTarget(to, address)]).toEqual([name, before, after]);
    expect((from ^ to) & 0xff00001f).toBe(0); // still the same check, of the same register
  }
  // These went on without what was asked for: a note opened as a web page, a capture on a new Easel, a note that couldn't be typed in.
  for (const [address, offset, to] of [[0x1029600b0n, 0, 0x10296056cn], [0x1003bb6d4n, 0, 0x1003bb774n], [0x101e83978n, 4, 0x101e83c60n]] as const) {
    const patch = documentsPatches.find((p) => p.address === address);
    expect(target(patch?.replacement.readUInt32LE(offset) ?? 0, address + BigInt(offset))).toBe(to);
  }
});

test("the gift link is the address that the share buttons have", () => {
  const swift = readFileSync(join(import.meta.dir, "../mods/local/LocalLibrary.swift"), "utf8"), shared = readFileSync(join(import.meta.dir, "../mods/local/GiftArc.m"), "utf8");
  const code = /GiftCode\(code: "([^"]+)"/.exec(swift)?.[1];
  expect(shared).toContain(`@"https://github.com/${code}"`);
});
