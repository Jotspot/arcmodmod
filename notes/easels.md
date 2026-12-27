# Easels

Arc's own editor, with its Easels kept on this Mac. The canvas, toolbar and shapes are Arc's; ArcMod only gives it a place to load from and save to.

- **Where they are:** `~/Library/Application Support/ArcMod/ArcMod Easels/<id>/Easel.json`, with its pictures beside it as PNG files. The objects are
  in Arc's own Codable form. Deleting moves the folder to the Trash.
- **The store:** Arc's cloud store isn't used. The app also has `EaselUI.InMemoryEaselDataProvider`, made for previews. `EaselStore.swift` fills it from
  the file, watches its changes and saves half a second after the last one, and when the tab is left, closed or the app quits. A file that can't be
  read is left alone and never saved over.
- **The editor:** `Easels.m` calls Arc's function that makes it (0x101c2ebd0) and puts its view over the tab's page. It first checks the version, the
  class names and the first instruction of each function it calls, and does nothing if one differs.
- **Arc's own window:** Easels open as Arc's own tabs. `EaselClient`'s functions (get, create, delete, share, add a capture) would ask a server, and go to
  `LocalLibrary.swift` instead, through the bridge in `tools/documents-bridge.ts`. Arc's window gets the in-memory store's table of functions (0x100418544).
  Some of Arc's code calls the server's class by a place in its table instead (0x328 the document, 0x2d8 the stream of actions), which the in-memory class
  doesn't have: it crashed on every new Easel. Those get the in-memory store's own document (0x101c64308) and `ArcModEaselActions`.
- **Its name:** the tab and "Send To" are named by that stream. `EaselStore.listen` makes one of Arc's own type and sends the title after each change.
- **Whose it is:** Arc compares an Easel's maker with the signed-in user in a few places, and nobody is one. Each is changed where it is: "Delete Easel"
  (0x102e95084), the Easels under "Send To" (0x1002dd11c), and sending a capture to one that exists, which made a new one (0x1003bb6d4).
- **The space's color** is behind them there: Arc fills the frame with a tint of it for anything that isn't a web page (0x10045c518), and its editor is see-through.
  Old tabs at `notes.arcmod.invalid/easel/…` have the editor over a page, on white.
- **Captures:** entry 13 of the store's table (0x101c64f6c) stopped the app with "not implemented". It goes to `EaselStore.place`, which puts the picture below what's there.
- **Capture Image** in the menu of a picture on a page (`ClipImage.m`): Arc's old engine had that item and called `webContents:didCaptureImage:`; arc-engine doesn't. The item takes
  the picture from what the page has loaded, or asks its address again without cookies, and makes the same call.
- **The share button** opens the Mac's share menu with a picture of the Easel, as there's no server for Arc's links, but only in the old tabs. In Arc's own
  window it does nothing yet, and neither does a note's: it leads to Arc's share settings, which need an account.
- **Not there:** drawing together, published links, and captured parts of pages that stay live.
- **Easels made with Arc** are on its servers and don't come over.

Test: `bun tools/test-easels.ts [folder for pictures]`. It runs Arc's editor in a copy of the app that can't start as a browser, without showing a window.
`mods/local/ClipImage.test.m` tests the menu item.
They don't cover Arc's window around the editor. In a copy of the app with its own data (2026-12-27): drawing and typing, the tab's name, the Library,
coming back after a quit, Capture Image to a new and an existing Easel, and deleting. Not looked at: dropping files, and split view.

**Scroll bars:** the canvas is as wide as the whole view, so with "Show scroll bars: Always" the bar at the right left 17 points to scroll to and the one at the
bottom never went. `ShowBars` in `Easels.m` shows that one only above 100%. It's for every `EaselUI.CenteringScrollView`, so Arc's own tabs too.
