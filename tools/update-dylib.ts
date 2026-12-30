#!/usr/bin/env bun
// Fast-path: recompiles ArcMod.dylib (with all mods/local/* tweaks) and updates
// an already-installed /Applications/ArcMod.app in place, preserving its ArcCore.framework.
//
//   bun tools/update-dylib.ts [App.app]
//   bun tools/update-dylib.ts Copy.app --release v1.0.0 --repo owner/name
//
// The second makes a copy to share: nothing from this Mac in it (its paths, its certificate), and updates from that
// repository's releases instead of upstream's (mods/local/ReleaseSource.h).

import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, chmodSync, rmSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { homedir } from "node:os";
import { parseArgs } from "node:util";
import { patchLocalMode } from "./patch-local-mode";
import { buildImportApp } from "./build-import-app";
import { runningAt } from "./build-paths";
import { servicePolicyHeader } from "./service-policy";
import { shortcutPolicyHeader } from "./shortcut-policy";
import { writeAgentsHeader } from "./agents-files";
import { swiftObject } from "./swift-object";

const root = join(import.meta.dir, "..");
const { values: flags, positionals } = parseArgs({ args: Bun.argv.slice(2), options: { release: { type: "string" }, repo: { type: "string" } }, allowPositionals: true });
const installed = resolve(positionals[0] ?? "/Applications/ArcMod.app");
const { release, repo } = flags;
if ((release === undefined) !== (repo === undefined)) throw new Error("--release and --repo go together.");
if (release !== undefined && !/^v\d+\.\d+\.\d+$/.test(release)) throw new Error(`--release needs a version like v1.0.0, not ${release}`);
if (repo !== undefined && !/^[A-Za-z0-9-]+\/[A-Za-z0-9._-]+$/.test(repo)) throw new Error(`--repo needs owner/name, not ${repo}`);
if (release !== undefined && dirname(installed) === "/Applications") throw new Error("--release is for a copy, not the app in Applications.");

if (!existsSync(join(installed, "Contents/Frameworks/ArcMod.dylib"))) {
  throw new Error(`${installed} has no ArcMod.dylib. Pass an installed ArcMod.app path.`);
}

const requireClosed = (): void => {
  if (runningAt(installed).length > 0) throw new Error(`${installed} is running, so nothing was changed. Quit it and run this again.`);
};
requireClosed();

const run = (cmd: string[]): void => {
  const proc = Bun.spawnSync(cmd, { stdout: "inherit", stderr: "inherit" });
  if (proc.exitCode !== 0) {
    throw new Error(`command failed (${proc.exitCode}): ${cmd.join(" ")}`);
  }
};

mkdirSync(join(root, "build"), { recursive: true });
writeFileSync(join(root, "build/ArcModServiceHosts.h"), servicePolicyHeader);
writeFileSync(join(root, "build/ArcModShortcutPolicy.h"), shortcutPolicyHeader);
await writeAgentsHeader();

const builtDylib = join(root, "build/ArcMod.dylib");
console.log("==> Compiling ArcMod.dylib...");
run([
  "clang", "-dynamiclib", "-arch", "arm64", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
  "-mmacosx-version-min=13.0",
  "-framework", "AppKit", "-framework", "CoreServices", "-framework", "WebKit", "-framework", "QuartzCore", "-framework", "AVFoundation", "-framework", "CoreMedia", "-framework", "UniformTypeIdentifiers", "-framework", "PDFKit", "-framework", "UserNotifications",
  "-I", join(root, "build"), ...(release === undefined ? [`-DARCMOD_TOOLS=${JSON.stringify(join(root, "tools"))}`] : []), // where AgentTools.m finds the MCP server
  "-install_name", "@executable_path/../Frameworks/ArcMod.dylib",
  "-o", builtDylib,
  join(root, "mods/hello/ArcMod.m"),
  join(root, "mods/local/Launch.m"),
  join(root, "mods/local/ServicePolicy.m"),
  join(root, "mods/local/ShortcutPolicy.m"),
  join(root, "mods/local/TidyTabs.m"),
  join(root, "mods/local/SafariStreaming.m"), join(root, "mods/local/StreamingLayers.m"), join(root, "mods/local/CommandLinks.m"),
  join(root, "mods/local/ArcSidebar.m"), join(root, "mods/local/BrowserActions.m"),
  join(root, "mods/local/ExtensionIconFix.m"), join(root, "mods/local/CommandBarAI.m"), join(root, "mods/local/MaxPane.m"), join(root, "mods/local/MemberCard.m"), join(root, "mods/local/CardShare.m"), join(root, "mods/local/NamePage.m"), join(root, "mods/local/SiteMenuScroll.m"), join(root, "mods/local/InstantLinks.m"), join(root, "mods/local/InstantOpenRow.m"), join(root, "mods/local/BrowseForMe.m"), join(root, "mods/local/LiveCalendar.m"), join(root, "mods/local/CalendarColors.m"), join(root, "mods/local/AskPage.m"), join(root, "mods/local/PageText.m"), join(root, "mods/local/HoverPages.m"), join(root, "mods/local/HoverShift.m"), join(root, "mods/local/AgentTools.m"), join(root, "mods/local/WarmAgent.m"), join(root, "mods/local/BrowserImport.m"), join(root, "mods/local/CustomIcon.m"), join(root, "mods/local/Onboarding.m"), join(root, "mods/local/Curtain.m"), join(root, "mods/local/ReleaseSource.m"), join(root, "mods/local/AutoPicture.m"), join(root, "mods/local/ClipImage.m"), join(root, "mods/local/UpdateCard.m"), join(root, "mods/local/UpdateWarning.m"), join(root, "mods/local/LowData.m"), join(root, "mods/local/AddressNote.m"), join(root, "mods/local/Reader.m"), join(root, "mods/local/AddressRoutes.m"), join(root, "mods/local/Agents.m"), join(root, "mods/local/AgentProcesses.m"), join(root, "mods/local/AgentSidebar.m"), join(root, "mods/local/ThemeRoom.m"), join(root, "mods/local/Boosts.m"), join(root, "mods/local/GiftArc.m"), join(root, "mods/local/Notes.m"), join(root, "mods/local/Easels.m"),
  ...swiftObject(root),
]);

