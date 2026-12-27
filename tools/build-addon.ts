#!/usr/bin/env bun
// Makes a release of the tweaks: install.sh, uninstall.sh and addon.tar.xz, to upload to a GitHub release tagged with --release.
//   bun tools/build-addon.ts --release v1.0.0 --repo owner/name --dmg <upstream's ArcMod-arm64.dmg> --sha256 <its checksum>
//                            [--out build/addon] [--keep <folder>]   (--keep leaves both apps there, for tests)
//
// It opens upstream's DMG, runs tools/update-dylib.ts --release on a copy, and packs what that changed: whole files, keys in
// Info.plist, and the changed bytes of Arc's executable. Arc itself and the engine aren't in the add-on; site/install-addon.sh
// gets them from upstream's release. Neither app is opened, and the installed ArcMod isn't used.
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { patchLocalMode } from "./patch-local-mode";

const root = join(import.meta.dir, "..");
const { values: flags } = parseArgs({ args: Bun.argv.slice(2), options: { release: { type: "string" }, repo: { type: "string" }, dmg: { type: "string" }, sha256: { type: "string" }, out: { type: "string" }, keep: { type: "string" } } });
const { release, repo, dmg, sha256 } = flags;
if (release === undefined || repo === undefined || dmg === undefined || sha256 === undefined) throw new Error("--release, --repo, --dmg and --sha256 are all needed.");
const out = resolve(flags.out ?? join(root, "build/addon"));

