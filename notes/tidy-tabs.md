# Tidy Tabs and Tidy Tab Titles through Claude Code, Codex or Antigravity

Arc's own features, with their server requests answered on this Mac. The sidebar button, the grouping, the animation, undo and
the renaming of a pinned tab are Arc's. Code: `mods/local/TidyTabs.m`; patches: `tools/patch-local-mode.ts`.

## Path in Arc 1.168.0

1. `0x1029ce5ec` shows the button when `0x1029ce4bc` is true and the space has more than 5 Today tabs. `0x1029ce4bc` wants an
   offline LaunchDarkly flag **and** Arc's `tidyTabsEnabled` preference. **Patch 0x1029ce544** drops the flag. It runs again
   whenever the sidebar changes, so the switch needs no restart.
2. The click reaches `0x1029cd0c4`, then the AI client at `0x101dd70bc`. `0x101dd7c6c` loads a mask of the features that need an account
   token. **Patch 0x101dd7c6c** clears the bits of the features answered here (`0x697` → `0x600`, and Instant Links' bit 11). No other feature changes
   and no token is made.
3. The request leaves through the engine, `-[ArcBrowserApplication loadUrl:withDelegate:]`, not NSURLSession, so NSURLProtocol never
   sees it. The dylib answers it there when the address and path match, `"feature"` is `groupTabs` or `renamePinnedTabs`, and that switch is on. Everything else goes to
   the engine, where `--host-resolver-rules` blocks it.

The body is an OpenAI chat request with tabs as `google.com/3: Title`. The reply is an event stream whose content is
`[["google.com/3", "Group"], …]`. Tabs left out of the reply go to Arc's "Other" group.

### Titles

Pinning has two routes, and each checks an offline flag (`0x1013d7a18`) and then Arc's `renamePinnedTabsEnabled` preference:

- `0x102a97524`: Pin Tab from the keyboard or a menu. **Patch 0x102a98a78** drops the flag.
- `0x10290c484`: moving a tab into the pinned area. **Patch 0x10290c870** drops the flag.

The other readers don't affect pinning: `0x1003471b8` (combines flags for a view) is unchanged, and `0x101f51b84` (lists features
for Max's settings) is patched to list all of them. The request (`0x1000bef7c`) has the title and the
site inside Arc's prompt, and expects `{"filtered": …, "rewritten": …}`: the title without clutter, and one to three words.
Arc picks one by length and sets it as the tab's name. A tab that already has a name sends no request.

## The rest of Arc Max

| Feature | `feature` | Client | Reply | What the agent gets |
| --- | --- | --- | --- | --- |
| Tidy Downloads | `renameDownloads` | OpenAI | `{"newName"}` | file name, site, page title |
| 5-Second Previews | `hoverCards` | OpenAI | `{"blocked", "quickSummary", "details": [{"label", "icon", "info"}]}` | title, address without query, first 190,000 characters |
| Ask on Page | `askInPage` | Claude (`/api/claude-stream`) | text | Arc's rules, up to about 2,400,000 characters of the page (`0x102127e50` and the model's size at `0x103764d80`; Arc stopped at 48,000), the conversation |
| Instant Links | `please` | OpenAI | `{"title", "queries", "format"}`, or `actions` when the prompt has `actions: [Action]` | the search |

- **Ask on Page** goes through a second client with its own token rule: `0x101da2f04` let only feature 5 through, and now lets feature 2.
- **Flags:** each feature is gated in several places by an offline rollout flag next to its preference; `maxGates` in
  `tools/patch-local-mode.ts` lists the 11 places. Instant Links' own flag is called "plg-two-enabled-key".
- **5-Second Previews' prompt** (`0x1020778xx`): the search query comes first, inside the answer's format, then `<title>`, `<url>` and `<webpage>`.
- **5-Second Previews' page** went through `0x101de82f0` first, which fits it to GPT-4o mini (16,384 tokens). It downloads a 3.6 MB token table from OpenAI, and
  for a page over the limit keeps `limit / tokens` characters in whole numbers: 0. If counting fails it keeps 3. Under 50 characters Arc asks for no
  summary (`noContent`), so long pages had a picture and a title only. **Patches 0x101de834c and 0x101de83c8** keep the first 196,608 characters, uncounted.
  Checked by calling that function outside the app: 52,094 characters became 0.