// Everything happens in a copy, which then takes the app's place in one step. If the app is opened while its own files are
// being changed, its signature doesn't match them, macOS refuses it the Keychain without asking, and the engine throws away
// every extension and cookie it can no longer read (2026-12-23).
const work = mkdtempSync(join(dirname(installed), ".arcmod-update-"));
process.on("exit", () => rmSync(work, { recursive: true, force: true }));
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.on(signal, () => process.exit(1));
const app = join(work, basename(installed));
const targetDylib = join(app, "Contents/Frameworks/ArcMod.dylib");
run(["cp", "-cRp", installed, app]);

console.log(`==> Updating a copy of ${installed}...`);
copyFileSync(builtDylib, targetDylib);

// Patches to Arc's executable added since the app was built. Each one checks the bytes it replaces.
const executable = join(app, "Contents/MacOS/Arc");
const current = readFileSync(executable);
const patched = patchLocalMode(current);
if (!patched.equals(current)) {
  console.log("==> Patching Arc's executable...");
  writeFileSync(`${executable}.new`, patched);
  chmodSync(`${executable}.new`, 0o755);
  renameSync(`${executable}.new`, executable);
}

// What the copy is, for its update check. Upstream's installer would put upstream's app in place of a shared copy.
const info = join(app, "Contents/Info.plist");
for (const key of ["ArcModAddonVersion", "ArcModAddonRepository", "ArcModLocalTweaks"]) Bun.spawnSync(["plutil", "-remove", key, info], { stdout: "ignore", stderr: "ignore" });
if (release !== undefined && repo !== undefined) {
  run(["plutil", "-insert", "ArcModAddonVersion", "-string", release, info]);
  run(["plutil", "-insert", "ArcModAddonRepository", "-string", repo, info]);
  Bun.spawnSync(["plutil", "-remove", "ArcModRepository", info], { stdout: "ignore", stderr: "ignore" });
  rmSync(join(app, "Contents/Resources/arcmod-install.sh"), { force: true });
  // Its own Update button's script instead: it runs the new release's installer (tools/build-addon.ts).
  writeFileSync(join(app, "Contents/Resources/arcmod-addon-install.sh"), readFileSync(join(root, "site/addon-update.sh"), "utf8").replaceAll("__REPO__", repo));
} else {
  // Built for this Mac: which Arc Mod Mod its source is (resources/arcmodmod.json), so its releases are checked too.
  const ours = JSON.parse(readFileSync(join(root, "resources/arcmodmod.json"), "utf8")) as { readonly version: string; readonly repository: string };
  run(["plutil", "-insert", "ArcModAddonVersion", "-string", ours.version, info]);
  run(["plutil", "-insert", "ArcModAddonRepository", "-string", ours.repository, info]);
  run(["plutil", "-insert", "ArcModLocalTweaks", "-bool", "YES", info]);
}

