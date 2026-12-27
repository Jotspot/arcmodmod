#!/usr/bin/env bun
// Tests notes and Easels with Arc's real code and editor, taken from the installed ArcMod: a copy of it, with mods/local/Easels.test.m in place of ArcMod.dylib. No window
// is shown: the test runs as the copy is loaded, before any of Arc's code, and the copy's own start is written over, so it can't open by accident.
//   bun tools/test-easels.ts [folder for pictures]
import { closeSync, mkdirSync, mkdtempSync, openSync, readFileSync, readSync, rmSync, writeFileSync, writeSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { patchLocalMode } from "./patch-local-mode";

const root = join(import.meta.dir, "..");
const app = process.env.ARCMOD_APP ?? "/Applications/ArcMod.app";
const folder = mkdtempSync(join(tmpdir(), "arcmod-easels-"));
const copy = join(folder, "Easels.app");
const program = join(copy, "Contents/MacOS/Arc");
const library = join(copy, "Contents/Frameworks/ArcMod.dylib");
const run = (cmd: readonly string[], cwd = root): string => {
  const result = Bun.spawnSync([...cmd], { cwd, stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${cmd.slice(0, 3).join(" ")} failed:\n${result.stderr.toString()}`);
  return result.stdout.toString().trim();
};

/** The program's first instructions become exit(0). */
const lock = (path: string): void => {
  const file = openSync(path, "r+");
  try {
    const header = Buffer.alloc(32768);
    readSync(file, header, 0, header.length, 0);
    let at = 32;
    let entry = -1;
    for (let i = header.readUInt32LE(16); i > 0; i -= 1) {
      if (header.readUInt32LE(at) === 0x80000028) entry = Number(header.readBigUInt64LE(at + 8)); // LC_MAIN
      at += header.readUInt32LE(at + 4);
    }
    if (entry <= 0) throw new Error("the program's start wasn't found");
    const quit = Buffer.alloc(12);
    [0xd2800000, 0xd2800030, 0xd4001001].forEach((word, i) => quit.writeUInt32LE(word, i * 4));
    writeSync(file, quit, 0, quit.length, entry);
  } finally {
    closeSync(file);
  }
};

try {
  run(["cp", "-Rc", app, copy]);
  // Its signature is of the app as it was. Signed again as a loose file, it's only itself.
  run(["rm", "-rf", join(copy, "Contents/_CodeSignature")]);
  run(["plutil", "-replace", "CFBundleIdentifier", "-string", "wtf.arcmod.easels.validation", join(copy, "Contents/Info.plist")]);
  writeFileSync(program, patchLocalMode(readFileSync(program))); // as in this checkout, whatever the installed one has
  lock(program);
  run(["mv", program, join(folder, "Arc")]);
  run(["codesign", "-f", "-s", "-", join(folder, "Arc")]);
  run(["mv", join(folder, "Arc"), program]);

  const target = "arm64-apple-macos13.0";
  run(["xcrun", "swiftc", "-O", "-parse-as-library", "-warnings-as-errors", "-swift-version", "5", "-whole-module-optimization", "-module-name", "EaselsTest", "-target", target, "-emit-object",
    "mods/local/EaselStore.swift", "mods/local/LocalLibrary.swift", "mods/local/Easels.test.swift", "-o", join(folder, "store.o")]);
  const toolchain = join(run(["xcrun", "--find", "swiftc"]), "../..");
  run(["clang", "-target", target, "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-DARCMOD_EASELS_TEST", "-dynamiclib", "mods/local/Easels.test.m", join(folder, "store.o"), "-framework", "AppKit",
    "-L", join(run(["xcrun", "--show-sdk-path"]), "usr/lib/swift"), "-L", join(toolchain, "lib/swift/macosx"), "-Wl,-rpath,/usr/lib/swift", "-install_name", "@executable_path/../Frameworks/ArcMod.dylib",
    "-compatibility_version", "1.0.0", "-current_version", "1.0.0", "-o", library]);
  run(["codesign", "-f", "-s", "-", library]);

  const home = join(folder, "home");
  mkdirSync(home);
  const pictures = process.argv[2];
  if (pictures !== undefined) mkdirSync(pictures, { recursive: true });
  const test = Bun.spawn([program], { stdout: "inherit", stderr: "inherit", timeout: 50_000,
    env: { PATH: process.env.PATH, TMPDIR: tmpdir(), HOME: home, CFFIXED_USER_HOME: home, ...(pictures === undefined ? {} : { ARCMOD_PICTURES: resolve(pictures) }) } });
  process.exitCode = (await test.exited) === 0 ? 0 : 1;
  if (test.signalCode !== null) console.log(`FAIL it stopped: ${test.signalCode}`);
} finally {
  rmSync(folder, { recursive: true, force: true });
}
