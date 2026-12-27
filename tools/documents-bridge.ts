// Arc 1.168.0: notes and Easels on this Mac, without an account, in Arc's own window, sidebar and Library.
//
// Arc makes both only for a signed-in user, and keeps them on its makers' servers. No user is made up here: each place that asks for one is told
// not to at that place alone, and Arc's getters still say there's none. A note is then kept in the file that Arc always wrote beside its server's
// copy. An Easel is Arc's own in-memory store, filled from a file by mods/local/EaselStore.swift. notes/notes.md and notes/easels.md have the details.
import { adrp, branch } from "./shortcut-bridge";

type Patch = { readonly address: bigint; readonly original: Buffer; readonly replacement: Buffer; readonly earlier?: readonly Buffer[] };
const dlsym = 0x1035ad624n;
const nop = 0xd503201f;
const words = (values: readonly number[]): Buffer => {
  const bytes = Buffer.alloc(values.length * 4);
  values.forEach((value, i) => bytes.writeUInt32LE(value >>> 0, i * 4));
  return bytes;
};
const add = (value: bigint, reg: number): number => (0x91000000 | (Number(value & 0xfffn) << 10) | (reg << 5) | reg) >>> 0;
const move = (value: bigint, reg: number): number[] =>
  [0, 1, 2, 3].map((half) => ((half === 0 ? 0xd2800000 : 0xf2800000) | (half << 21) | (Number((value >> BigInt(half * 16)) & 0xffffn) << 5) | reg) >>> 0);

// Where Arc's code goes to ArcMod's: one entry for each of these, in the order of ArcModNative in mods/local/Easels.m. All of them replace a
// function that would ask a server, at its first instruction, except the participant and the Easel's actions, which are one call each.
export const nativeSites = {
  getEasel: 0x1018f8c38n,
  ensureEaselCreated: 0x1018f8d08n,
  addImage: 0x1018f8ec0n,
  setShareStatus: 0x1018f92d8n,
  createEasel: 0x1018f95d8n,
  contentDidUnsubscribe: 0x1018f9ae4n,
  deleteEasel: 0x1018f9be8n,
  capture: 0x101c64f6cn, // of the in-memory store, where Arc says "not implemented"
  participant: 0x1003bf924n,
  libraryNotes: 0x10261b86cn,
  libraryEasels: 0x10261e0b8n,
  giftCode: 0x102d6114cn, // async: Swift's context stays in x22, which the bridge leaves alone
  easelActions: 0x101e8fb18n, // one call: what an Easel tells its tab, such as its title
} as const;
const firstWords: Record<keyof typeof nativeSites, number> = {
  getEasel: 0xd10143ff, ensureEaselCreated: 0xa9ba6ffc, addImage: 0xa9ba6ffc, setShareStatus: 0xa9ba6ffc, createEasel: 0xa9ba6ffc, contentDidUnsubscribe: 0xa9bb67fa,
  deleteEasel: 0xa9ba6ffc, capture: 0xd10083ff, participant: branch(0x1003bf924n, 0x1018fb888n, true), libraryNotes: 0xa9ba6ffc, libraryEasels: 0xaa1403e0, giftCode: 0xf901a2c0, easelActions: 0xd63f0100,
};
export const nativeBridgeAddress = 0x104153780n;
const names = Object.keys(nativeSites) as (keyof typeof nativeSites)[];
const buildNative = (): Buffer => {
  const at = (index: number): bigint => nativeBridgeAddress + BigInt(index * 4);
  const common = names.length * 2;
  const code = [
    ...names.flatMap((_, i) => [(0x52800000 | (i << 5) | 17) >>> 0, branch(at(i * 2 + 1), at(common))]), // mov w17, #i; b common
    0xa9b97bfd, 0x910003fd, // common: stp x29, x30, [sp, #-112]!; mov x29, sp
    0xa90107e0, 0xa9020fe2, 0xa90317e4, 0xa9041fe6, 0xa90547e8, // stp x0, x1 ... x6, x7; stp x8, x17
    0x92800020, 0, //           x0 = RTLD_DEFAULT; x1 = the name
    branch(at(common + 9), dlsym, true),
    0xb4000160, //              cbz x0, the end
    0xf9402ff1, 0xf8717810, //  ldr x17, [sp, #88]; ldr x16, [x0, x17, lsl #3]
    0xa94107e0, 0xa9420fe2, 0xa94317e4, 0xa9441fe6, 0xf9402be8, // and back
    0xa8c77bfd, 0xd61f0200, //  ldp x29, x30, [sp], #112; br x16
    nop, 0xd4200020, //         the end: brk #1, as an Arc without ArcMod's code would be a broken copy
  ];
  const name = code.length - (common + 8);
  code[common + 8] = (0x10000000 | (name << 5) | 1) >>> 0;
  const text = Buffer.alloc(16);
  text.write("ArcModNative", "ascii");
  return Buffer.concat([words(code), text]);
};
export const nativeBridge = buildNative();
const entry = (name: keyof typeof nativeSites): bigint => nativeBridgeAddress + BigInt(names.indexOf(name) * 8);