- **Haiku's thinking** is really off only with `CLAUDE_CODE_EXTRA_BODY={"thinking":{"type":"disabled"}}` (found in Zen Agents). Claude Code's own settings still let
  it decide: 4 of 15 cards, up to 5.5 s. With it: 0 of 12, 2.5-4.6 s, and as fast with 200,000 characters as with 6,000. Sonnet took 4.1-5.6 s on the same page.
  The variable isn't documented; if it stops working, Haiku thinks now and then again.
- **Instant Links' answer** also has each page's address when the agent knows it by heart. `PagesThere` checks that it answers, without cookies, before it's used;
  otherwise the link is Google's first result. A single search gives the agents 8 s in all. Measured: 1.6-3.6 s.
- **Google's "Redirect Notice"** after "I'm Feeling Lucky" is passed by loading its target from outside the page, once per tab. A script on the page did it at first:
  Arc opens links that leave a folder's tab in a new Today tab, so each of its 13 tries opened another one.
- **Instant Links' lookup** is Arc's own: `WebSearch.GoogleSearchEngine` (`0x102b8e3e0`) downloads Google's result page with URLSession and reads its
  links. Google now builds that page with scripts, so it fails with `missingMainElement` and the row says "Oops, something went wrong."
  `mods/local/InstantLinks.m` answers that download with a local page holding one link: the checked address, or "I'm Feeling Lucky". The hidden web view reader
  (`WebKitLoaderHost`) is only used when Arc's servers name it in `mobile-search-engines-for-scraping`; the built-in list is just `google`
  (`0x102bfad24`). Checked by calling Arc's reader itself, outside the app.
- **Quotes** (`mods/local/AskPage.m`): Ask on Page gets the page's HTML (`0x10054e18c`), including text that isn't on screen. The script is swapped for one
  that puts ⟦hidden⟧ marks around it in a copy. Each `<excerpt>` in the answer is then checked against the visible text: shortened to the part
  that's there, or left out. Case, quote marks, dashes and spaces may differ; the quote is then given in the page's own letters, as Arc looks for
  exactly those ("Quote not found" otherwise).
- **Only from the page:** the schema asks for `onPage` before `answer`. When it's false, the answer is cut to its first sentence, that the page doesn't
  say. A page without text is answered without an agent. Checked with `agy` on seven made-up questions (2026-12-30).
- **Ask on Page's answer** is shown as Claude Code writes it, a sentence or a checked quote at a time (`StreamClaude`, `ReadyPart`): first words after 2.0-3.7 s, all of it
  after 2.7-4.4 s. Before, the panel stayed empty for 3-10 s. After a long page Haiku sometimes repeats the JSON schema, so the format is given again at the end, nothing is shown
  before the first real key, and a reply that isn't usable is asked for again without streaming.
- **An empty panel for good:** Arc gives up silently on an empty page (`0x1021277d0`), which the engine returns when the tab isn't live. `AskPage.m` asks again with Arc's
  own script after 3 s, and then sends a note saying so. Not seen in the running app; the page script always answered in headless Chrome (2-87 ms).
- **5-Second Previews without a picture or summary** (`mods/local/HoverPages.m`): Arc downloads the page with `-[ArcBrowserContext loadUrl:withDelegate:]` (`0x1020715b8`), takes a picture only
  from `<meta property="og:image">`, reads only UTF-8, and asks for no summary under 50 characters of text. The hook adds what's missing from the page's own markup
  (`PageText.m`: other picture tags, JSON-LD, the first large image; title and description). Checked with Arc's own reader and 25 saved pages: MDN and TechRadar got pictures.
  Sites that refuse or show a robot check still have neither, on purpose.
