# Notes

Arc's own notes, in Arc's own window, sidebar and Library, kept on this Mac. No account is involved and none is made up.

- **Where they are:** `~/Library/Application Support/ArcMod/StorableARCDocuments`, a file for each. Arc always wrote these beside its server's copy.
- **What was in the way:** making one asked for the signed-in user, saving and reading went to the server as well, and the Library asked only the
  server. `tools/documents-bridge.ts` changes each of those places, and nothing global: Arc still knows that nobody is signed in. A new note's
  creator is the word `arcmod-local`.
- **Firebase:** Arc's client for notes asked for the server's database when it was made, which raises when Firebase was never started. It gets none
  (0x101e74f60), as nothing uses it any more.
- **The Library:** 0x10261b86c (notes) and 0x10261e0b8 (Easels) answer from `mods/local/LocalLibrary.swift`, which reads the folders again when a file in them changes.
- **The bridge:** `ArcModNative` in `Easels.m` is a table of our functions, and `nativeSites` in `documents-bridge.ts` the places that go to them, in the same order.
- **ArcMod's earlier page** for notes is gone. Notes made there (`ArcMod Notes`) are copied to Arc's folder once, and the originals kept in
  `ArcMod Notes/Moved`. The hook for New Note was on Arc's "saying goodbye to Notes" dialog (0x1003be1cc) by mistake, so it never ran.
- **Old tabs** at `https://notes.arcmod.invalid/…` still open: an Easel in Arc's editor over the page, and a note's with a line that says where notes are now.

Test: `bun tools/test-easels.ts [folder for pictures]`, which runs Arc's patched code in a copy of the app, and `bun test ./tools/documents-bridge.test.ts`.
Neither shows Arc's window. That was looked at in a copy of the app with its own data on 2026-12-27: typing, saving, quitting and coming back, the
Library's list and its preview, and deleting. It found what the tests couldn't: "is this the viewer's own?" was no for every note, as there's no
viewer, so none could be typed in (0x101e83978), and the Library opened a note's old web address (0x1029600b0). A note first made without that fix
stays without "Delete Note", as the sidebar remembers that it couldn't be edited.

Deleting a note removes its file for good, as Arc's dialog says. (An Easel goes to the Trash.)
