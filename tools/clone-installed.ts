// An agent session's app when Arc 1.168.0 isn't on this Mac (the installed Arc has moved on, and this checkout has no bin/):
// a clone of the installed ArcMod, which is that Arc already patched, under the session's own bundle ID and data folder.
// Nothing from ArcMod's profile is copied, and the installed app is only read.
import { existsSync, readdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import type { SessionIdentity } from "./agent-session";
import { stagedApp, swapInStagedApp } from "./build-paths";

const run = (command: readonly string[]): string => {
  const result = Bun.spawnSync([...command], { stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")}\n${result.stderr.toString()}`);
  return result.stdout.toString().trim();
};

export const cloneInstalled = (source: string, session: SessionIdentity): void => {
  if (session.agent === undefined) throw new Error("only agent sessions can be cloned from the installed ArcMod");
  const out = stagedApp(session.appName);
  const plist = join(out, "Contents/Info.plist");
  rmSync(out, { recursive: true, force: true });
  run(["cp", "-cR", source, out]);
  if (run(["plutil", "-extract", "CFBundleVersion", "raw", plist]) !== "88413") throw new Error(`${source} isn't built from Arc 1.168.0 (88413)`);
  // CFBundleName decides the data folder, and the bundle ID the settings and that no real Keychain item is used.
  run(["plutil", "-replace", "CFBundleIdentifier", "-string", session.bundleId, plist]);
  run(["plutil", "-replace", "CFBundleName", "-string", session.appName, plist]);
  run(["plutil", "-replace", "CFBundleDisplayName", "-string", session.displayName, plist]);
  run(["plutil", "-replace", "ArcModAgentSession", "-string", session.agent, plist]);
  Bun.spawnSync(["plutil", "-remove", "ArcModKeychain", plist], { stdout: "ignore", stderr: "ignore" });
  // The name given with Rename App…, and the import window, belong to the everyday ArcMod.
  const resources = join(out, "Contents/Resources");
  readdirSync(resources).filter((name) => name.endsWith(".lproj")).forEach((name) => rmSync(join(resources, name, "InfoPlist.strings"), { force: true }));
  rmSync(join(out, "Contents/Helpers/ArcMod Import.app"), { recursive: true, force: true });
  run(["xattr", "-cr", out]);
  run(["codesign", "--force", "--sign", "-", "--timestamp=none", out]);
  run(["codesign", "--verify", "--deep", "--strict", out]);
  if (!existsSync(join(out, "Contents/Frameworks/ArcMod.dylib"))) throw new Error(`${source} has no ArcMod.dylib`);
  swapInStagedApp(session.appName);
};