- Measured with made-up content (2026-12-23): Claude Code 1.2–2.4 s, Codex 3.9–7.9 s, Antigravity 7–10 s. With a waiting process (`WarmAgent.m`, below) and 8 made-up tabs, 2026-12-24: Codex 2.1–2.3 s, Antigravity 2.3–3.1 s.
- Long pages, with one sentence to find: Claude Code read 2,350,000 characters in 6-9 s and found it in 2 of 3 tries (1,000,000: every try).
  Codex takes 1,048,576 characters a message at most, so it gets 1,000,000 (6 s). Antigravity cuts off messages over about 190,000 bytes, so a long
  page goes to it in parts (`AgyMessages`); 1,000,000 characters took 41 s. `Fitted` also cuts by tokens, for text such as Chinese.
- Ask on Page has been seen working in the running app. The other three haven't yet.

- **Shift that opens nothing** (`mods/local/HoverShift.m`): Arc listens (`0x1020943fc`) only from when the engine has named the link (`0x102092ccc`), so a
  Shift pressed just before is never seen; any scroll event closes the card, also those without movement; and the page's lookup (`0x100568b88`) answers "no link"
  when a text box has the focus or the link is in a web component. While Shift is held, Arc's own listener is asked again a few times, and the lookup also takes
  the link that the browser has under the pointer. Not when the last thing used was the keyboard, so that a capital letter opens nothing.
