import { expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { boostsLoadBridge, boostsLoadBridgeAddress, boostsOwner, boostsOwnerBridge, boostsOwnerBridgeAddress, boostsPatches, boostsSaveBridge, boostsSaveBridgeAddress } from "./boosts-bridge";

const root = join(import.meta.dir, "..");
const target = (value: number, pc: bigint): bigint => pc + BigInt.asIntN(26, BigInt(value & 0x3ffffff)) * 4n;

test("the bridges name functions that Boosts.m has", () => {
  const source = readFileSync(join(root, "mods/local/Boosts.m"), "utf8");
  for (const [bridge, name] of [[boostsLoadBridge, "ArcModLoadBoosts"], [boostsSaveBridge, "ArcModSaveBoosts"]] as const) {
    expect(bridge.includes(`${name}\0`) || bridge.toString("latin1").endsWith(name)).toBe(true);
    expect(source).toContain(`void ${name}(void *store)`);
  }
});

test("each name ends, and no bridge runs into the next", () => {
  expect(boostsLoadBridge.at(-1)).toBe(0);
  expect(boostsSaveBridge.at(-1)).toBe(0);
  expect(boostsLoadBridgeAddress + BigInt(boostsLoadBridge.length)).toBeLessThanOrEqual(boostsSaveBridgeAddress);
  expect(boostsSaveBridgeAddress + BigInt(boostsSaveBridge.length)).toBeLessThanOrEqual(boostsOwnerBridgeAddress);
});

test("the owner is a short Swift string, and no account's ID", () => {
  const half = (from: number): bigint => [0, 1, 2, 3].reduce((all, i) => all | (BigInt((boostsOwnerBridge.readUInt32LE((from + i) * 4) >>> 5) & 0xffff) << BigInt(i * 16)), 0n);
  const bytes = Buffer.alloc(16);
  bytes.writeBigUInt64LE(half(0), 0);
  bytes.writeBigUInt64LE(half(4), 8);
  expect(bytes.subarray(0, boostsOwner.length).toString()).toBe(boostsOwner);
  expect(bytes[15]).toBe(0xe0 + boostsOwner.length);
});

test("changes and deletions go on to Arc's listeners by way of the bridge", () => {
  for (const site of [0x10117181cn, 0x101171aa8n]) {
    const patch = boostsPatches.find(({ address }) => address === site);
    expect(target(patch?.original.readUInt32LE(0) ?? 0, site)).toBe(0x101173bb4n);
    expect(target(patch?.replacement.readUInt32LE(0) ?? 0, site)).toBe(boostsSaveBridgeAddress);
  }
});

test("Boosts are written to a file and read back, and a damaged file isn't", () => {
  const folder = mkdtempSync(join(tmpdir(), "arcmod-boosts-"));
  try {
    const built = Bun.spawnSync(["swiftc", "-O", "-parse-as-library", "-emit-object", "-module-name", "BoostStore", join(root, "mods/local/BoostStore.swift"), "-o", join(folder, "store.o")]);
    expect(built.stderr.toString()).not.toContain("error:");
    const main = join(folder, "main.swift");
    Bun.spawnSync(["cp", join(root, "mods/local/BoostStore.test.swift"), main]);
    const linked = Bun.spawnSync(["swiftc", main, join(folder, "store.o"), "-o", join(folder, "store")]);
    expect(linked.stderr.toString()).not.toContain("error:");
    expect(Bun.spawnSync([join(folder, "store"), join(folder, "Boosts.json")]).stdout.toString()).toBe("store ok\n");
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
}, 60_000);

test("a damaged file is put aside, and nothing is saved over one that can't be opened", () => {
  const folder = mkdtempSync(join(tmpdir(), "arcmod-boosts-"));
  try {
    const program = join(folder, "boosts");
    const built = Bun.spawnSync(["clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-framework", "AppKit", join(root, "mods/local/Boosts.test.m"), "-o", program]);
    expect(built.stderr.toString()).toBe("");
    const ran = Bun.spawnSync([program, folder], { env: { ...process.env, HOME: folder, CFFIXED_USER_HOME: folder } });
    expect(ran.stdout.toString()).not.toContain("FAIL");
    expect(ran.exitCode).toBe(0);
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
}, 60_000);
