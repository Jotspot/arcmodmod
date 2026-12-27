// The Swift in ArcMod.dylib (mods/local/BoostStore.swift, EaselStore.swift, LocalLibrary.swift and the reader's): compiled on its own, then linked with the Objective-C by clang.
import { mkdirSync } from "node:fs";
import { dirname, join } from "node:path";

const run = (cmd: readonly string[]): string => {
  const result = Bun.spawnSync([...cmd], { stdout: "pipe", stderr: "pipe" });
  if (result.exitCode !== 0) throw new Error(`${cmd.slice(0, 3).join(" ")} failed:\n${result.stderr.toString().trim()}`);
  return result.stdout.toString().trim();
};

/** What clang needs to link it: the object file, and where the Swift libraries that every Mac has are described. */
export const swiftObject = (root: string): readonly string[] => {
  const object = join(root, "build/ArcModStores.o");
  mkdirSync(dirname(object), { recursive: true });
  const target = "arm64-apple-macos13.0";
  run(["xcrun", "swiftc", "-O", "-parse-as-library", "-warnings-as-errors", "-swift-version", "5", "-whole-module-optimization", "-module-name", "ArcModStores", "-target", target,
    "-emit-object", join(root, "mods/local/BoostStore.swift"), join(root, "mods/local/EaselStore.swift"), join(root, "mods/local/LocalLibrary.swift"),
    ...["ReaderPage", "ReaderThemes", "ReaderPanel"].map((name) => join(root, `mods/local/${name}.swift`)), "-o", object]);
  const toolchain = dirname(dirname(run(["xcrun", "--find", "swiftc"])));
  return [object, "-L", join(run(["xcrun", "--show-sdk-path"]), "usr/lib/swift"), "-L", join(toolchain, "lib/swift/macosx"), "-Wl,-rpath,/usr/lib/swift"];
};
