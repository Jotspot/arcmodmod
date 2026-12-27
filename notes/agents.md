# Agents

⌘J asks Claude, Codex or Gemini about the page in front, ⌘J again opens the chat beside the page, and a task has it work in tabs of its own. It comes
from Zen Agents, a mod for Zen by the same author. Off until it's turned on in Settings → Max. Needs macOS 14.5 and Claude Code, Codex
or Antigravity (`agy`) on the Mac.

## Where things are

- `agents/` is JavaScript, in one `WKWebView` of ArcMod's: `host/` (whose turn it is, the tools, saved chats), `providers/` (the CLIs),
  `window/` (chat, box, tabs, tasks), `arc/` (what it needs of ArcMod), `page/` (what goes into web pages) and `styles/`.
  `tools/agents-files.ts` bundles it into `build/AgentsFiles.h`, so the dylib is all there is to install. Both builders run it.
- `mods/local/Agents.m`: where the chat stands, tabs, pages and keys. `mods/local/AgentSidebar.m`: the faces and folders in Arc's sidebar.
  `mods/local/AgentProcesses.m`: the CLIs, files and the tools' socket.
- Chats are in `~/Library/Application Support/ArcMod/ArcMod Agents`, readable by the user only.

## How it works

- **The chat** is a card inside Arc's window, in the frame around the page. `WindowContentsContainerViewController`'s view holds the
  sidebar and page a few points in from its sides; only the constraint on the right is changed, by the chat and a gap. Arc sets it itself now
  and then, so its `constant` is observed and what Arc wants is added to. The chat takes the page card's height and corners, and leaves the
  page 360 points. If the window isn't built like that, the chat stands beside it, in a child window, as in the first build of 1.1.0.
- **The gap's color:** Arc draws a space's theme as a frame around the page (`WindowBackground.WindowBackgroundViewExperimental`) and leaves
  the rest black: in `layout` (0x10151cb9c) it takes the edges in its translucency view's `layoutMode` off its bounds, and 4 points more.
  It doesn't know of the chat, so the black showed beside it. `ThemeRoom.m` adds the chat's room to the right edge before that `layout`,
  also in the two copies in `backgroundFrame` and `foregroundFrame`, and puts it back when the chat closes.
- **Liquid Glass** (macOS 26): one `NSGlassEffectView` right behind the web view, in the chat's card or as large as the box. The page only
  tints it (`.za-glass`). Older systems, and Reduce Transparency, have the plain backgrounds. The small round buttons are only CSS.
- **The face on the folder** sits in the middle of the icon's front: Arc starts that a quarter down (0x10164808c), and an open one turns about
  its lower left corner, so its middle is 3.3 points right and 3 down of the icon's. Pictures made off screen don't show that turn.
- **Scroll bars:** when macOS always shows them, the page draws slim ones (`.za-bars` in `app.css`); a probe in `ui.mjs` sees the setting.
- **The box's slide** is a Core Animation spring on the panel's content, begun once the web view has drawn (`rise`). One made in the page
  stuttered: it began while the panel was still being sized and shown.
- **Codex** runs as `codex app-server` (`providers/codex.mjs`), one for each chat. Its own tools, helpers and the user's MCP servers are off for that
  chat, it can't write files or use the web, and it only gets ArcMod's tools, which it's given over the same pipe. `code_mode_host` must stay on, or
  no tool works. Its chats are among the user's Codex sessions until the chat is deleted here, which deletes them there too. Short jobs, such as a
  chat's name, are left out of them. `bun agents/tests/prove-codex.mjs` checks all that with the real CLI, and uses a little of the plan.
- **The box** (⌘J) is always a child window, at the foot of the page. The one web view moves between the two.
- **Keys in the chat:** it isn't a window of its own, so Agents.m sends ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z to it before Arc's menu gets them.
- **Folders:** Arc makes real ones only among pinned tabs, and ignores its own `createTabGroup` requests. A task's folder is a view of
  ours inside Arc's own list: the row of the first of its tabs is made as tall as the folder (`outlineView:heightOfRowByItem:` and three more
  methods of `Arc.TablistOutlineDelegate`), and the folder covers it. The rows of its other tabs are hidden (`hideRowsAtIndexes:`), and again
  at once after Arc loads the list anew. `rectOfRow:` has the list's row spacing in it already. If Arc's list doesn't take the height, there
  are no folders and the tabs stay as they are. The icon is Arc's `FolderIcon.FolderIconView`, in the colors of a folder that's there.
  A tab that the user pins leaves the folder and is theirs.
