// Arc 1.168.0: Boosts on this Mac, without an account.
//
// Arc has two stores for Boosts: BoostsStorageFirebaseImpl, on its makers' servers, and BoostsStorageMemoryImpl, which forgets
// everything on quitting. The second is picked, and mods/local/Boosts.m keeps it in a file. BoostsClientImpl does nothing until it has
// the ID of a user, which marks whose Boosts are listed. It gets a name of our own, in that client alone: no session or account is made,
// and Arc's getters for them still say there's none.
import { branch } from "./shortcut-bridge";

type Patch = { readonly address: bigint; readonly original: Buffer; readonly replacement: Buffer };
const dlsym = 0x1035ad624n, swiftRelease = 0x1035aea40n, notifyListeners = 0x101173bb4n;
export const boostsOwner = "arcmod-local";

const words = (values: readonly number[]): Buffer => {
  const bytes = Buffer.alloc(values.length * 4);
  values.forEach((value, i) => bytes.writeUInt32LE(value >>> 0, i * 4));
  return bytes;
};
const text = (symbol: string): Buffer => {
  const bytes = Buffer.alloc(Math.ceil((symbol.length + 1) / 4) * 4);
  bytes.write(symbol, "ascii");
  return bytes;
};
const adr = (from: number, to: number, reg: number): number => {
  const delta = to - from;
  return (0x10000000 | ((delta & 3) << 29) | (((delta >> 2) & 0x7ffff) << 5) | reg) >>> 0;
};
/** movz and three movk: a 64-bit value into a register. */
const move = (value: bigint, reg: number): number[] =>
  [0, 1, 2, 3].map((half) => ((half === 0 ? 0xd2800000 : 0xf2800000) | (half << 21) | (Number((value >> BigInt(half * 16)) & 0xffffn) << 5) | reg) >>> 0);

// 1. The store has just been made: x25 is it, x20 its type, x8 what it can do (its witness table). Fill it, then go on as Arc does.
export const boostsLoadBridgeAddress = 0x104153a00n;
const loadSite = 0x101161698n, loadContinues = 0x101161728n;
const buildLoad = (): Buffer => {
  const base = boostsLoadBridgeAddress;
  const code = [
    0xa9be7bfd, 0x910003fd, // stp x29, x30, [sp, #-32]!; mov x29, sp
    0xf9000be8, //             str x8, [sp, #16]
    0x92800020, 0, //          x0 = RTLD_DEFAULT; x1 = the name
    branch(base + 20n, dlsym, true),
    0xb4000080, //             cbz x0, +16
    0xaa0003f0, 0xaa1903e0, 0xd63f0200, // mov x16, x0; mov x0, x25; blr x16
    0xf9400be8, //             ldr x8, [sp, #16]
    0xa8c27bfd, //             ldp x29, x30, [sp], #32
    branch(base + 48n, loadContinues),
  ];
  code[4] = adr(16, code.length * 4, 1);
  return Buffer.concat([words(code), text("ArcModLoadBoosts")]);
};
export const boostsLoadBridge = buildLoad();

// 2. The store has changed. Arc tells its listeners (x20 is the store, x0 and x1 the event) after a change or a deletion, and nobody after
//    making a new one, where the last call before returning releases a set (x27 is the store there). Each goes on as before, then saves.
export const boostsSaveBridgeAddress = 0x104153a80n;
const buildSave = (): Buffer => {
  const base = boostsSaveBridgeAddress;
  const code = [
    0xa9be7bfd, 0x910003fd, // changed: stp x29, x30, [sp, #-32]!; mov x29, sp
    0xf9000bf4, //            str x20, [sp, #16]
    branch(base + 12n, notifyListeners, true),
    0x14000005, //            b save
    0xa9be7bfd, 0x910003fd, // made:
    0xf9000bfb, //            str x27, [sp, #16]
    branch(base + 32n, swiftRelease, true),
    0x92800020, 0, //         save: x0 = RTLD_DEFAULT; x1 = the name
    branch(base + 44n, dlsym, true),
    0xb4000080, //            cbz x0, +16
    0xaa0003f0, 0xf9400be0, 0xd63f0200, // mov x16, x0; ldr x0, [sp, #16]; blr x16
    0xa8c27bfd, 0xd65f03c0, // ldp x29, x30, [sp], #32; ret
  ];
  code[10] = adr(40, code.length * 4, 1);
  return Buffer.concat([words(code), text("ArcModSaveBoosts")]);
};
export const boostsSaveBridge = buildSave();
const madeEntry = boostsSaveBridgeAddress + 20n;

// 3. BoostsClientImpl's init leaves the user's ID (+0xe8) empty. A Swift string this short is a value, with nothing to retain.
export const boostsOwnerBridgeAddress = 0x104153b00n;
const ownerSite = 0x101163b20n;
const small = Buffer.alloc(16);
small.write(boostsOwner, "ascii");
small[15] = 0xe0 | boostsOwner.length;
export const boostsOwnerBridge = words([
  ...move(small.readBigUInt64LE(0), 8), ...move(small.readBigUInt64LE(8), 9),
  0xa90ea668, // stp x8, x9, [x19, #0xe8]
  branch(boostsOwnerBridgeAddress + 36n, ownerSite + 4n),
]);

const jump = (from: bigint, to: bigint, link: boolean): Buffer => words([branch(from, to, link)]);
const call = (address: bigint, from: bigint, to: bigint): Patch => ({ address, original: jump(address, from, true), replacement: jump(address, to, true) });
export const boostsPatches: readonly Patch[] = [
  // The store that a test of Arc's would ask for: b.ne 0x10116169c -> nop
  { address: 0x101161648n, original: words([0x540002a1]), replacement: words([0xd503201f]) },
  { address: loadSite, original: jump(loadSite, loadContinues, false), replacement: jump(loadSite, boostsLoadBridgeAddress, false) },
  { address: boostsLoadBridgeAddress, original: Buffer.alloc(boostsLoadBridge.length), replacement: boostsLoadBridge },
  call(0x10117181cn, notifyListeners, boostsSaveBridgeAddress), // deleted
  call(0x101171aa8n, notifyListeners, boostsSaveBridgeAddress), // changed
  call(0x1011716ccn, swiftRelease, madeEntry),
  { address: boostsSaveBridgeAddress, original: Buffer.alloc(boostsSaveBridge.length), replacement: boostsSaveBridge },
  // stp xzr, xzr, [x19, #0xe8]
  { address: ownerSite, original: words([0xa90efe7f]), replacement: jump(ownerSite, boostsOwnerBridgeAddress, false) },
  { address: boostsOwnerBridgeAddress, original: Buffer.alloc(boostsOwnerBridge.length), replacement: boostsOwnerBridge },
  // updateCurrentUser(nil), which Arc sends on opening without an account, would take the ID away again: cbz x3 to the return
  { address: 0x10116004cn, original: words([0xb40001e3]), replacement: words([0xb40002e3]) },
];
