// Arc 1.168.0: "See What's New" on the "Update Complete!" card, and Arc's other two ways to its release notes, open Arc Mod Mod's releases on
// GitHub instead of arc.net/release-notes. mods/local/UpdateCard.m decides when the card shows. A long Swift string is a pointer and a length.
import { adrp } from "./shortcut-bridge";

type Patch = { readonly address: bigint; readonly original: Buffer; readonly replacement: Buffer };
const words = (values: readonly number[]): Buffer => {
  const bytes = Buffer.alloc(values.length * 4);
  values.forEach((value, i) => bytes.writeUInt32LE(value >>> 0, i * 4));
  return bytes;
};
const add = (value: bigint, reg: number): number => (0x91000000 | (Number(value & 0xfffn) << 10) | (reg << 5) | reg) >>> 0;
const length = (count: number): number => (0xd2800000 | (count << 5)) >>> 0; // movz x0

export const releaseNotes = "https://github.com/Jotspot/arcmodmod/releases";
export const arcNotesAt = 0x1039377a0n, ourNotesAt = 0x104153580n;
/** Where the address is loaded, and how many bytes later its length is. */
export const notesSites: readonly (readonly [bigint, bigint])[] = [
  [0x102e56c48n, 0x18n], // the card
  [0x102539adcn, 0x14n], [0x102567ed4n, 0x14n],
];
const text = Buffer.alloc(0x40);
text.write(releaseNotes, "ascii");

export const updateCardPatches: readonly Patch[] = [
  { address: ourNotesAt, original: Buffer.alloc(text.length), replacement: text },
  ...notesSites.flatMap(([address, later]): Patch[] => [
    { address, original: words([adrp(address, arcNotesAt & ~0xfffn, 8), add(arcNotesAt, 8)]), replacement: words([adrp(address, ourNotesAt & ~0xfffn, 8), add(ourNotesAt, 8)]) },
    { address: address + later, original: words([length(29)]), replacement: words([length(releaseNotes.length)]) },
  ]),
];