const small = Buffer.alloc(16);
small.write("arcmod-local", "ascii");
small[15] = 0xe0 | 12;
const stp = (first: number, second: number, base: number): number => (0xa9000000 | (second << 10) | (base << 5) | first) >>> 0;
const put = (address: bigint, original: readonly number[], replacement: readonly number[]): Patch => ({ address, original: words(original), replacement: words(replacement) });
const destroy = (address: bigint): Patch => put(address, [branch(address, 0x100008314n, true)], [nop]);
const documentOf: readonly (readonly [bigint, number, number])[] = [
  [0x1000dbb00n, 23, 24], [0x10289b954n, 20, 9], [0x10289b9ccn, 20, 9], [0x10289ba5cn, 20, 9], [0x102981944n, 20, 9], [0x102982e70n, 20, 9],
];
const memoryTable = 0x10428e3c0n, serverTable = 0x104285200n;

// Arc's "Share Arc with a friend" sheet, with a link that needs no code from its makers. A long Swift string is a pointer and a length.
const giftLink = "https://github.com/", giftWords = "Here’s a link to download Arc Mod Mod, the browser I was telling you about!\n\n";
const giftTexts = 0x104153600n, giftWordsAt = giftTexts + 0x20n;
const giftBytes = Buffer.alloc(0x80);
giftBytes.write(giftLink, 0, "utf8");
giftBytes.write(giftWords, 0x20, "utf8");
const giftPatches: readonly Patch[] = [
  { address: giftTexts, original: Buffer.alloc(giftBytes.length), replacement: giftBytes },
  put(0x102d6b5ccn, [adrp(0x102d6b5ccn, 0x103951000n, 8), add(0x103951fe0n, 8)], [adrp(0x102d6b5ccn, giftTexts, 8), add(giftTexts, 8)]),
  put(0x102d6b5dcn, [0x91000ac9], [0x910002c9]), // add x9, x22, #2 -> #0: 19 letters, not 21
  put(0x102d6a704n, [adrp(0x102d6a704n, 0x103a01000n, 8), add(0x103a01bd0n, 8)], [adrp(0x102d6a704n, giftWordsAt, 8), add(giftWordsAt, 8)]),
  put(0x102d6a718n, [0xd28008e0], [(0xd2800000 | (Buffer.byteLength(giftWords) << 5)) >>> 0]), // its length, 71 bytes before
  // The words for someone whose icons are unlocked, as all are here. The others promise them for friends who join.
  put(0x102d68764n, [0x54000421], [nop]),
];

// A copy built on this Mac before these patches had jumps here, to bridges at 0x104153b80 and 0x104153940. They're taken out; the bridges are left, unused.
const restored = (address: bigint, bridge: bigint): Patch => ({ ...put(address, [0xa9ba6ffc], [0xa9ba6ffc]), earlier: [words([branch(address, bridge)])] });

