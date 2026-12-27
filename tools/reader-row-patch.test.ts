import { expect, test } from "bun:test";
import { patches } from "./patch-local-mode";
import { readerRowBridge, readerRowBridgeAddress, readerRowPatches, smallString } from "./reader-row-patch";

const word = (offset: number): number => readerRowBridge.readUInt32LE(offset);
/** Where a b or bl at this address goes. */
const target = (instruction: number, address: bigint): bigint => {
  expect([0b000101, 0b100101]).toContain(instruction >>> 26);
  return address + BigInt(((instruction & 0x3ffffff) << 6) >> 4);
};

test("each site goes to its part of the bridge", () => {
  const [name, icon, state] = readerRowPatches.slice(1).map((patch) => target(patch.replacement.readUInt32LE(0), patch.address));
  expect(name).toBe(readerRowBridgeAddress);
  for (const at of [name, icon, state]) expect(at! >= readerRowBridgeAddress && at! < readerRowBridgeAddress + BigInt(readerRowBridge.length)).toBe(true);
  // The icon's starts by reading the kind, the state's by comparing it.
  expect(word(Number(icon! - readerRowBridgeAddress))).toBe(0xf940000b);
  expect(word(Number(state! - readerRowBridgeAddress))).toBe(0xf100641f);
});

test("other kinds of setting go Arc's way", () => {
  const leaves: bigint[] = [];
  for (let at = 0; at < readerRowBridge.length; at += 4) if (word(at) >>> 26 === 0b000101) leaves.push(target(word(at), readerRowBridgeAddress + BigInt(at)));
  expect(leaves).toEqual([0x10055b578n, 0x101384e94n, 0x101371ae4n, 0x101371b3cn, 0x101371ee8n]);
});

test("words are Swift's small strings", () => {
  expect(smallString("Reader")).toEqual([0x726564616552n, 0xe600000000000000n]);
  expect(smallString("doc.text.fill")[1] >> 56n).toBe(0xedn);
  expect(() => smallString("sixteen letters!")).toThrow();
});

test("nothing else is patched there", () => {
  const ours = new Set(readerRowPatches.map((patch) => patch.address));
  for (const own of readerRowPatches)
    for (const other of patches) {
      if (ours.has(other.address)) continue;
      expect(other.address + BigInt(other.replacement.length) <= own.address || other.address >= own.address + BigInt(own.replacement.length)).toBe(true);
    }
});
