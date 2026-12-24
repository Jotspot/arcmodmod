#!/usr/bin/env bun
// Builds and runs mods/local/TidyTabs.test.m and WarmAgent.test.m with fake CLIs, each in a scratch folder. No model is called.
// --live asks the real Codex and Antigravity three small, made-up questions each instead, and prints how long they took.
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, join } from "node:path";

const root = join(import.meta.dir, "..");
const compile = ["clang", "-arch", "arm64", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-framework", "Foundation"];

const check = async (source: string, extra: readonly string[]): Promise<string> => {
  const scratch = mkdtempSync(join(tmpdir(), "arcmod-tidy-"));
  // The program's settings are named after it, in the real home folder. A new name each time keeps runs apart.
  const name = basename(scratch);
  const run = async (command: readonly string[], environment: Readonly<Record<string, string>> = {}): Promise<string> => {
    const child = Bun.spawn([...command], { stdout: "pipe", stderr: "pipe", env: { ...process.env, ...environment } });
    const [output, errors, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
    if (code !== 0) throw new Error(`${output}${errors}\n${source} failed (exit ${code})`);
    return output;
  };
  try {
    const tools = join(scratch, "tools");
    const temporary = join(scratch, "tmp");
    const home = join(scratch, "home");
    [tools, temporary, home].forEach((folder) => mkdirSync(folder));
    const test = join(scratch, name);
    await run([...compile, "-DARCMOD_TIDY_TEST", "-o", test, ...[source, ...extra].map((file) => join(root, "mods/local", file))]);
    return await run([test], { ARCMOD_TIDY_TEST_TOOLS: tools, ARCMOD_TIDY_TEST_HOME: home, TMPDIR: temporary, CFFIXED_USER_HOME: home });
  } finally {
    rmSync(scratch, { recursive: true, force: true });
    Bun.spawnSync(["defaults", "delete", name], { stdout: "ignore", stderr: "ignore" });
    rmSync(join(homedir(), "Library/Preferences", `${name}.plist`), { force: true }); // `defaults` leaves an empty file
  }
};

if (process.argv.includes("--live")) {
  const scratch = mkdtempSync(join(tmpdir(), "arcmod-warm-"));
  try {
    const built = Bun.spawnSync([...compile, "-o", join(scratch, "live"), join(root, "mods/local/WarmAgent.test.m")], { stderr: "inherit" });
    if (!built.success) throw new Error("the live check didn't build");
    Bun.spawnSync([join(scratch, "live")], { stdout: "inherit", stderr: "inherit", env: { ...process.env, ARCMOD_WARM_LIVE: "1" } });
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
} else {
  // --warm: only the second, which takes a few seconds rather than half a minute.
  const tests = process.argv.includes("--warm") ? [] : [check("TidyTabs.test.m", ["WarmAgent.m"])];
  const results = await Promise.allSettled([...tests, check("WarmAgent.test.m", [])]);
  for (const result of results) console.log(result.status === "fulfilled" ? result.value : String(result.reason));
  if (results.some((result) => result.status === "rejected")) process.exitCode = 1;
}
