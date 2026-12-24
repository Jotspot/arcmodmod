import { branch } from "./shortcut-bridge";

// Arc.EventView takes one color for every event from the theme (helper 0x1009a946c: four doubles in, an NSColor the caller owns out), for its fill
// (0x10018fb1c hovered, 0x10018fb88 not) and its outline (0x10018ef78). These go through a bridge that asks mods/local/CalendarColors.m for the
// event's own color. The view, which starts with the event, is in x19 for the fill and in x22 for the outline. Without the helper, Arc's color stays.
const themeColor = 0x1009a946cn, dlsym = 0x1035ad624n;
export const calendarColorBridgeAddress = 0x104153f00n, calendarColorSymbol = "ArcModCalendarEventColor";
const words = [
  0xaa1303e9, 0x14000002, // fill: mov x9, x19; skip the next
  0xaa1603e9, // outline: mov x9, x22
  0xa9be7bfd, 0x910003fd, // stp x29, x30, [sp, #-32]!; mov x29, sp
  0xf9000be9, // str x9, [sp, #16]
  branch(calendarColorBridgeAddress + 24n, themeColor, true),
  0xf9000fe0, // str x0, [sp, #24]
  0x92800020, 0x10000121, // x0 = RTLD_DEFAULT; adr x1, symbol (+36)
  branch(calendarColorBridgeAddress + 40n, dlsym, true),
  0xaa0003f0, // mov x16, x0
  0xa94103e1, // ldp x1, x0, [sp, #16]: the event and Arc's color
  0xb4000050, 0xd63f0200, // if found, blr x16
  0xa8c27bfd, 0xd65f03c0, // ldp x29, x30, [sp], #32; ret
  0xd503201f, // nop
];
export const calendarColorBridge = Buffer.alloc(100);
words.forEach((word, i) => calendarColorBridge.writeUInt32LE(word, i * 4));
calendarColorBridge.write(calendarColorSymbol, words.length * 4, "ascii");

const call = (address: bigint, target: bigint): Buffer => {
  const bytes = Buffer.alloc(4);
  bytes.writeUInt32LE(branch(address, target, true), 0);
  return bytes;
};
export const calendarColorSites = [
  { address: 0x10018fb1cn, entry: 0n },
  { address: 0x10018fb88n, entry: 0n },
  { address: 0x10018ef78n, entry: 8n },
].map(({ address, entry }) => ({ address, original: call(address, themeColor), replacement: call(address, calendarColorBridgeAddress + entry) }));
