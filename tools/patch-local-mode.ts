#!/usr/bin/env bun
// Arc 1.168.0 (88413), arm64: suppress the account onboarding window without
// manufacturing an AuthSession or changing any authentication result.
// Also enables local window/URL routing and keeps one Little Arc for links opened one at a time.
// Performance: compact Storable JSON and initialize LaunchDarkly offline.
import { readFileSync, realpathSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { shortcutBridge, shortcutBridgeOffset } from "./shortcut-bridge";
import { localCloseBridge, localCloseBridgeOffset } from "./local-close-bridge";
import { finalApp, stagedApp } from "./build-paths";
import { boostsPatches } from "./boosts-bridge";
import { documentsPatches } from "./documents-bridge";
import { readerRowPatches } from "./reader-row-patch";
import { welcomeCardPatches } from "./welcome-card-bridge";
import { updateCardPatches } from "./update-card-patch";
import { calendarColorBridge, calendarColorBridgeAddress, calendarColorSites } from "./calendar-color-bridge";
import { savedIconsBridge, savedIconsBridgeAddress, savedIconsOriginal, savedIconsReplacement, savedIconsSite } from "./saved-icons-bridge";
import { littleArcBridge, littleArcBridgeAddress, littleArcDecisionOriginal, littleArcDecisionReplacement, littleArcDecisionSite, littleArcReplaceOriginal, littleArcReplaceReplacement, littleArcReplaceSite, littleArcCloseOriginal, littleArcCloseReplacement, littleArcCloseSite, littleArcFrameOriginal, littleArcFrameReplacement, littleArcFrameSite } from "./little-arc-bridge";

type Patch = { readonly address: bigint; readonly original: Buffer; readonly replacement: Buffer; /** Replacements that older versions left, which can be replaced too. */ readonly earlier?: readonly Buffer[] };
const onboarding = Buffer.from("f44fbea9fd7b01a9fd430091f40300aaf30308aadbf7fc9700010036000080d23125fd97081480b9886a68381f010071e8079f1a020000142800805268020039fd7b41a9f44fc2a8c0035fd6", "hex");
const localOnboarding = Buffer.from(onboarding);
localOnboarding.set(Buffer.from("7f020039", "hex"), 60);

// The last button of Arc's onboarding does nothing without a session, though what it starts takes an optional one: it applies the
// favorites, theme and bookmarks picked in the setup (AuthenticationResult.session is nil) and closes the window. Only the branch for
// "no session" changes; no session is made, and with one everything stays as it was. mods/local/Onboarding.m opens the window.
const finishOnboarding = Buffer.from("21008052e20316aa00033fd680000035c81680b9e86a6838a8910036", "hex");
const localFinishOnboarding = Buffer.from("21008052e20316aa00033fd600920035c81680b9e86a6838a8910036", "hex"); // cbnz w0, 0x1017acdc8

const branch = (from: bigint, to: bigint, link = false): number => {
  const delta = to - from;
  if (delta % 4n !== 0n || delta < -(1n << 27n) || delta >= (1n << 27n)) throw new Error("invalid arm64 branch");
  return ((link ? 0x94000000 : 0x14000000) | Number((delta / 4n) & 0x3ffffffn)) >>> 0;
};
// Destroy the temporary Optional<AuthSession>, then continue local window creation.
// This preserves ARC ownership and leaves all user/session/auth predicates untouched.
const windowAddress = 0x102a75744n;
const windowInstructions = [
  0xb000db81, 0x91080021, // x1 = &DAT_1045e6200 (Optional<AuthSession> cache)
  0xb0006ba2, 0x9101a042, // x2 = &DAT_1037ea068 (Optional<AuthSession> descriptor)
  0xaa1603e0,             // x0 = x22 (temporary optional)
  branch(windowAddress + 20n, 0x10000733cn, true),
  branch(windowAddress + 24n, 0x102a75868n),
  0xd503201f, 0xd503201f, 0xd503201f, 0xd503201f,
];
const localWindow = Buffer.alloc(windowInstructions.length * 4);
windowInstructions.forEach((instruction, i) => localWindow.writeUInt32LE(instruction, i * 4));
// A user-opened URL must be routed even without an account. Keep the original
// Optional<AuthSession> cleanup, then enter native local URL routing.
const externalURL = Buffer.from("011802f021002d9142a301f042803991e00314aad05ef99760000014", "hex");
const localExternalURL = Buffer.from(externalURL);
localExternalURL.set(Buffer.from("1a000014", "hex"), 24);
// JSONEncoder.OutputFormatting is resilient and returned indirectly through x8.
// On the verified Foundation ABI its rawValue occupies eight bytes. Zero that
// result buffer, not x0 (which is overwritten before outputFormatting.setter).
const storableFormatting = Buffer.from("b78350f8e80317aa44dc9f94e00317aa4bdc9f94", "hex");
const compactFormatting = Buffer.from(storableFormatting);
compactFormatting.set(Buffer.from("1f0100f9", "hex"), 8); // str xzr, [x8]
// LDConfig.startOnline defaults true. Use the SDK's native offline startup so
// locally blocked streaming/event requests do not create a retry loop.
const launchDarklyConfig = Buffer.from("884280b9bf6a2838884a80b929008052a96a2838884e80b9bf6a28389a5280b9", "hex");
const offlineLaunchDarklyConfig = Buffer.from(launchDarklyConfig);
offlineLaunchDarklyConfig.set(Buffer.from("bf6a2838", "hex"), 16); // strb wzr, [x21, x8]
// MainWindowController's New Tab action has its own nil-session guard. The
// preceding code has already destroyed its WindowState snapshot. Continue into
// Arc's native .mainMenu(.newTab) action with the original controller and sender.
const newTab = Buffer.from("a1faff9021e02b91e00319aa05aef39793000014a20c02d042002d91", "hex");
const localNewTab = Buffer.from(newTab);
localNewTab.set(Buffer.from("13000014", "hex"), 16);
// Settings queries CloudKit even when sync is off. Complete only that status
// effect with CKAccountStatus.couldNotDetermine (0), avoiding the unavailable
// service dependency. The native continuation sends the existing status action.
const settingsCloudStatus = Buffer.from("bd0344b2ffc300d1f30b00f9fd7b02a9f60f00f9fd830091c87640f90051c03d", "hex");
const localSettingsCloudStatus = Buffer.from(settingsCloudStatus);
localSettingsCloudStatus.set(Buffer.from("df8200f93f000014", "hex"), 0);
// Hook only the validator's nil-session entry. Its later shared cleanup is also
// used by legitimate state failures, so it must keep returning false.
const menuValidation = Buffer.from("e10c02f021002d91229801f042803991e0031baa96cdf39763000014", "hex");
const localMenuValidation = Buffer.from(menuValidation);
localMenuValidation.writeUInt32LE(branch(0x100313cd0n, 0x100000000n + BigInt(shortcutBridgeOffset)), 0);
// Native shared tab closing checks currentUserID after resolving a valid local
// window/sidebar container. Only that call site receives a stable local small
// String when nil; no session, user object or global identity is created.
const closeUserPresence = Buffer.from("e82640f9f40316aae00318aae10317aa00013fd6410700b4f40301aa61c20791795648a9e80315aa", "hex");
const localCloseUserPresence = Buffer.from(closeUserPresence);
localCloseUserPresence.writeUInt32LE(branch(0x102a3ade8n, 0x100000000n + BigInt(localCloseBridgeOffset)), 20);
// Saved local windows are valid without an account. The copied WindowsState has
// already been destroyed at this guard; retain all subsequent persisted-window
// lookup and restoration checks and continue the existing native restore path.
const savedWindowRestore = Buffer.from("f40300aab50640f9e00319aae1031baaa0023fd6b40f0036752600f97c3200f9", "hex");
const localSavedWindowRestore = Buffer.from(savedWindowRestore);
localSavedWindowRestore.set(Buffer.from("1f2003d5", "hex"), 20);
// App icons: with no account (User.createdAt is nil) the availability check returns
// notAvailable for every icon but Original, and the Icon pane drops those. On that
// path only, return availableByDefault (0) instead of `icon != original`. The
// temporary Optional<Date> is already destroyed; signed-in rules are unchanged.
const appIconAvailability = Buffer.from("1f040071c1010054e0031caa850000943f1f0072e0079f1a21008052", "hex");
const localAppIconAvailability = Buffer.from(appIconAvailability);
localAppIconAvailability.set(Buffer.from("00008052", "hex"), 20); // mov w0, #0 (was cset w0, ne)
// Tidy Tabs: the sidebar button shows when a LaunchDarkly rollout flag and Arc's tidyTabsEnabled preference are
// both on. LaunchDarkly is offline here, so leave only the preference, which Settings → Max controls.
const tidyTabsGate = Buffer.from("5503003695e000b0b5620591", "hex");
const localTidyTabsGate = Buffer.from(tidyTabsGate);
localTidyTabsGate.set(Buffer.from("1f2003d5", "hex"), 0); // nop (was tbz w21, #0)
// Arc marks which AI features need an account token before it builds a request. ArcMod answers these on this Mac
// (mods/local/TidyTabs.m), so they don't need one: Tidy Tabs, Tidy Tab Titles, Tidy Downloads, 5-Second Previews and
// Instant Links here, and Ask on Page at askAccount. Nothing of theirs is sent to Arc's servers. Every other feature
// keeps its requirement, and no token is made.
const tidyTabsAccount = Buffer.from("ea2b40b95f2d0071e8979f1ae9d280522925ca1a1301092a", "hex");
const localTidyTabsAccount = Buffer.from(tidyTabsAccount);
localTidyTabsAccount.set(Buffer.from("5f310071", "hex"), 4); // cmp w10, #12 (was #11): Instant Links' own bit is read too
localTidyTabsAccount.set(Buffer.from("09c08052", "hex"), 12); // mov w9, #0x600 (was #0x697)
// What earlier versions of this patch left in an installed app.
const earlierTidyTabsAccount = Buffer.from(tidyTabsAccount);
earlierTidyTabsAccount.set(Buffer.from("c9c28052", "hex"), 12); // mov w9, #0x616: only Tidy Tabs and Tidy Tab Titles
// Ask on Page asks through Arc's other client (Claude's format), which wants a token for everything but feature 5, Ask Arc.
// That one is gone; make the exception feature 2, Ask on Page.
const askAccount = Buffer.from("e85b40b91f150071f3079f1a", "hex");
const localAskAccount = Buffer.from(askAccount);
localAskAccount.set(Buffer.from("1f090071", "hex"), 4); // cmp w8, #2 (was #5)
// Ask on Page reads 3 characters of a page for each token it may use: 16,000, or 80% of what Arc thinks its model holds (200,000)
// if that's less. The agents hold about 1,000,000, so say that and leave only the 80%: about 2,400,000 characters. Arc counts
// 4 characters as a token when it fits the conversation in, so the page never pushes that out.
const askPage = Buffer.from("08d087521f0008eb08b0889a", "hex");
const localAskPage = Buffer.from(askPage);
localAskPage.set(Buffer.from("0802a052", "hex"), 0); // mov w8, #0x100000 (was #0x3e80)
// The end of the table of model sizes (0x103764d50): 200,000 for each of these four. Ask on Page's is the first.
const modelSizes = Buffer.from("400d030000000000".repeat(4), "hex");
const localModelSizes = Buffer.from(modelSizes);
localModelSizes.writeBigUInt64LE(1_000_000n, 0);
// 5-Second Previews cut the page to fit the model Arc would have asked (GPT-4o mini, 16,384 tokens). They count its tokens with a
// 3.6 MB table downloaded from OpenAI, and for a longer page keep limit / tokens characters in whole numbers: none. If counting
// fails, they keep 3. Either way too little is left and no summary is asked for. Keep the first 196,608 characters instead, uncounted.
const previewCount = Buffer.from("c11600f9c10300b4f40300aaf30301aa", "hex");
const localPreviewCount = Buffer.from(previewCount);
localPreviewCount.set(Buffer.from("1e000014", "hex"), 4); // b 0x101de83c8 (was cbz x1: only without a tokenizer)
const previewCut = Buffer.from("c18a41a960008052a720a697", "hex");
const localPreviewCut = Buffer.from(previewCut);
localPreviewCut.set(Buffer.from("6000a052", "hex"), 4); // mov w0, #0x30000 (was #3)
const earlierPreviewCut = Buffer.from(previewCut);
earlierPreviewCut.set(Buffer.from("00ee8252", "hex"), 4); // #6000, in builds of 2026-12-23
// Tidy Tab Titles: pinning a tab asks for a shorter title when a rollout flag and Arc's renamePinnedTabsEnabled
// preference are both on. As above, leave only the preference.
const tidyTitlesGate = Buffer.from("5b8732949602003680e600f000600591617600f0", "hex");
const localTidyTitlesGate = Buffer.from(tidyTitlesGate);
localTidyTitlesGate.set(Buffer.from("1f2003d5", "hex"), 4); // nop (was tbz w22, #0)
// The same check where Pin Tab (Command-D, menus) starts; the one above is for dragging a tab into the pinned area.
const tidyTitlesPinGate = Buffer.from("7a1600f97b09003660da00d000400391816a00d0", "hex");
const localTidyTitlesPinGate = Buffer.from(tidyTitlesPinGate);
localTidyTitlesPinGate.set(Buffer.from("1f2003d5", "hex"), 4); // nop (was tbz w27, #0)
// The other Max features start the same way: a rollout flag, then the switch in Settings → Max. Leave only the switch.
// mods/local/TidyTabs.m answers what they ask Arc's servers.
const flagGate = (address: bigint, original: string): Patch => {
  const before = Buffer.from(original, "hex");
  const after = Buffer.from(before);
  after.writeUInt32LE(0xd503201f, 8); // nop
  return { address, original: before, replacement: after };
};
const maxGates: readonly Patch[] = [
  flagGate(0x1002c9d04n, "e00314aa3492cb9497020036400f0290"), // Tidy Downloads (was tbz w23, #0)
  flagGate(0x10002a7b4n, "890fd69476aa00f9b8020036202402f0"), // Ask on Page (was tbz w24, #0)
  flagGate(0x1000f3bfcn, "77ead29475be00f9b7020036e01d02d0"), // Ask on Page (was tbz w23, #0)
  flagGate(0x10037d200n, "e00314aaf5c4c894b9020036a0090290"), // Ask on Page (was tbz w25, #0)
  flagGate(0x1028a04b4n, "e00313aa4838349457030036f5e900f0"), // Ask on Page (was tbz w23, #0)
  flagGate(0x10006a060n, "e00314aa5d11d59499020036202202f0"), // 5-Second Previews (was tbz w25, #0)
  flagGate(0x102936d8cn, "e00315aa12de319457080036e00318aa"), // 5-Second Previews (was tbz w23, #0)
  flagGate(0x102b1b0d0n, "0000669e8969a39780160036600ac03d"), // Instant Links: its suggestion, "plg-two" (was tbz w0, #0)
  flagGate(0x102b1b13cn, "e00314aa264d2a943c13003660d600f0"), // Instant Links: its suggestion (was tbz w28, #0)
  flagGate(0x10216c04cn, "ab25ca9779e24da9c09d003640220190"), // Instant Links: Shift-Return, "plg-two" (was tbz w0, #0)
  flagGate(0x10216c648n, "768600f97bae00f9a0f9003640220190"), // Instant Links: Shift-Return on a suggestion, "plg-two" (was tbz w0, #0)
];
// Settings → Max: Arc lists the features whose rollout flags are on (0x101f51b84 writes one byte for each, 7 for none).
// List them all, whatever the flags say: Ask on Page (0), 5-Second Previews (1), Tidy Tab Titles (2), Tidy Downloads (3),
// Tidy Tabs (5) and Instant Links (6). ChatGPT in the Command Bar (4) is always listed.
const maxFeature = (address: bigint, original: string, instruction: number): Patch => {
  const before = Buffer.from(original, "hex");
  const after = Buffer.from(before);
  after.writeUInt32LE(instruction, 12);
  // Earlier versions of this patch hid the features that needed Arc's servers.
  const hidden = Buffer.from(before);
  hidden.writeUInt32LE(0x528000e8, 12); // mov w8, #7
  const kept = Buffer.from(before);
  kept.writeUInt32LE(0xd503201f, 12); // nop
  return { address, original: before, replacement: after, earlier: [hidden, kept] };
};
const NOP = 0xd503201f;
const listed = (feature: number): number => 0x52800008 | (feature << 5); // mov w8, #feature
const maxFeatures: readonly Patch[] = [
  maxFeature(0x101f51be8n, "1f000072fc008052a800805208119c1a28830039", NOP), // Tidy Tabs: w8 is already 5
  maxFeature(0x101f51c5cn, "e00314aa5e7259947f030072e8139c1a28870039", listed(0)), // Ask on Page
  maxFeature(0x101f51cc4n, "457259947f030072fb00805268079f1a288b0039", listed(1)), // 5-Second Previews
  maxFeature(0x101f51d00n, "7e8ed2971f000072c80080520815881a08830039", listed(6)), // Instant Links
  maxFeature(0x101f51d68n, "1c7259945f0300724800805208119b1a08870039", NOP), // Tidy Tab Titles: w8 is already 2
  maxFeature(0x101f51dd4n, "bf020072e8008052690080522811881a088b0039", listed(3)), // Tidy Downloads
];
// The Command Bar's hint for a site, "Search YouTube [Tab]". For ChatGPT, Arc says "Ask ChatGPT" instead (0x1021ecc60).
// Claude and Gemini, which ArcMod adds (mods/local/CommandBarAI.m), go there too. This replaces the check that calls
// Twitter "X" with one for all three names; x22 and x20 are the name as a Swift string, which holds names this short itself.
const siteHint = Buffer.from("82ea8ed2228daef282aeccf2420ee0f2df0202eb8100005408e0fcd29f0208ebe0000054e00316aae10314aa03e0fcd2040080527df84e94a0000036e00314aa3c064f941420fcd2160b8052", "hex");
const askSiteHint = Buffer.from("62888dd222acaef282acccf2df0202ebe3a88cd2a32dadf2c32dcdf2c41243fa08c0fcd2800248fa80fcff5482ea8ed2228daef282aeccf2420ee0f2df0202eb610000541420fcd2160b8052", "hex");
// DeveloperMainMenuProvider.init (0x1001b75d8): the Developer menu is built only when ArcMod's switch turns on Arc's flag for
// outside testers, whose level (x2) leaves out most of it. Once it's built, build all of it.
const developerMenuLevel = Buffer.from("f60314aaf80302aaf30301aaf40300aa", "hex");
const fullDeveloperMenu = Buffer.from(developerMenuLevel);
fullDeveloperMenu.set(Buffer.from("38008052", "hex"), 4); // mov w24, #1 (was mov x24, x2)
// MovableWindow (0x100992b98): a click or scroll on it brings Arc in front if its content can be the main window. The little
// window of a video can, though it takes no keys, so using it from another app counted as coming back to its page. This
// asks whether it takes keys (the content's fifth function) instead of the sixth; meetings say yes, and so does the Boost editor except while it picks things on the page.
const pictureActivates = Buffer.from("f60300aab71640f9e00314aa", "hex");
const pictureStays = Buffer.from(pictureActivates);
pictureStays.set(Buffer.from("b71240f9", "hex"), 4); // ldr x23, [x21, #0x20] (was #0x28)
// Sentry: ArcMod blocks Sentry's host locally, but SentrySDK.startWithConfigureOptions: still
// spawns two SentryCrash handler threads, swizzles NSData/NSFileManager for file I/O tracing,
// writes io.sentry caches, and attaches SentryCrashScopeObserver (which JSON-encodes the full
// scope on every SentrySDK.configureScope: tag update during tab switches). Skipping the
// startWithConfigureOptions: call leaves SentryHub._client nil so configureScope:/addBreadcrumb:
// fast-return; the copied options block is still released immediately at 0x100f81aa4.
const sentryStart = Buffer.from("ecb39894e00314aae2031aaa995c9994e0031aaaedaa9894", "hex");
const disabledSentryStart = Buffer.from(sentryStart);
disabledSentryStart.set(Buffer.from("1f2003d5", "hex"), 12); // nop (was bl SentrySDK.startWithConfigureOptions:)
// AnalyticsClient.liveValue (0x100fcc068) initializes Segment (30s flush timer, disk queue, and
// tight retry loop against blocked api.segment.io) plus DatadogCore/Logs (FeatureDataStore disk
// queues and unblocked UDP NTP polling to *.datadog.pool.ntp.org). Redirect its single call from
// FUN_100fcc0b0 to Arc's built-in no-op AnalyticsClient initializer (FUN_100fcde50), which writes
// the same 0x70-byte struct of 7 (ret, nil) closures into the indirect result buffer x8.
const analyticsLiveInit = Buffer.from("ff0302d1fd7b07a9fdc30191e80300910e000094a8b201b008812e91", "hex");
const noopAnalyticsLiveInit = Buffer.from(analyticsLiveInit);
noopAnalyticsLiveInit.writeUInt32LE(branch(0x100fcc078n, 0x100fcde50n, true), 16);
// "Warn before quitting": Arc asks only when a user is signed in. The setting and the open-windows checks stay.
const quitWarning = Buffer.from("44f6cd94a80356381f0500714102005448f901f0087546f9", "hex");
const localQuitWarning = Buffer.from(quitWarning);
localQuitWarning.set(Buffer.from("1f2003d5", "hex"), 12); // nop (was b.ne: not authenticated)
// The command bar's most visited sites: Arc builds them (AppAction.indexSearchClient: Chromium's top sites and site
// engagement, local data) when its network process connects, but only if the signed-in path flagged it. Always do
// it. Arc sends the action through a Combine delay of 1 s in the same chain of effects that restores windows, so any
// delay there holds windows back (30 s left them undrawn for 30 s): send it on the next turn of the main queue
// instead. Arc then repeats it every 4 hours by itself.
const searchIndexGate = Buffer.from("497d80b9c86a69381f05007181130054", "hex");
const localSearchIndexGate = Buffer.from(searchIndexGate);
localSearchIndexGate.set(Buffer.from("1f2003d5", "hex"), 12); // nop (was b.ne: not flagged by the signed-in path)
const searchIndexDelay = Buffer.from("797a42f9e80319aa20008052a736d294", "hex");
const soonSearchIndexDelay = Buffer.from(searchIndexDelay);
soonSearchIndexDelay.set(Buffer.from("00008052", "hex"), 8); // mov w0, #0 (was #1): seconds
// Sharing a folder, a space, several tabs or a split view makes a link on The Browser Company's servers, for a signed-in
// user. Without one Arc still offers it everywhere, asks to confirm, and then nothing happens. Leave the items out where
// Arc builds each menu; Arc copies an item into its menu and then frees its own, so skipping the copy (100944cc8) is
// balanced. Share on a single tab opens the Mac's share menu and stays.
const nop = 0xd503201f;
const withInstructions = (original: Buffer, ...changes: readonly (readonly [offset: number, instruction: number])[]): Buffer => {
  const changed = Buffer.from(original);
  changes.forEach(([offset, instruction]) => changed.writeUInt32LE(instruction, offset));
  return changed;
};
const sharing: readonly Patch[] = ([
  // The address bar's button in a split view: always take the branch for "this tab isn't in one".
  [0x100078fa4n, "f40318aa68d7a294a0030036e0210290", [8, branch(0x100078facn, 0x100079020n)]],
  // "Share N Items…": build no item, as Arc does for one tab.
  [0x102e9a2d0n, "380840f91f0700f188000054e0030691", [8, nop]],
  // "Share Folder…" and the separator below it.
  [0x102e8466cn, "74a20791e10319aa95016b97e1bb0090", [8, nop]],
  [0x102e84744n, "74a20791e10319aa5f016b9760021191", [8, nop]],
  // "Share Split View…" and its separator: always take the branch Arc has for windows of a kind that has no sharing.
  [0x102e9d66cn, "f72219917c4600f974000036f7031aaa", [8, nop]],
  // The separator above "Share Space…", and the item. "Export … into Folder", which can follow it, joins the group above.
  [0x102ea9b94n, "f4e32891e1031aaa4b6c6a97f30317aa", [8, nop]],
  [0x102ea9d44n, "f4e32891e1031aaadf6b6a97e0031e91", [8, nop]],
  // "Share Split View…" in the menu of a split view's pane, and the separator above it: don't add the two to the list of
  // items. The list is already in the stack slot that the next instruction returns.
  [0x1000f59dcn, "f4230091e00315aa9e0b0794e00740f9", [8, nop]],
] as const).map(([address, bytes, change]) => {
  const original = Buffer.from(bytes, "hex");
  return { address, original, replacement: withInstructions(original, change) };
});
// Browse for Me (WindowContentViewController 0x100415508): with its tab on screen, Arc shows a view that covers the page ("Browsing for you..."),
// loads the page, and once that has loaded searches Google and asks its server, whose first answer takes the cover away. None of that search works any
// more, so the cover stayed. mods/local/BrowseForMe.m runs the search from the page and manages the cover's lifetime.
const browseSearch = Buffer.from("d90f0034f70315aaf80300aae00315aa", "hex");
const localBrowseSearch = Buffer.from(browseSearch);
// Loaded: mov w8, #1; stur w8, [x29, #-0xa0] ("is loading"); b 0x10041589c, which then does nothing (was the start of the search)
localBrowseSearch.set(Buffer.from("28008052a80316b87b000014", "hex"), 4);
const browseCoverSite = 0x1004171b0n, browseCoverBridgeAddress = 0x104153300n;
const browseCover = Buffer.from("d47640f9e00314aa0200805201ecc694", "hex");
const earlierBrowseCover = Buffer.from(browseCover);
earlierBrowseCover.writeUInt32LE(0x52800022, 8); // previously, unconditionally hide the cover
const localBrowseCover = Buffer.from(browseCover);
localBrowseCover.writeUInt32LE(0xd503201f, 8); // nop, the bridge takes only the view in x0
localBrowseCover.writeUInt32LE(branch(browseCoverSite + 12n, browseCoverBridgeAddress, true), 12);
const browseCoverBridge = Buffer.alloc(80);
const browseCoverWords = [
  0xd10043ff, 0xa9007be0, // save x0 (the cover) and LR
  0x92800020, 0x10000121, // x0 = RTLD_DEFAULT, x1 = address of the symbol
  branch(browseCoverBridgeAddress + 16n, 0x1035ad624n, true), // dlsym
  0xaa0003f0, 0xa9407be0, 0x910043ff, // restore view and LR, keep the function pointer in x16
  0xb4000050, 0xd61f0200, // if found, tail-call the native cover handler
  0x52800022, branch(browseCoverBridgeAddress + 44n, 0x1035d21c0n), // otherwise, setHidden: YES
];
browseCoverWords.forEach((word, i) => browseCoverBridge.writeUInt32LE(word, i * 4));
browseCoverBridge.write("ArcModRegisterBrowseCover", browseCoverWords.length * 4, "ascii");
// InstantLinksCandidateProvider returns Just([]) before ranking when the row is off. Its native preference stays first.
// x0-x18, SIMD and flags are dead here; C calls preserve x19-x29, and Arc saved LR at 0x102b1af6c. No Swift values move.
export const instantOpenRowSite = 0x102b1b190n, instantOpenRowBridgeAddress = 0x104153280n;
export const instantOpenRowSymbol = "ArcModShouldShowInstantOpenRow";
export const instantOpenRowOriginal = Buffer.from("da100036692241a9693201f9683601f908048052", "hex");
export const instantOpenRowReplacement = Buffer.from(instantOpenRowOriginal);
instantOpenRowReplacement.writeUInt32LE(branch(instantOpenRowSite, instantOpenRowBridgeAddress), 0);
const instantOpenRowWords = [
  0x3700005a, // tbnz w26, #0, +8: Arc's Instant Links switch
  branch(instantOpenRowBridgeAddress + 4n, 0x102b1b3a8n),
  0x92800020, 0x100000e1, // x0 = RTLD_DEFAULT (-2); adr x1, symbol (+28)
  branch(instantOpenRowBridgeAddress + 16n, 0x1035ad624n, true), // dlsym
  0xb4000060, 0xd63f0000, // missing helper keeps the row; otherwise blr x0 (ordinary C bool, no arguments)
  0x36000040, // tbz w0, #0, +8: the helper says to omit it
  branch(instantOpenRowBridgeAddress + 32n, 0x102b1b194n),
  branch(instantOpenRowBridgeAddress + 36n, 0x102b1b3a8n),
];
export const instantOpenRowBridge = Buffer.alloc(80);
instantOpenRowWords.forEach((word, i) => instantOpenRowBridge.writeUInt32LE(word, i * 4));
instantOpenRowBridge.write(instantOpenRowSymbol, instantOpenRowWords.length * 4, "ascii");
// _closeOnboardingWindow, the last thing Arc's onboarding sends, also tells the dylib: the window is ArcMod's to close. The call to the
// state's setter goes through the bridge, which makes it (x20 is still the state) and then calls the helper, if it's there. Nothing
// after the call uses a register a C function may change.
const onboardingFinishedSite = 0x1017acd80n, onboardingFinishedBridgeAddress = 0x104153200n;
const onboardingFinishedOriginal = Buffer.alloc(4), onboardingFinishedReplacement = Buffer.alloc(4);
onboardingFinishedOriginal.writeUInt32LE(branch(onboardingFinishedSite, 0x1017a9068n, true), 0);
onboardingFinishedReplacement.writeUInt32LE(branch(onboardingFinishedSite, onboardingFinishedBridgeAddress, true), 0);
const onboardingFinishedWords = [
  0xa9bf7bfd, // stp x29, x30, [sp, #-16]!
  branch(onboardingFinishedBridgeAddress + 4n, 0x1017a9068n, true),
  0x92800020, 0x100000e1, // x0 = RTLD_DEFAULT (-2); adr x1, symbol (+28)
  branch(onboardingFinishedBridgeAddress + 16n, 0x1035ad624n, true), // dlsym
  0xb4000040, 0xd63f0000, // cbz x0, +8; blr x0
  0xa8c17bfd, 0xd65f03c0, // ldp x29, x30, [sp], #16; ret
  0xd503201f,
];
const onboardingFinishedBridge = Buffer.alloc(80);
onboardingFinishedWords.forEach((word, i) => onboardingFinishedBridge.writeUInt32LE(word, i * 4));
onboardingFinishedBridge.write("ArcModOnboardingFinished", onboardingFinishedWords.length * 4, "ascii");
export const patches: readonly Patch[] = [
  ...sharing,
  ...calendarColorSites,
  { address: calendarColorBridgeAddress, original: Buffer.alloc(calendarColorBridge.length), replacement: calendarColorBridge },
  { address: instantOpenRowSite, original: instantOpenRowOriginal, replacement: instantOpenRowReplacement },
  { address: instantOpenRowBridgeAddress, original: Buffer.alloc(instantOpenRowBridge.length), replacement: instantOpenRowBridge },
  { address: 0x10011b520n, original: searchIndexGate, replacement: localSearchIndexGate },
  { address: 0x10011b55cn, original: searchIndexDelay, replacement: soonSearchIndexDelay },
  { address: 0x100231130n, original: quitWarning, replacement: localQuitWarning },
  { address: 0x10186b3b0n, original: onboarding, replacement: localOnboarding },
  { address: 0x1017abb7cn, original: finishOnboarding, replacement: localFinishOnboarding },
  { address: onboardingFinishedSite, original: onboardingFinishedOriginal, replacement: onboardingFinishedReplacement },
  { address: onboardingFinishedBridgeAddress, original: Buffer.alloc(onboardingFinishedBridge.length), replacement: onboardingFinishedBridge },
  { address: windowAddress, original: Buffer.from("000080d2678f8697f40300aa08805ff8081940f9e00316aa21008052e20314aa00013fd61f04007101070054", "hex"), replacement: localWindow },
  { address: littleArcDecisionSite, original: littleArcDecisionOriginal, replacement: littleArcDecisionReplacement },
  { address: littleArcReplaceSite - 12n, original: littleArcReplaceOriginal, replacement: littleArcReplaceReplacement },
  { address: littleArcCloseSite - 16n, original: littleArcCloseOriginal, replacement: littleArcCloseReplacement },
  { address: littleArcFrameSite - 16n, original: littleArcFrameOriginal, replacement: littleArcFrameReplacement },
  { address: littleArcBridgeAddress, original: Buffer.alloc(littleArcBridge.length), replacement: littleArcBridge },
  { address: savedIconsSite, original: savedIconsOriginal, replacement: savedIconsReplacement },
  { address: savedIconsBridgeAddress, original: Buffer.alloc(savedIconsBridge.length), replacement: savedIconsBridge },
  { address: 0x1001af7e8n, original: externalURL, replacement: localExternalURL },
  { address: 0x100dab520n, original: storableFormatting, replacement: compactFormatting },
  { address: 0x10143425cn, original: launchDarklyConfig, replacement: offlineLaunchDarklyConfig },
  { address: 0x10031caf4n, original: newTab, replacement: localNewTab },
  { address: 0x101f5f79cn, original: settingsCloudStatus, replacement: localSettingsCloudStatus },
  { address: 0x100313cd0n, original: menuValidation, replacement: localMenuValidation },
  { address: 0x100000000n + BigInt(shortcutBridgeOffset), original: Buffer.alloc(shortcutBridge.length), replacement: shortcutBridge },
  { address: 0x102a3add4n, original: closeUserPresence, replacement: localCloseUserPresence },
  { address: 0x100000000n + BigInt(localCloseBridgeOffset), original: Buffer.alloc(localCloseBridge.length), replacement: localCloseBridge },
  { address: 0x102ab2f34n, original: savedWindowRestore, replacement: localSavedWindowRestore },
  { address: 0x101dd7c60n, original: tidyTabsAccount, replacement: localTidyTabsAccount, earlier: [earlierTidyTabsAccount] },
  { address: 0x101da2f04n, original: askAccount, replacement: localAskAccount },
  { address: 0x102127e50n, original: askPage, replacement: localAskPage },
  { address: 0x103764d80n, original: modelSizes, replacement: localModelSizes },
  { address: 0x101de834cn, original: previewCount, replacement: localPreviewCount },
  { address: 0x101de83c8n, original: previewCut, replacement: localPreviewCut, earlier: [earlierPreviewCut] },
  ...maxGates,
  { address: 0x102a98a74n, original: tidyTitlesPinGate, replacement: localTidyTitlesPinGate },
  { address: 0x10290c86cn, original: tidyTitlesGate, replacement: localTidyTitlesGate },
  { address: 0x1029ce544n, original: tidyTabsGate, replacement: localTidyTabsGate },
  ...maxFeatures,
  { address: 0x1021ecca8n, original: siteHint, replacement: askSiteHint },
  { address: 0x1004156a4n, original: browseSearch, replacement: localBrowseSearch },
  { address: browseCoverSite, original: browseCover, replacement: localBrowseCover, earlier: [earlierBrowseCover] },
  { address: browseCoverBridgeAddress, original: Buffer.alloc(browseCoverBridge.length), replacement: browseCoverBridge },
  { address: 0x100992bd4n, original: pictureActivates, replacement: pictureStays },
  { address: 0x1001b75f8n, original: developerMenuLevel, replacement: fullDeveloperMenu },
  { address: 0x101eee7dcn, original: appIconAvailability, replacement: localAppIconAvailability },
  { address: 0x100f81a90n, original: sentryStart, replacement: disabledSentryStart },
  { address: 0x100fcc068n, original: analyticsLiveInit, replacement: noopAnalyticsLiveInit },
  ...boostsPatches,
  ...documentsPatches,
  ...updateCardPatches,
  ...readerRowPatches,
  ...welcomeCardPatches,
];

export const patchLocalMode = (source: Buffer): Buffer => {
  const image = Buffer.from(source);
  if (image.length < 32 || image.readUInt32LE(0) !== 0xfeedfacf || image.readUInt32LE(4) !== 0x100000c) {
    throw new Error("local-mode patch requires a thin arm64 Mach-O");
  }
  const commandEnd = 32 + image.readUInt32LE(20);
  if (commandEnd > image.length) throw new Error("truncated Mach-O load commands");
  if (commandEnd > shortcutBridgeOffset) throw new Error("Mach-O load commands overlap the local shortcut bridge");
  const segments: { readonly address: bigint; readonly length: bigint; readonly offset: bigint }[] = [];
  let commandOffset = 32;
  for (let i = 0; i < image.readUInt32LE(16); i++) {
    if (commandOffset + 8 > commandEnd) throw new Error("truncated Mach-O load command");
    const command = image.readUInt32LE(commandOffset);
    const size = image.readUInt32LE(commandOffset + 4);
    if (size < 8 || commandOffset + size > commandEnd) throw new Error("invalid Mach-O load command size");
    if (command === 0x19) {
      if (size < 72) throw new Error("truncated segment command");
      const name = image.subarray(commandOffset + 8, commandOffset + 24).toString().replace(/\0.*$/, "");
      const address = image.readBigUInt64LE(commandOffset + 24);
      const length = image.readBigUInt64LE(commandOffset + 48);
      if (name === "__TEXT") segments.push({ address, length, offset: image.readBigUInt64LE(commandOffset + 40) });
    }
    commandOffset += size;
  }
  patches.forEach((patch) => {
    const segment = segments.find((s) => patch.address >= s.address && patch.address + BigInt(patch.original.length) <= s.address + s.length);
    if (!segment) throw new Error("local-mode function is not mapped to file-backed __TEXT");
    const fileOffset = Number(segment.offset + patch.address - segment.address);
    if (fileOffset + patch.original.length > image.length) throw new Error("local-mode function extends beyond file");
    const current = image.subarray(fileOffset, fileOffset + patch.original.length);
    if (current.equals(patch.replacement)) return;
    if (!current.equals(patch.original) && !patch.earlier?.some((bytes) => current.equals(bytes))) throw new Error(`Arc local-mode fingerprint mismatch at 0x${patch.address.toString(16)}; refusing to patch this version`);
    image.set(patch.replacement, fileOffset);
  });
  return image;
};

if (import.meta.main) {
  const file = Bun.argv[2];
  // ArcMod builds and their staging copies (tools/build-paths.ts), never another app.
  const names = ["ArcMod", "ArcModValidation", "ArcModPreview"];
  const candidate = file?.match(/\/\.?ArcModAgent-([a-z][a-z0-9]*(?:-[a-z0-9]+)*)(?:\.staging)?\.app\/Contents\/MacOS\/Arc$/)?.[1];
  if (candidate && candidate.length <= 32) names.push(`ArcModAgent-${candidate}`);
  const allowed = names.flatMap((name) => [finalApp(name), stagedApp(name)].map((app) => join(app, "Contents/MacOS/Arc")));
  if (!file || !allowed.some((path) => realpathSync(file) === join(path))) throw new Error("patch only an ArcMod build executable");
  writeFileSync(file, patchLocalMode(readFileSync(file)));
  console.log("local mode: onboarding disabled, local windows and single Little Arc enabled; performance: compact state JSON, LaunchDarkly offline; account state unchanged");
}