// Older builds came with an icon of ArcMod's own. Arc's is still in the app. The icon chosen in Settings → Icon is on the app's
// folder, which signing doesn't allow, so it's taken off here and put back once the app is signed.
rmSync(join(app, "Icon\r"), { force: true });
const importApp = join(app, "Contents/Helpers/ArcMod Import.app");
const oldIcons = [app, importApp].filter((bundle) => existsSync(join(bundle, "Contents/Resources/ArcModIcon.icns")));
for (const bundle of oldIcons) {
  const plist = join(bundle, "Contents/Info.plist");
  if (bundle === app) run(["plutil", "-replace", "CFBundleIconName", "-string", "AppIcon", plist]);
  else copyFileSync(join(app, "Contents/Resources/AppIcon.icns"), join(bundle, "Contents/Resources/AppIcon.icns"));
  run(["plutil", "-replace", "CFBundleIconFile", "-string", "AppIcon", plist]);
  rmSync(join(bundle, "Contents/Resources/ArcModIcon.icns"));
}

// The import window is a small app of its own. It takes a few seconds to build, so only when it's older than its source, or to share.
const importer = join(importApp, "Contents/MacOS/arc-importer");
const importSources = ["mods/import/ImportWindow.swift", "tools/build-import-app.ts", "tools/import-arc-data.ts", "tools/import-browser-data.ts", "tools/arc-sidebar.ts", "tools/arc-source.ts", "tools/running-browser.ts"];
const newImport = existsSync(importer) && (release !== undefined || importSources.some((source) => statSync(join(root, source)).mtimeMs > statSync(importer).mtimeMs));
if (newImport) {
  console.log("==> Building the import window...");
  buildImportApp(dirname(importApp), join(app, "Contents/Resources/AppIcon.icns"));
}

// The same choice as tools/build-mod.ts: macOS knows an ad hoc app only by the hash of that one build, so "Always Allow" for
// the Keychain would end with every update. With this Mac's own certificate it carries over. Test copies stay ad hoc.
const output = (cmd: string[]): string => Bun.spawnSync(cmd).stdout.toString().trim();
const everyday = output(["defaults", "read", join(app, "Contents/Info.plist"), "CFBundleIdentifier"]) === "company.thebrowser.Browser.mod";
const certificate = (): string | undefined =>
  /\b([0-9A-F]{40}) "Apple Development: /.exec(output(["security", "find-identity", "-v", "-p", "codesigning"]))?.[1];
const identity = release !== undefined ? "-" : process.env.ARCMOD_SIGN_IDENTITY || (everyday ? certificate() : undefined) || "-";
console.log(`==> Re-signing ArcMod.dylib and ArcMod.app (${identity === "-" ? "ad hoc" : "with this Mac's Apple Development certificate"})...`);
run(["xattr", "-cr", app]);
for (const path of [targetDylib, ...(newImport ? [importer] : []), ...(newImport || oldIcons.includes(importApp) ? [importApp] : []), app]) run(["codesign", "--force", "--sign", identity, "--timestamp=none", path]);
run(["codesign", "--verify", "--strict", app]);

// The Dock remembers the icon the app had when it was replaced, and shows that one whenever ArcMod isn't running. So the chosen one has to be on it by then.
const chosenIcon = join(installed, "Icon\r");
if (release === undefined && existsSync(chosenIcon)) {
  const flag = Bun.spawnSync(["xattr", "-px", "com.apple.FinderInfo", installed]).stdout.toString().replace(/\s/g, "");
  if (flag !== "") {
    run(["cp", "-p", chosenIcon, join(app, "Icon\r")]);
    Bun.spawnSync(["xattr", "-d", "com.apple.quarantine", join(app, "Icon\r")], { stderr: "ignore" });
    run(["xattr", "-wx", "com.apple.FinderInfo", flag, app]);
  }
}

if (release !== undefined) {
  // Nothing that names this Mac's user may leave it: the home folder, or a certificate (it has their name and email).
  const personal = [...new Bun.Glob("**/*").scanSync({ cwd: app, dot: true, onlyFiles: true, followSymlinks: false })].filter((file) => {
    const bytes = readFileSync(join(app, file));
    return bytes.includes(homedir()) || bytes.includes("Apple Development: ");
  });
  if (personal.length > 0) throw new Error(`not fit to share, so nothing was changed. These have this Mac's home folder or certificate in them:\n  ${personal.join("\n  ")}`);
}

requireClosed();
const previous = join(work, "previous.app");
renameSync(installed, previous);
try {
  renameSync(app, installed);
} catch (error) {
  renameSync(previous, installed);
  throw error;
}

console.log("==> Done! You can relaunch ArcMod now.");
