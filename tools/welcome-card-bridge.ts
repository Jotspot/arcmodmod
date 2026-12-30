// Arc 1.168.0: the member card on the last page of Arc's welcome, and the picture its save button makes. Arc makes both from the account's
// name and date, and there's no account. Each is a call to the function that makes the card's view; the call goes through this bridge, which
// first hands what's on the card to ArcModWelcomeCard (mods/local/MemberCard.m). Without that function, the card stays Arc's own.
import { branch } from "./shortcut-bridge";

const word = (value: number): Buffer => {
  const bytes = Buffer.alloc(4);
  bytes.writeUInt32LE(value >>> 0, 0);
  return bytes;
};

const makeCard = 0x1016de1e0n, dlsym = 0x1035ad624n;
export const welcomeCardBridgeAddress = 0x104153100n;
export const welcomeCardSymbol = "ArcModWelcomeCard";
/** The page's card, and the picture's, whose background has a copy of what's on the card at x21. */
export const welcomeCardSite = 0x10185838cn, welcomePictureSite = 0x101859394n;
const at = (index: number): bigint => welcomeCardBridgeAddress + BigInt(index * 4);
// The view's maker takes x0-x8 and one byte on the stack, so all of them are kept and the stack is back in place for it.
const code = [
  0xaa1503e9, branch(at(1), at(3)), // the picture: mov x9, x21
  0xaa1f03e9, //                       the page: mov x9, xzr
  0xa9ba7bfd, //                       stp x29, x30, [sp, #-96]!
  0xa90107e0, 0xa9020fe2, 0xa90317e4, 0xa9041fe6, 0xa90527e8, // stp x0-x9
  0x92800020, 0x100001c1, //           x0 = RTLD_DEFAULT (-2); adr x1, symbol (+56)
  branch(at(11), dlsym, true),
  0xb40000a0, 0xaa0003e8, //           cbz x0, +20; mov x8, x0
  0xf9400be0, 0xf9402fe1, 0xd63f0100, // ldr x0, [sp, #16]; ldr x1, [sp, #88]; blr x8
  0xa94107e0, 0xa9420fe2, 0xa94317e4, 0xa9441fe6, 0xf9402be8, // ldp x0-x7; ldr x8, [sp, #80]
  0xa8c67bfd, //                       ldp x29, x30, [sp], #96
  branch(at(23), makeCard),
];
export const welcomeCardBridge = Buffer.concat([...code.map(word), Buffer.from(`${welcomeCardSymbol}\0\0\0`, "ascii")]);

const call = (site: bigint, to: bigint) => ({ address: site, original: word(branch(site, makeCard, true)), replacement: word(branch(site, to, true)) });
export const welcomeCardPatches = [
  { address: welcomeCardBridgeAddress, original: Buffer.alloc(welcomeCardBridge.length), replacement: welcomeCardBridge },
  call(welcomeCardSite, at(2)),
  call(welcomePictureSite, at(0)),
];