- **"No preview available" on Google** (`HoverShift.m`): someone who isn't signed in to Google gets results as `www.google.com/goto?url=CAES…`, where `url` is a token only
  Google can read. Arc takes the `url` of any `google.*` address for the page's own (`0x1007778e4`, called only at `0x1020717a0`), so it tried to load the token. Signed in, Google
  gives plain links, which is why it was only seen on a new install. A GET without cookies is answered with a 302 to the page (0.05-0.35 s; a HEAD isn't), so the page's answer to
  Arc gets that address. If the pointer moved on meanwhile, Arc hears "no link". Test: `mods/local/HoverShift.test.m`. Seen with 8 of 8 real links (2026-12-28), not yet in the running app.
- **The "Instant Open" row** (`mods/local/InstantOpenRow.m`) can be hidden: the gear beside Instant Links' switch in Settings → Max. The patch at `0x102b1b190` in
  `InstantLinksCandidateProvider` asks `ArcModShouldShowInstantOpenRow` through a short bridge in the empty end of `__TEXT` (`0x104153280`), and takes Arc's own way
  out for "no suggestion" (`0x102b1b3a8`). So nothing is hidden after the fact, and Shift-Return still works. Written by Codex, except the button's place: SwiftUI gives
  no accessibility tree without a client, so the row is known by Arc's fixed order (Tidy Tabs, Instant Links, …; `0x101ffb600`).
- **Google Calendar's hover preview** (`mods/local/LiveCalendar.m`) shows the events of all calendars; seen working in the app. Three things stood in the way:
  - Arc downloads `calendar.google.com/calendar/u/N/r` (`loadUrl:withDelegate:`) to learn the account from `#xUserEmail`. The engine sends that without the SameSite cookies, so Google
    answers with a signed-out page, and `0x1022ab910` then skips the agenda without a word. A page without an account is asked for again with the profile's own cookies.
  - The engine turns the Network domain off when a listener goes, which drops kept replies, and a reply can be asked for too early.
  - An event without a title was dropped: `LiveCalendarClient.EventItem.summary` isn't optional. `CalendarColors.m` fills in "(No title)".
- **Event colors** (`mods/local/CalendarColors.m`, `tools/calendar-color-bridge.ts`): Arc's `CalendarEvent` has no color, and Google's list of events names none. The page above has each
  calendar's (`["address",…,[null,null,null,null,"14",10478055,0,2]`), by the old value of Google's palette (Peacock is `#9fe1e7`, drawn `#039be5`); an event's link (`eid`) names its calendar.
  The card, `Arc.EventView`, takes its color at `0x10018ef78` (outline), `0x10018fb1c` (fill, hovered) and `0x10018fb88` (fill). Those go through a bridge at `0x104153f00` to
  `ArcModCalendarEventColor`, which keeps Arc's lightness so that titles stay readable. An event that was given a color of its own shows its calendar's: the replies seen don't have it.

## Browse for Me

Arc's own is still in 1.168.0 (`AskArc.AskArcGeneratorImpl`, `0x102c7eb3c`; shown by `WindowContentViewController`, `0x100415508`), but its page, search and server are gone.
ArcMod keeps Arc's tab and address and does the rest itself. Off unless `ArcModBrowseForMe` is set.

- **Flag:** `browse-for-me-enabled`, through `transientFeatureFlagOverrides`, which Arc reads only at launch.
- **Address:** `https://search.arc.net?type=ask-arc&q=…`. Arc knows the tab by it (0x100c16c48), so it must stay. Both of Arc's load calls (`load:initiatorOrigin:` and the longer one) are hooked: the tab's
  `devTools` get `Fetch.enable` for `https://search.arc.net/*`, and `BrowseForMe.m` answers with its own page. Nothing is sent there; every other address on that site still fails.
  Arc loads the address twice; both loads share one search.
- **Loading view: Arc's own, and no other animation.** **0x1004156a4** skips Arc's search. **0x1004171b0**, the only place where Arc shows its cover, passes it to `ArcModRegisterBrowseCover` right
  after the address is loaded. The search that's waiting in the visible tab takes it in that same call; `watchCover` gives it to a page that isn't laid out yet, and moves it when the tab is left or
  comes back. A transparent WebKit view above it, which lets clicks through, brings in the cursors. The page paints the report under the cover and posts to `/arcmod/reveal`; once the cursors are done
  (4 s at most) the cover and cursors fade out together. The engine calls a page's `fetch()` `XHR` in `Fetch.requestPaused`, not `Fetch`: a check for `Fetch` once refused every reveal.
  Arc keeps one cover for each window (`_browseForMeLoadingView`, a `LazyViewWithSelf`: the view or nil, then its constructor `0x100423bc8`), and its entrance plays only in a new one. So
  `RetireUsedCovers` empties that field just before a new search loads, and Arc's getter makes the next cover. Arc's other uses of the field (`0x10040d214`, `0x10040dda0`) check for nil.
  The page has no glow of its own any more, only the cover's color and, after 2 s without a cover (less motion, split view), the words. Until 2026-12-24 it had a copy of Arc's glow, shown whenever
  the cover wasn't ready at the first request or another tab's search still had it, which was most of the time.
- **Search:** DuckDuckGo's results, or an agent's own web search when there are none. Up to 6 pages are read (`PageText.m`), without cookies.
- **Report:** `ArcModWriteReport` in `TidyTabs.m` streams the agent's JSON (`AskArcResponse`), without `--json-schema`, which delayed the first words from 2 s to 13-19 s.
  Codex and Antigravity stream too, through `WarmAgent.m`; started cold, as a fallback, they can't, and take 19-20 s.
- **Page** (`BrowseForMePage.h`): asks `/arcmod?…&from=N` for new events, draws the unfinished JSON as it grows, and shows a quote only if it's on the page it names. A finished search is kept
  for reloading and going back; one nobody watches stops after 30 s.
- **Follow-up questions:** the box under the report, before “All results”, posts to `/arcmod/ask`, with a header (`X-ArcMod`) that another
  site's page can't send there. Each is a search of its own: `ArcModFollowUpSearch` has the agent turn the question and what came before
  into words to search for, new pages are read, and `ArcModWriteFollowUp` writes a report in the first one's format, with the earlier
  questions and answers as context. It comes as events like the report's, and is kept with it.
- **Artwork:** `Page()` in `BrowseForMe.m` takes the font (Marlin Soft SQ ExtraBold), the blurred logo and the AskArc app logo used as the favicon from Arc's own bundles.
- **Report styling:** ArcMod's gradient, title, compact read counter, image carousel, and rounded sections are in `BrowseForMePage.h`. Arc's executable contains the original `AskArcGeneratedPage.swift` HTML components and layered CSS.
- **Cursors:** Arc's own numbers: from 1000 points out to 150, then off at 1150; 0.65 s apart. The carried card fades at 0.95 s while its favicon moves into the row below the heading. The cursor leaves at 1.15 s.
- **Checked** in headless Chrome with ArcMod's own code, real searches and a real agent (2026-12-24): cursors after 1 s, report from 4 s, done after 9-11 s; reload, back, dark mode.
  The cover's timing (late, reused by another tab, left and returned to, stuck cursors) in a window that's never shown, with plain views in place of Arc's.
  **Not checked:** a new cover for each search, in ArcMod itself.

## The Developer menu

`setupDeveloperMenuProvider` (`0x100244304`) builds it when the level from `0x102dd7e84` isn't 0: 1 for The Browser Company's own accounts, 2 with the
flag `external-qa-access-for-developer-menu-enabled`. ArcMod's switch sets that flag. Level 2 leaves out most items, so **patch 0x1001b75fc** makes the menu's
initializer build the full one. No account is involved, and the level is unchanged everywhere else.

## Choices

- The model sees numbered titles and sites and returns numbers; code maps them back. Unknown, repeated and single tabs are dropped,
  and group names are trimmed to one line of 40 characters.
- For pages without a host Arc's tab ID is the whole address, such as a local file's path. The model gets "local file" or the kind of page
  instead. A title with an address or a path in it ("Index of /Users/me/Taxes/", "Redirecting to https://…") isn't sent at all: Tidy Tabs sends
  "untitled", and a pinned tab keeps its title.
- Arc's `tidyTabsEnabled` and `renamePinnedTabsEnabled` follow ArcMod's switches, except while Settings → Max is on screen: there Arc's
  switches and "Turn On Max" set ArcMod's.
- Titles don't use Arc's prompt. The code takes out the title and site and asks with its own instructions.
- At most two titles are made at once, so pinning many tabs doesn't start a CLI for each. Tidy Tabs doesn't wait for them.
- Turning a switch off stops that feature's running CLIs and the requests still waiting.
- Stopping a CLI signals its process group, because npm wrappers start the real one as a child. Quitting ArcMod stops it too.
- The agents' order and which ones are on are set in Settings → Max (`ArcModAgentOrder`, `ArcModAgentsOff`). Claude Code is first by default because it
  was fastest: 10 made-up tabs took it 1.6–2.3 s and Codex 5.2–5.7 s (2026-12-23), both with thinking turned down or off.
- Antigravity: `Gemini Helium (Low)` refuses `--effort`, so it's left out. Real replies take 7–10 s when it's started for each question.
- Most of Codex's and Antigravity's time was starting up, so `WarmAgent.m` keeps one process of the first agent ready (about 130 MB), while a feature is on
  and ArcMod was in front in the last 10 minutes. Each answers one question and is then replaced, so no question sees another. Codex runs as `app-server`, with the user's MCP
  servers turned off, and stops at any tool, server or approval. If a waiting process fails, the question goes to a new CLI as before.
- The CLIs run with no tools or web search, no saved session and no user configuration, in an empty temporary folder that's deleted afterwards.
  Codex gets 25 s, then Claude Code 20 s.
- Apps opened from the Dock have a minimal PATH, so the CLIs are looked up in the folders their installers use.
- Logs have counts and times, never titles.

## Checked (2026-12-15, agent build on Arc's engine, made-up tabs)

- Codex: 8 tabs in 4.1 s; 47 of 50 tabs grouped in 7.5 s. Undo restored the original order. Claude Code's real reply, through the same code
  outside the app: 7 tabs in 4.0 s.
- `0x1029ce4bc` returned 0 with the switch off and 1 with it on, in the same run.
- With two local files open, the text given to Codex had "local file" and no path.
- Quitting during a request stopped Codex and removed its folder. With both CLIs stopped, the tabs stayed as they were; no message was seen.
- Titles, with Pin Tab: "The BEST No-Knead Sourdough Bread Recipe (Easy Step-by-Step Guide!) | Crumb & Co." became "No-Knead Sourdough" in
  3.4 s. With Codex killed, Claude Code made "SFO to Lisbon flights in March" into "SFO–Lisbon March" in 3.2 s. With both killed,
  with the switch off, or with a name already set, the tab kept what it had. Names survived a restart.
- `bun tools/test-tidy-tabs.ts`, with fake CLIs: fallback, timeouts, cancelling, quitting, bad answers, and that other requests pass through.

Not checked: the button appearing under a real pointer (clicks were sent straight to the view), titles when a tab is dragged into the
pinned area, Arc Engine, and CLIs that are installed but
signed out.
