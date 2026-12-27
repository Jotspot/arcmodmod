import { expect, test } from "bun:test";
import { notesSites, ourNotesAt, releaseNotes, updateCardPatches } from "./update-card-patch";

// The bytes read from Arc 1.168.0 at the three places.
const arc: Record<string, readonly number[]> = {
  "102e56c48": [0xb0005708, 0x911e8108], "102539adc": [0xd0009fe8, 0x911e8108], "102567ed4": [0x90009e88, 0x911e8108],
};
test("release notes open on GitHub", () => {
  const at = (address: bigint) => updateCardPatches.find((patch) => patch.address === address)!;
  for (const [address, later] of notesSites) {
    const { original, replacement } = at(address);
    expect([original.readUInt32LE(0), original.readUInt32LE(4)]).toEqual([...arc[address.toString(16)]!]);
    const word = replacement.readUInt32LE(0), pages = BigInt.asIntN(21, BigInt((((word >>> 5) & 0x7ffff) << 2) | ((word >>> 29) & 3)));
    expect((address & ~0xfffn) + pages * 0x1000n + BigInt((replacement.readUInt32LE(4) >>> 10) & 0xfff)).toBe(ourNotesAt);
    expect(at(address + later).original.readUInt32LE(0)).toBe(0xd28003a0);
    expect((at(address + later).replacement.readUInt32LE(0) >>> 5) & 0xffff).toBe(releaseNotes.length);
  }
  expect(at(ourNotesAt).replacement.toString("ascii").replace(/\0+$/, "")).toBe(releaseNotes);
});