export const documentsPatches: readonly Patch[] = [
  ...giftPatches,
  restored(0x1003be1ccn, 0x104153b80n), restored(0x1003bea50n, 0x104153940n),
  // New Note (0x1003c03c0): the user is asked for once, and only its ID is used, as the note's creator. It gets the words that Boosts have.
  put(0x1003c092cn, [branch(0x1003c092cn, 0x100008168n, true), 0xd2800000, branch(0x1003c0934n, 0x100c194e4n, true), 0xaa0003f5, 0xf85f8008, 0xf9401917, 0xaa1b03e0, 0x52800021, 0xaa1503e2, 0xd63f02e0], [
    ...move(small.readBigUInt64LE(0), 8), ...move(small.readBigUInt64LE(8), 9), stp(8, 9, 25), branch(0x1003c0950n, 0x1003c0adcn)]),
  // The editor's "viewer" may be nobody.
  put(0x1003c1094n, [branch(0x1003c1094n, 0x10000828cn, true)], [nop]),
  put(0x1003c10a4n, [0x52800001], [0x52800021]),
  destroy(0x1003c173cn), destroy(0x1003c1adcn),
  // Its client asks Firebase for the server's database, which raises when that was never started: without an account, nothing starts it. It gets
  // none (blr x27 -> mov x0, #0): the three below are all that used it.
  put(0x101e74f60n, [0xd63f0360], [0xd2800000]),
  // Notes are written, deleted and read in the folder on this Mac alone: Arc did that and asked its server, and waited for both.
  put(0x101e667a8n, [0xf9400e94, 0xaa1903e0, 0xaa1c03e1], [0x52800028, 0xf9000b08, branch(0x101e667b0n, 0x101e667fcn)]),
  put(0x101e6681cn, [0xaa1403e0], [branch(0x101e6681cn, 0x101e66850n)]),
  put(0x101e66b4cn, [0xf9400f33, adrp(0x101e66b50n, 0x1042a75b8n, 0), add(0x1042a75b8n, 0), 0x52800501], [0x52800028, 0xf9000b48, 0xf85083b6, branch(0x101e66b58n, 0x101e66bb4n)]),
  put(0x101e66124n, [0xf81783a0, 0xaa1603e0], [0xaa0003f9, branch(0x101e66128n, 0x101e66358n)]),
  // The sidebar's menu (0x102e940f0) has "Delete Easel" on for the viewer's own Easels only. With no viewer it was off for all of them.
  put(0x102e95084n, [0xb40002b4], [0xb4fffeb4]), // cbz x20, not the viewer's -> cbz x20, the next one
  // Sending a capture to an Easel that exists (0x1003ba97c) asked who's signed in, to write who added it, and made a new Easel when nobody was. It
  // keeps the one that was picked, with the same participant as a new one gets, and leaves out what copies and frees the user.
  put(0x1003bb6d4n, [0x54000421], [branch(0x1003bb6d4n, 0x1003bb774n)]),
  put(0x1003bb788n, [branch(0x1003bb788n, 0x100008314n, true)], [nop]),
  put(0x1003bb79cn, [branch(0x1003bb79cn, 0x1000082d0n, true)], [nop]),
  put(0x1003bb814n, [branch(0x1003bb814n, 0x1018fb888n, true)], [branch(0x1003bb814n, entry("participant"), true)]),
  put(0x1003bbe04n, [branch(0x1003bbe04n, 0x100008314n, true)], [nop]),
  put(0x1003bcb20n, [branch(0x1003bcb20n, 0x100008314n, true)], [nop]),
  // "Send To", beside a capture (0x1002dcfa4), lists the viewer's own Easels and those anyone may edit. With no viewer it listed none; every Easel here is the user's.
  put(0x1002dd11cn, [0xb4fff981], [0xb4fffc61]), // cbz x1, the next one -> cbz x1, keep it
  // The Library's preview of a note (0x10295fcdc) went to its old web address, arc.net/p/..., when nobody was signed in. It gets the note, with no viewer.
  put(0x1029600b0n, [0x54002421], [branch(0x1029600b0n, 0x10296056cn)]),
  put(0x1029605ccn, [branch(0x1029605ccn, 0x10000828cn, true)], [nop]),
  put(0x1029605d8n, [0x52800001], [0x52800021]),
  put(0x1029606c4n, [branch(0x1029606c4n, 0x100008314n, true)], [nop]),
  // "Is it the viewer's own?" decides whether a note can be typed in, and is saved. With nobody signed in, every note here is this Mac's own: where
  // there's no viewer, it goes to the end with yes (mov w8, #1).
  put(0x101e83978n, [0xd280001c, 0xd280001b], [0x52800028, branch(0x101e8397cn, 0x101e83c60n)]),

  // New Easel (0x1003bea50): an empty one never used the user it asked for.
  put(0x1003bf008n, [branch(0x1003bf008n, 0x100008168n, true), 0xd2800000], [0xaa1803fa, branch(0x1003bf00cn, 0x1003bf1f8n)]),
  destroy(0x1003c014cn), destroy(0x1003c0314n),
  // The window's editor gets the table of functions of the store in memory, in place of the server's.
  put(0x100418544n, [adrp(0x100418544n, serverTable, 1), add(serverTable, 1)], [adrp(0x100418544n, memoryTable, 1), add(memoryTable, 1)]),
  // The Easel's tab (Easel/EaselReducer.swift) calls the server's class by its places in that class, which the store in memory doesn't have. It gets
  // that store's own document (0x101c64308) for its maker and whether it's shared, and ArcMod's stream of what the Easel does, for its title.
  put(0x101e8fa9cn, [0xf94002a8], [adrp(0x101e8fa9cn, 0x101c64000n, 9)]),
  put(0x101e8faa4n, [0xf9419509], [add(0x101c64308n, 9)]),
  put(0x101e8fb10n, [0xf94002a8, 0xf9416d08], [nop, 0xaa1503e0]), // mov x0, x21: the store. The call after it is easelActions
  // The same for the sidebar's row, the tab's share settings and its menus: ldr x8, [the store]; ldr x9, [x8, #0x328].
  ...documentOf.map(([address, from, to]) => put(address, [(0xf9400008 | (from << 5)) >>> 0, (0xf9419500 | to) >>> 0], [adrp(address, 0x101c64000n, to), add(0x101c64308n, to)])),
  ...names.map((name) => put(nativeSites[name], [firstWords[name]], [branch(nativeSites[name], entry(name), name === "participant" || name === "easelActions")])),
  { address: nativeBridgeAddress, original: Buffer.alloc(nativeBridge.length), replacement: nativeBridge },
];
