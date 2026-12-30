# The welcome

`mods/local/Onboarding.m` opens Arc's own onboarding (`AuthFeature`, 1.168.0): the opening animation with its music, then the setup.
All of it is Arc's native code, already in the app. ArcMod opens it, passes over the account pages, adds a few buttons, and carries out
the choices. No account, session or token is made.

## How it opens

- `UnboxingManager` (the app delegate's `unboxingManager`) owns the window. Setting `unboxingWindowVisible` and calling its `didSet`
  (0x10186b8a0) opens or closes it. `shouldSkipUnboxingVideo` has to be NO for the animation.
- Its store takes `AuthFeature.Action` through `Store.send` (0x100883e48). Any stage between the animation and the setup is about
  accounts, so ArcMod answers it with `.wizard(.startSetup(.newUser))`. `.existingUser` leads to signing in.
- Pages, by case number: 0 import, 2 bookmarks, 5 theme, 6 favorites, 8 Arc Max, 9 default browser, 10 finished. **Bookmarks come after
  favorites**, and only if the chosen browser has some. `updateStepsConfiguration` (0x1017edbbc) makes the list.

- The window is 1280 x 720 instead of 800. Its views size themselves, so resizing the window doesn't last. On small screens they take the
  screen's height less 72; `ScreenFrame` gives the 12 calls that work out a height a 792-point screen.
- Skip isn't shown during the animation. Test builds never become the default browser (`ArcModProtectDefaultBrowser`).

## When it opens by itself

`ArcModWelcomeFor` (`Launch.m`) decides at launch: on a new install, and on the first launch of Arc Mod Mod over an ArcMod that's in use, known by the missing `ArcModSeenVersion`.
Until 2026-12-28 the second got none, because upstream's ArcMod notes its own import offer as `ArcModImportOffered` too. Over existing data it runs like Play Again.
It waits for a browser window for up to half an hour. It was one minute, which is over before someone has answered macOS about "Arc Safe Storage"; the welcome then only came on the next launch.
The browser window it waits for is kept fully transparent (`Curtain.m`), or a regular Arc window would come up first. It's shown after all when a dialog opens, when the welcome can't, or 20 seconds after it came. Test: `mods/local/Curtain.test.m`.

## Importing from the first page

- **Arc** has a large button on the card. Its import brings everything, so it takes the setup's place. The welcome stays open behind the import window, so "Not Now" leads back to it.
- **Yab, Dia, Helium and Zen** are remembered (`gImportLater`) and the setup goes on, by Arc's own `setup(.skipTapped)`; their import window opens at the end or after Skip. Until 2026-12-28 they closed the
  welcome at once, and the favorites, color and Max pages never came.
- Both are on the setup's first page, whichever that is: Arc leaves its import page out when it finds none of the browsers it knows.

Checked on 2026-12-28 in a test copy with made-up Chrome, Brave and Helium data: every page to the end with no import, a color, favorites and Helium (all still there after its import ran), Chrome's import as far as the
bookmarks page, and the page without Chrome or Brave. A copy's preferences aren't in its made-up home (`defaults` of its ID are shared), so clear `ArcModImportOffered` and `ArcModSeenVersion` there between first launches.

## What Arc leaves to an account

"Get Started" does nothing without a session, and neither do the picks. Two patches in `tools/patch-local-mode.ts` (0x1017abb7c and
0x1017acd80) let it finish and call `ArcModOnboardingFinished`, which reads the picks from the setup's state:

- Arc Max turns on ArcMod's own switches. The page's line about AI partners is covered by one that says who answers in ArcMod.
- The theme goes through `undo(.undoUpdateSpaceTheme)`, a favorite through `createTab`.
- Bookmarks go through `_forTest_insertSidebarItems`. Arc's own `Decodable` code makes the items from JSON. One insertion puts everything in
  the same place, so each folder's contents are inserted separately.

## Swift values from Objective-C

- Types are found by name through the field descriptors (`Find`).
- Set and read enum cases with the type's own value witnesses. `swift_storeEnumTagMultiPayload` crashed on these.
- An indirect case (`WindowAction`) holds a box.
- `ImportFeature.Bookmark` is a class: its descriptor is the metadata's ninth word, and its field offsets start at the eleventh.
- An `IdentifiedArray` is six words: key path, closure (2), hash table, keys, values.

## Playing it again

The import page comes every time. In a test copy with 40 pages of its own history, a cookie and a saved login, a replay that imported Brave
kept them all and added Brave's history. An earlier run had left only the imported browser's history; that didn't happen again in four
imports, and why it did isn't known. Chromium's own bookmarks file, which Arc doesn't show, is replaced. Favorites already in the sidebar
aren't added again.

Starting over forgets the browsers Arc found, and it looks for them only when its view first appears. So a second welcome in one run sends
`AuthWizard.Action.appear` itself; without it the import page is missing.

Every other window is put away (`orderOut:`) while the welcome is open and comes back in the same order. Panels and full-screen windows stay.

## The name

Between the animation and the setup Arc shows its sign-up form. `NamePage.m` covers that form with one field, the name for the member card
and the last page's greeting. It's kept in ArcMod's settings (`ArcModSetMemberName`), is empty until the user chose one, and nothing is
sent. Skipping it leaves the Mac account's full name (`NSFullUserName`), as before, unless a name was already typed.

The last page's card, and the picture made from it, were Arc's own: no name, and a date and design that Settings didn't have.
`tools/welcome-card-bridge.ts` sends both calls through `ArcModWelcomeCard` (`MemberCard.m`), which fills in the name, the date and the saved
design. Its dice keeps the new design for Settings. Checked by calling it in a locked copy, not yet in a real welcome.

## Importing in a test copy

The import window finds the ArcMod it sits in. In a copy whose ID ends in `.validation` it closes and fills that copy only
(`--into <name> <ID>`, which `import-arc-data.ts` refuses for anything else), and it uses the copy's `CFFIXED_USER_HOME`. Importing from Arc
stays off there. Checked with made-up Yab data, from the welcome's button to the copy's sidebar.

Closing the window normally quits Arc, because nobody has signed in. The red button and Command-W do the same as Skip; Arc makes new window
buttons after the animation, so the action is set again whenever it's missing.

## Checked on 2026-12-24

In a test copy with a made-up home folder and made-up browser data: first launch and not on the second; Skip, the red button and Command-W;
every page; imports from Chrome, Edge and Brave with all or one of the bookmarks; a full replay, which changed nothing; Yab, Dia, Helium and
Zen through `tools/import-arc-data.ts --from`, twice each, adding nothing the second time.

Not checked: real browsers' data, passwords and cookies, Safari and Firefox, "Import Everything from Arc", and the buttons that open the
ArcMod Import window from the welcome. While importing, the engine empties a folder directly in the bookmarks bar and puts its contents
next to it. The bookmarks page already shows them that way.
