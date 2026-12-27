// Arc 1.168.0: the reader's row under "Settings" in the site settings menu. mods/local/Reader.m adds a setting of a kind that no site on a Mac asks for (25, hand tracking)
// to Arc's list, and Arc draws it as one of its own rows. Three small bridges give that kind alone a name, an icon and a state; every other row takes Arc's own way.
import { branch } from "./shortcut-bridge";

type Patch = { readonly address: bigint; readonly original: Buffer; readonly replacement: Buffer };
const words = (values: readonly number[]): Buffer => {
  const bytes = Buffer.alloc(values.length * 4);
  values.forEach((value, i) => bytes.writeUInt32LE(value >>> 0, i * 4));
  return bytes;
};
const move = (value: bigint, reg: number): number[] =>
  [0, 1, 2, 3].map((half) => ((half === 0 ? 0xd2800000 : 0xf2800000) | (half << 21) | (Number((value >> BigInt(half * 16)) & 0xffffn) << 5) | reg) >>> 0);
/** A Swift string of up to 15 letters is kept in two registers: the letters, and their count in the last byte. */
export const smallString = (text: string): readonly [bigint, bigint] => {
  const bytes = Buffer.alloc(16);
  if (!/^[\x20-\x7e]{1,15}$/.test(text)) throw new Error("not a small string");
  bytes.write(text, "ascii");
  bytes[15] = 0xe0 | text.length;
  return [bytes.readBigUInt64LE(0), bytes.readBigUInt64LE(8)];
};

export const readerRowKind = 25;
export const readerRowBridgeAddress = 0x104153400n;
const isKind = (reg: number): number => (0xf100001f | (readerRowKind << 10) | (reg << 5)) >>> 0; // cmp reg, #25
const [name, nameEnd] = smallString("Reader"), [icon, iconEnd] = smallString("doc.text.fill"), [none, noneEnd] = smallString("No article");

// The name: called in place of the function that names a kind of setting (x0), and returns a string as it does.
const nameSite = 0x10055d2ecn, arcName = 0x10055b578n, nameAt = readerRowBridgeAddress;
const nameWords = [
  isKind(0), 0x54000040, //                      b.eq +8
  branch(nameAt + 8n, arcName),
  ...move(name, 0), ...move(nameEnd, 1), 0xd65f03c0, // ret
];
// The icon: x0 is still the setting's address, whose first word is its kind. x19 and x20 hold the symbol's name, a gear for every setting of a site.
const iconSite = 0x101384e90n, iconAt = nameAt + BigInt(nameWords.length * 4);
const iconWords = [
  0xf940000b, isKind(11), 0x54000121, //         ldr x11, [x0]; b.ne +36
  ...move(icon, 20), ...move(iconEnd, 19),
  0xd2800016, branch(iconAt + 48n, iconSite + 4n), // mov x22, #0, which was here
];
// The line under it: x0 is the kind and x1 the setting. Developer Mode's own "On" and "Off", which go by the first bit of w19, or the words for a page without an article.
const stateSite = 0x101371ae0n, stateAt = iconAt + BigInt(iconWords.length * 4);
const stateWords = [
  isKind(0), 0x54000060, //                      b.eq +12
  0xd2800873, branch(stateAt + 12n, stateSite + 4n), // mov x19, #0x43, which was here
  0xf1000c3f, 0x54000080, //                     cmp x1, #3; b.eq +16
  0xf100043f, 0x1a9f17f3, //                     cmp x1, #1; cset w19, eq
  branch(stateAt + 32n, 0x101371b3cn),
  ...move(none, 0), ...move(noneEnd, 1),
  branch(stateAt + 68n, 0x101371ee8n), //        the function's end, with a string in x0 and x1
];
export const readerRowBridge = words([...nameWords, ...iconWords, ...stateWords]);

export const readerRowPatches: readonly Patch[] = [
  { address: readerRowBridgeAddress, original: Buffer.alloc(readerRowBridge.length), replacement: readerRowBridge },
  { address: nameSite, original: words([branch(nameSite, arcName, true)]), replacement: words([branch(nameSite, nameAt, true)]) },
  { address: iconSite, original: words([0xd2800016]), replacement: words([branch(iconSite, iconAt)]) },
  { address: stateSite, original: words([0xd2800873]), replacement: words([branch(stateSite, stateAt)]) },
];