const run = (command: readonly string[], cwd = root): string => {
  const result = Bun.spawnSync([...command], { cwd, stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")}\n${result.stderr.toString()}`);
  return result.stdout.toString();
};
const hash = (data: Uint8Array): string => new Bun.CryptoHasher("sha256").update(data).digest("hex");
if (hash(readFileSync(dmg)) !== sha256.toLowerCase()) throw new Error(`${dmg} doesn't have that checksum`);

const work = mkdtempSync(join(tmpdir(), "arcmod-addon-"));
const volume = join(work, "volume");
let mounted = false;
process.on("exit", () => {
  if (mounted) Bun.spawnSync(["hdiutil", "detach", "-quiet", volume]);
  rmSync(work, { recursive: true, force: true });
});

const apps = flags.keep === undefined ? work : resolve(flags.keep);
const original = join(apps, "original/ArcMod.app");
const finished = join(apps, "finished/ArcMod.app");
if (existsSync(original) || existsSync(finished)) throw new Error(`${apps} already has apps in it`);
[dirname(original), dirname(finished)].forEach((folder) => mkdirSync(folder, { recursive: true }));
console.log("==> Copying upstream's ArcMod out of its DMG...");
run(["hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", volume, resolve(dmg)]);
mounted = true;
run(["ditto", "--noqtn", join(volume, "ArcMod.app"), original]);
run(["cp", "-cRp", original, finished]);
console.log("==> Adding the tweaks to a copy...");
run([process.execPath, join(root, "tools/update-dylib.ts"), finished, "--release", release, "--repo", repo]);

// --- what changed
const EXECUTABLE = "Contents/MacOS/Arc", INFO = "Contents/Info.plist", IMPORT = "Contents/Helpers/ArcMod Import.app/";
const special = (file: string): boolean => file === EXECUTABLE || file === INFO || file.startsWith("Contents/_CodeSignature/") || file === "Icon\r";
const files = (app: string): readonly string[] =>
  [...new Bun.Glob("**/*").scanSync({ cwd: app, dot: true, onlyFiles: true, followSymlinks: false })].filter((file) => !special(file)).toSorted();
const before = new Map(files(original).map((file) => [file, hash(readFileSync(join(original, file)))]));
const after = new Map(files(finished).map((file) => [file, hash(readFileSync(join(finished, file)))]));
// The import window is an app with a signature of its own, so it goes as a whole.
const changed = [...after].filter(([file, sum]) => before.get(file) !== sum || file.startsWith(IMPORT)).map(([file]) => file);
const removed = [...[...before.keys()].filter((file) => !after.has(file) && !file.startsWith(IMPORT)), IMPORT.slice(0, -1)];
// Every other file, so an installed ArcMod can stand in for the download. The names Rename App… writes may differ.
const same = [...before].filter(([file, sum]) => after.get(file) === sum && !file.startsWith(IMPORT) && !file.endsWith(".lproj/InfoPlist.strings"));
if ([...changed, ...removed, ...same.map(([file]) => file)].some((file) => /[\n\r\\]/.test(file))) throw new Error("a file name the installer can't read");

const plist = (app: string): Record<string, unknown> => JSON.parse(run(["plutil", "-convert", "json", "-o", "-", join(app, INFO)])) as Record<string, unknown>;
const [oldInfo, newInfo] = [plist(original), plist(finished)];
const info = [...new Set([...Object.keys(oldInfo), ...Object.keys(newInfo)])].toSorted().flatMap((key) => {
  const value = newInfo[key];
  if (JSON.stringify(oldInfo[key]) === JSON.stringify(value)) return [];
  if (value === undefined) return [`${key}\tremove\t-`];
  if (typeof value === "boolean") return [`${key}\tbool\t${value ? "YES" : "NO"}`];
  if (typeof value === "string" && value !== "" && !/[\t\n]/.test(value)) return [`${key}\tstring\t${value}`];
  throw new Error(`Info.plist: can't pack ${key}`);
});

// --- Arc's executable
const source = readFileSync(join(original, EXECUTABLE));
const patched = patchLocalMode(source);
const codeStart = 32 + source.readUInt32LE(20);
const signatureOffset = (): number => {
  for (let at = 32, i = 0; i < source.readUInt32LE(16); i++) {
    if (source.readUInt32LE(at) === 0x1d) return source.readUInt32LE(at + 8);
    at += source.readUInt32LE(at + 4);
  }
  throw new Error("Arc's executable isn't signed");
};
const codeEnd = signatureOffset();
const ranges: { readonly start: number; end: number }[] = [];
for (let i = 0; i < source.length; i++) {
  if (source[i] === patched[i]) continue;
  const last = ranges.at(-1);
  // Close ones together: each range is a run of dd.
  if (last && i - last.end < 64) last.end = i + 1;
  else ranges.push({ start: i, end: i + 1 });
}
if (patched.length !== source.length || ranges.some(({ start, end }) => start < codeStart || end > codeEnd)) throw new Error("the patches change more than Arc's code");
const bytes = (image: Buffer): Buffer => Buffer.concat(ranges.map(({ start, end }) => image.subarray(start, end)));

// --- the two files to upload
console.log("==> Packing...");
const pack = join(work, "addon");
changed.forEach((file) => {
  mkdirSync(dirname(join(pack, "files", file)), { recursive: true });
  copyFileSync(join(finished, file), join(pack, "files", file));
});
const lines = (all: readonly string[]): string => all.map((line) => `${line}\n`).join("");
writeFileSync(join(pack, "removed"), lines(removed));
writeFileSync(join(pack, "info"), lines(info));
writeFileSync(join(pack, "base.sha256"), lines(same.map(([file, sum]) => `${sum}  ${file}`)));
writeFileSync(join(pack, "ranges"), lines(ranges.map(({ start, end }) => `${start} ${end - start}`)));
writeFileSync(join(pack, "original"), bytes(source));
writeFileSync(join(pack, "patched"), bytes(patched));
mkdirSync(out, { recursive: true });
const archive = join(out, "addon.tar.xz");
run(["tar", "--no-xattrs", "--no-mac-metadata", "--uid", "0", "--gid", "0", "--uname", "", "--gname", "", "-cJf", archive, "-C", pack, "."]);

const base = newInfo["ArcModVersion"];
if (typeof base !== "string" || !/^v\d+\.\d+\.\d+$/.test(base)) throw new Error(`upstream's DMG isn't a release: ${String(base)}`);
const engine = run(["plutil", "-extract", "CFBundleShortVersionString", "raw", join(original, "Contents/Frameworks/ArcCore.framework/Versions/A/Resources/Info.plist")]).trim();
const names: Readonly<Record<string, string>> = {
  REPO: repo, RELEASE: release, BASE: base, BASE_SHA: sha256.toLowerCase(), ADDON_SHA: hash(readFileSync(archive)),
  ENGINE_MAJOR: String(Number.parseInt(engine, 10)), CODE_START: String(codeStart), CODE_END: String(codeEnd),
  CODE_SHA: hash(source.subarray(codeStart, codeEnd)), PATCHED_SHA: hash(patched.subarray(codeStart, codeEnd)),
};
const installer = readFileSync(join(root, "site/install-addon.sh"), "utf8").replace(/__([A-Z]+(?:_[A-Z]+)*)__/g, (_, name: string) => {
  const value = names[name];
  if (value === undefined) throw new Error(`install-addon.sh: no value for ${name}`);
  return value;
});
writeFileSync(join(out, "install.sh"), installer, { mode: 0o755 });
copyFileSync(join(root, "site/uninstall.sh"), join(out, "uninstall.sh"));

console.log(`\nThe tweaks ${release}, on ArcMod ${base} (engine ${engine}):`);
[archive, join(out, "install.sh"), join(out, "uninstall.sh")].forEach((file) => console.log(`  ${basename(file).padEnd(14)} ${(statSync(file).size / 1e6).toFixed(2)} MB`));
console.log(`  ${changed.length} files, ${removed.length} replaced or removed, ${info.length} settings in Info.plist, ${ranges.length} places in Arc's executable (${bytes(patched).length} bytes)`);
