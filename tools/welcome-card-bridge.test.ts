import { expect, test } from "bun:test";
import { welcomeCardBridge, welcomeCardBridgeAddress, welcomeCardPatches, welcomeCardSite, welcomeCardSymbol, welcomePictureSite } from "./welcome-card-bridge";

const target = (bytes: Buffer, address: bigint): bigint => address + BigInt(((bytes.readUInt32LE(0) & 0x3ffffff) << 6) >> 4);

test("both calls for a card go through the bridge, and on to Arc's own code", () => {
  for (const [site, start] of [[welcomeCardSite, 8n], [welcomePictureSite, 0n]] as const) {
    const patch = welcomeCardPatches.find(({ address }) => address === site)!;
    expect(target(patch.original, site)).toBe(0x1016de1e0n);
    expect(target(patch.replacement, site)).toBe(welcomeCardBridgeAddress + start);
  }
  expect(target(welcomeCardBridge.subarray(92), welcomeCardBridgeAddress + 92n)).toBe(0x1016de1e0n);
});

test("it asks dlsym for the dylib's function by name", () => {
  expect(target(welcomeCardBridge.subarray(44), welcomeCardBridgeAddress + 44n)).toBe(0x1035ad624n);
  const adr = welcomeCardBridge.readUInt32LE(40), name = 40 + ((adr >>> 5) & 0x7ffff) * 4;
  expect(welcomeCardBridge.subarray(name, name + welcomeCardSymbol.length + 1).toString("ascii")).toBe(`${welcomeCardSymbol}\0`);
});
