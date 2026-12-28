#!/usr/bin/env bun
// Checks ArcMod's own views and the engine swap without opening ArcMod or showing a window: two small programs, each in a bundle
// of its own with links to the installed app's artwork. They play no sound.
//   bun tools/test-views.ts [folder for the pictures]
import { mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { servicePolicyHeader } from "./service-policy";
import { shortcutPolicyHeader } from "./shortcut-policy";
import { swiftObject } from "./swift-object";

const root = join(import.meta.dir, "..");
const local = join(root, "mods/local");
const resources = "/Applications/ArcMod.app/Contents/Resources";
const work = mkdtempSync(join(tmpdir(), "arcmod-views-"));
process.on("exit", () => rmSync(work, { recursive: true, force: true }));
const pictures = resolve(process.argv[2] ?? join(work, "pictures"));
mkdirSync(pictures, { recursive: true });
mkdirSync(join(root, "build"), { recursive: true });
writeFileSync(join(root, "build/ArcModServiceHosts.h"), servicePolicyHeader);
writeFileSync(join(root, "build/ArcModShortcutPolicy.h"), shortcutPolicyHeader);

const sources = readdirSync(local).filter((file) => file.endsWith(".m") && !file.endsWith(".test.m")).map((file) => join(local, file));
const test = async (name: string, files: readonly string[], args: readonly string[]): Promise<boolean> => {
  const contents = join(work, `${name}.app/Contents`);
  mkdirSync(join(contents, "MacOS"), { recursive: true });
  mkdirSync(join(contents, "Resources"));
  for (const bundle of ["ARC_AuthFeature.bundle", "ARC_WelcomeToArcFeature.bundle", "ARCClients_BaseAssets.bundle"]) symlinkSync(join(resources, bundle), join(contents, "Resources", bundle));
  writeFileSync(join(contents, "Info.plist"), `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>company.thebrowser.Browser.mod.${name}.validation</string>
<key>CFBundleName</key><string>${name}</string><key>CFBundleExecutable</key><string>${name}</string><key>CFBundlePackageType</key><string>APPL</string>
<key>ArcModBuildEngine</key><string>arc-engine</string><key>LSUIElement</key><true/></dict></plist>`);
  const executable = join(contents, "MacOS", name);
  const frameworks = ["AppKit", "CoreServices", "WebKit", "QuartzCore", "AVFoundation", "CoreMedia", "UniformTypeIdentifiers", "PDFKit", "UserNotifications"].flatMap((framework) => ["-framework", framework]);
  const compile = Bun.spawn(["clang", "-arch", "arm64", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-Wno-unused-function", "-mmacosx-version-min=13.0", ...frameworks,
    "-I", join(root, "build"), "-iquote", local, "-o", executable, ...files], { stderr: "inherit" });
  if (await compile.exited !== 0) return false;
  const run = Bun.spawn([executable, ...args], { stdout: "pipe", stderr: "pipe" });
  const [output, errors, code] = await Promise.all([new Response(run.stdout).text(), new Response(run.stderr).text(), run.exited]);
  console.log(`== ${name}\n${output.trim()}`);
  if (code !== 0) console.log(errors.trim());
  return code === 0;
};

const passed = await Promise.all([
  test("ArcModViewsTest", [join(local, "Views.test.m"), ...sources, ...swiftObject(root)], [pictures]),
  test("ArcModSwapTest", [join(local, "EngineSwap.test.m"), join(local, "SafariStreaming.m"), join(local, "StreamingLayers.m")], []),
]);
if (passed.includes(false)) process.exit(1);
if (process.argv[2] !== undefined) console.log(`pictures in ${pictures}`);