- **Faces:** on every tab that a task uses, with the rules of Zen Agents: at the end of a tab's row, or on a plate at a favorite's corner
  (only on items named `…AppTrayItemViewCollectionViewItem`; the page around them has every favorite's id in it). After the end a face stays
  until its tab has been seen. The cross on a folder stops the task and closes the tabs it opened.
- **Which tab is which:** a new tab is found in Arc's AppleScript list by its first address, and its id is kept. A user's tab is the active
  one with that address and title, or the only one. A row is known by that id in the description of its item; a favorite by its data source's
  item, or by `AppTrayItemWrapperView.sidebarItemId`. Unknown means no face, and never a hidden row.
- **Closing a task's tabs** uses Arc's own close command for that id (`-[AppleScriptTabWrapper close:]`), else the engine's.
- **⌘↩** on a finished task closes its tabs and the chat, wherever in the window the keyboard is, unless the user has typed in the page since;
  while the user has the wheel it hands back. In the Command Bar it starts a task and opens its chat. On a message it hands over a task; the chat stays.
- **Settings** are a window of their own, with a second web view at `arcmod-agents://app/settings` that can only read and change settings.
  `agents.look` is the chat's light or dark, as an `NSAppearance` on the card, the box and that window.
- **Handle with Claude** in Gmail is off until it's turned on there (`agents.gmail-button`), and opens its chat beside the page.
- **A page** is reached through its own DevTools inside the engine, as in Browse for Me; no port is opened. The script runs in a
  world of its own, which the page's scripts can't see. Clicks and keys are real input events.
- **Tabs** come from `-[ArcWebContents initWithWebContents:]`; the sidebar's come from Arc's AppleScript support. A sleeping tab
  is read by opening its address in the background for a moment. A new tab begins at an `about:blank#…` address, to find it by.
- **The CLI's tools** are ours alone (an MCP server). The CLI starts a relay made of macOS's own `sh` and `nc`, which joins it to a
  socket on 127.0.0.1. A connection that doesn't begin with that chat's random token is closed.

## Rules that the code itself keeps

- Off is off: no web view, timer or key. No CLI runs once it has been idle for ten minutes, and turning it off or quitting ends them all.
- The CLI gets no tools of its own, and is stopped if it shows any other than ours.
- A task acts only in tabs that came with the message or that it opened. It never closes a user's tab.
- Passwords, card numbers and one-time codes are never read or typed.
- When the user takes over (⌘., or a click or key in the page), nothing is done until they hand back.
- Everything from a page or an agent is drawn as text. The web view can load nothing from the web.
- Incognito windows are never seen. Chats, titles and addresses are never logged.

## What isn't there

- Real Arc folders for a task's tabs (above), and Zen Agents' folders that a task names itself. The folder can't be dragged, and isn't there after a restart; its tabs are.
- Gemini in Chrome. Chromium's code for it (`glic`) is in the engine, but it needs a profile signed in to Chrome itself with an eligible
  account, which Google gives to its own Chrome only, and the engine leaves out the extension that Google's sites talk to (`f3a7024a`).
  Working around that check isn't something we do. Gemini is there through Antigravity, and as a Command Bar site.
- Frames of another site, which have a process of their own, aren't read. Sites shown by WebKit (Netflix, Spotify) aren't either.
- Zen Agents' Tidy, link previews, ⇧↵ and ⌘-click folders: ArcMod has its own of the first three, and no use for the last.
- Arc's own ⌘J (Jump to Selection), while Agents is on.

## Limits of the engine (from `agent-sessions.md`, not tried again here)

- An alert that a task brings up is answered at once, but Arc's sheet for it stays on the window until someone closes it.
- A new tab opens in the profile used last. For a page of another profile the engine refuses, and the task hears that; it never gets a tab
  with other logins.
- Arc drops pop-ups of tabs that aren't on screen. A plain link to a new tab is opened by the task itself; what a page opens by script is lost.

## Tests

`bun test ./agents/tests` for the parts, and `bun tools/test-agents.ts [folder for pictures]` for all of it: the real panel, bridge,
relay and page scripts, never on screen, with headless Chrome in the engine's place and a made-up Claude Code. What they can't show is how
the engine itself treats `Target.createTarget` from a page's session, and Arc's own window: the test has one built the same way, as far as
the two modules look into it.

## The crash of 2026-12-26

ArcMod quit at 13:47 while a view was freed during a message from the chat. It was Arc's folder icon (`FolderIcon.FolderIconView`, its fields are let go at
0x10164925c), and its `strokeColor` was already gone. `AgentSidebar.m` set the colors with `object_setIvarWithStrongDefault`, which doesn't hold on to the
object in Arc's Swift classes, though the icon lets go of it. Counted on Arc's real class: one hold lost each time. v1.1.0 and v1.1.1 have this.
`ArcModSetField` (`mods/local/ArcField.h`) holds it. Use that for any field of Arc's. The stand-in class in `Agents.test.m` couldn't show it, so the check is in
`Easels.test.m`, which runs Arc's own.
