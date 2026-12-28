#!/usr/bin/env bun
// Tests Agents from the ⌘J box to the page and back: the real web view, bridge, relay and page scripts, with headless Chrome in place of the
// engine (mods/local/Agents.test.m) and a CLI that only plays Claude Code (agents/tests/fake-claude.mjs). Nothing is shown, and no plan is used.
//   bun tools/test-agents.ts [folder for pictures]
import { spawn, type Subprocess } from "bun";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { writeAgentsHeader } from "./agents-files";

const root = join(import.meta.dir, "..");
const pictures = process.argv[2];
const folder = realpathSync(mkdtempSync(join(tmpdir(), "arcmod-agents-")));
const memory = join(folder, "memory");
mkdirSync(memory);
if (pictures !== undefined) mkdirSync(pictures, { recursive: true });
let failed = 0;
const check = (name: string, right: boolean, saw?: unknown): void => {
  if (!right) failed += 1;
  console.log(`${right ? "ok  " : "FAIL"} ${name}${right || saw === undefined ? "" : `: ${JSON.stringify(saw)?.slice(0, 900)}`}`);
};

const pages: Record<string, string> = {
  "/shop": `<title>Kettle Shop</title><h1>Kettles</h1><p>The blue kettle costs 24 pounds.</p>
    <form action="/bought" id="form"><label>Name <input name="who"></label><label>Password <input type="password" value="hunter2"></label><button>Buy now</button></form>
    <a href="/more" target="_blank">More kettles</a> <button type="button" onclick="alert('Only two left'); this.textContent = 'Checked'">Check stock</button>
    <button type="button" id="trust" onclick="this.textContent = event.isTrusted ? 'Real click' : 'Fake click'">Test click</button>
    <iframe src="/frame" width="400" height="120"></iframe><p style="margin-top: 1500px">The very end</p>`,
  "/frame": `<title>Delivery</title><p>Delivery takes three days.</p><button onclick="this.textContent = 'Chosen'">Choose delivery</button>`,
  "/more": "<title>More Kettles</title><p>The red kettle costs 30 pounds.</p>",
  "/bought": "<title>Thanks</title><p>Your kettle is on its way.</p>",
  "/other": "<title>Teapots</title><p>A teapot costs 12 pounds.</p>",
};
const server = Bun.serve({
  port: 0, hostname: "127.0.0.1",
  fetch: (request) => {
    const page = pages[new URL(request.url).pathname];
    return new Response(page ?? "", { status: page === undefined ? 404 : 200, headers: { "Content-Type": "text/html; charset=utf-8" } });
  },
});
const site = `http://127.0.0.1:${server.port}`;

await writeAgentsHeader();
const compiled = Bun.spawnSync(["clang", "-arch", "arm64", "-mmacosx-version-min=14.5", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-Wno-arc-performSelector-leaks", "-Wno-undeclared-selector",
  "-DARCMOD_AGENTS_TEST", "-I", "build", "-iquote", "mods/local", "-framework", "AppKit", "-framework", "WebKit", "-framework", "PDFKit", "-framework", "QuartzCore", "-framework", "UserNotifications",
  "mods/local/Agents.m", "mods/local/AgentSidebar.m", "mods/local/ThemeRoom.m", "mods/local/AgentProcesses.m", "mods/local/Agents.test.m", "-o", join(folder, "agents-test")], { cwd: root, stderr: "inherit" });
if (compiled.exitCode !== 0) throw new Error("the test program doesn't compile");

const cli = join(folder, "claude");
writeFileSync(cli, `#!/bin/sh\nexec node "${join(root, "agents/tests/fake-claude.mjs")}" "${memory}" "$@"\n`);
chmodSync(cli, 0o755);

const profile = join(folder, "chrome");
const chrome = spawn(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run", "--use-mock-keychain",
  "--window-size=1300,760", `${site}/shop`], { stdout: "ignore", stderr: "pipe" });
let app: Subprocess<"pipe", "pipe", "pipe"> | undefined;

const finish = async (): Promise<void> => {
  app?.kill();
  chrome.kill();
  await chrome.exited;
  await server.stop(true);
  rmSync(folder, { recursive: true, force: true });
};

const linesOf = async function* (stream: ReadableStream<Uint8Array>): AsyncGenerator<string> {
  const decoder = new TextDecoder();
  let rest = "";
  for await (const piece of stream) {
    rest += decoder.decode(piece, { stream: true });
    const lines = rest.split("\n");
    rest = lines.pop() ?? "";
    yield* lines;
  }
};

try {
  let address = "";
  for await (const line of linesOf(chrome.stderr)) {
    address = /ws:\/\/\S+/.exec(line)?.[0] ?? "";
    if (address !== "") break;
  }
  const program = spawn([join(folder, "agents-test"), folder, address], { stdin: "pipe", stdout: "pipe", stderr: "pipe", env: { ...process.env, CFFIXED_USER_HOME: folder, HOME: folder } });
  app = program;
  const waiting = new Map<number, (value: unknown) => void>();
  let count = 0;
  const ready = Promise.withResolvers<void>();
  void (async () => {
    for await (const line of linesOf(program.stdout)) {
      const said = JSON.parse(line) as { id?: number; value?: unknown; ready?: boolean };
      if (said.ready === true) ready.resolve();
      else if (said.id !== undefined) waiting.get(said.id)?.(said.value);
    }
  })();
  const native: string[] = [];
  void (async () => {
    for await (const line of linesOf(program.stderr)) native.push(line);
  })();
  void program.exited.then((code) => { if (code !== 0 && code !== 143) ready.reject(new Error(`the program ended (${code}): ${native.slice(-5).join("\n")}`)); });
  const ask = async (what: string, text = "", data?: unknown): Promise<unknown> => {
    count += 1;
    const id = count;
    const answer = new Promise<unknown>((resolve) => waiting.set(id, resolve));
    program.stdin.write(`${JSON.stringify({ id, do: what, text, data })}\n`);
    void program.stdin.flush();
    return await Promise.race([answer, Bun.sleep(15000).then(() => `no answer to ${what}`)]);
  };
  const js = async (text: string): Promise<unknown> => await ask("js", text);
  const until = async (test: () => Promise<boolean>, seconds = 12): Promise<boolean> => {
    for (const end = Date.now() + seconds * 1000; Date.now() < end; await Bun.sleep(100)) if (await test()) return true;
    return false;
  };
  const text = async (selector: string): Promise<string> => String(await js(`return [...document.querySelectorAll(${JSON.stringify(selector)})].map((each) => each.innerText ?? each.textContent).join("\\n")`));
  const picture = async (name: string): Promise<void> => {
    if (pictures === undefined) return;
    // Animations stand still where nothing is on screen, some of them at their first, unseen frame.
    await js(`if (!document.getElementById("still")) { const still = document.createElement("style"); still.id = "still"; still.textContent = "* { animation: none !important; transition: none !important; }"; document.head.append(still); }`);
    await Bun.sleep(300);
    await ask("picture", join(pictures, `${name}.png`));
  };
  const send = async (box: string, words: string, task = false): Promise<unknown> => await js(`
    const input = document.querySelector("${box} .za-input textarea, ${box} textarea.za-input, ${box} textarea");
    input.focus(); input.value = ${JSON.stringify(words)}; input.dispatchEvent(new InputEvent("input", { bubbles: true }));
    input.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", metaKey: ${task}, bubbles: true, cancelable: true }));`);

  await ready.promise;
  await until(async () => (await ask("front", "/shop")) === true);

  // MARK: the box
  interface Slide { seen: number; moves: boolean; glass: string; round: number }
  const slide = async (): Promise<Slide> => (await ask("slide")) as Slide;
  await ask("press", "ask");
  check("⌘J opens the box", await until(async () => (await js(`return !!document.querySelector("#agents-quick")`)) === true), native.slice(-5));
  check("its panel is a card on the window", ((await ask("panel")) as { mode: string; child: boolean }).mode === "card", await ask("panel"));
  check("it slides up, and is seen", await until(async () => { const now = await slide(); return now.moves && now.seen === 1; }, 3), await slide());
  const shape = (await js(`const box = document.querySelector("#agents-quick"); return [box.offsetWidth, box.offsetHeight, parseFloat(getComputedStyle(box).borderRadius), document.documentElement.classList.contains("za-glass")]`)) as [number, number, number, boolean];
  const glass = await slide();
  check("Liquid Glass is right behind it", !shape[3] || (glass.glass === `{{24, 24}, {${shape[0]}, ${shape[1]}}}` && glass.round === shape[2]), [glass, shape]);
  await picture("1-box");
  await send("#agents-quick", "Hello there");
  check("an answer comes", await until(async () => (await text("#agents-quick")).includes("You said:")), await text("#agents-quick"));
  await picture("2-answer");
  check("nothing in the box is over anything else", (await js(`
    const parts = [...document.querySelector("#agents-quick").children].filter((each) => each.offsetHeight > 0).map((each) => each.getBoundingClientRect());
    return parts.length > 2 && parts.every((each, at) => at === 0 || each.top >= parts[at - 1].bottom - 0.5)`)) === true);
  check("an icon opens it in the chat", (await js(`const button = document.querySelector("#agents-quick .za-to-chat"); return !!button.querySelector("svg") && button.getAttribute("aria-label").startsWith("Open in chat")`)) === true);
  await ask("dark", "no");
  await picture("2-light");
  await ask("press", "ask");
  check("⌘J again opens the chat", await until(async () => (await js(`return !document.querySelector("#agents-sidebar").hidden && !document.querySelector("#agents-quick")`)) === true));
  interface Inside { inside: boolean; right: number; frame: number; wide: number; edge: number; chat: string; page: string }
  interface Side { folder: string[]; hidden: string[]; faces: { tab: string; pose: string }[]; front: string; rows: number; at: number; tall: number; name: number; tiles: string[]; bare: number[]; closed: string[] }
  const inside = async (): Promise<Inside> => (await ask("inside")) as Inside;
  const side = async (): Promise<Side> => (await ask("side")) as Side;
  const windowPicture = async (name: string): Promise<void> => { if (pictures !== undefined) await ask("window", join(pictures, `${name}.png`)); };
  const placed = await inside();
  check("the chat is a card inside Arc's window", placed.inside && placed.right === 8 && placed.frame === 8 && placed.wide === 1300 - 240 - 8 - 380 - 8, placed);
  interface Gap { seen: number; off: number; color: number[]; hole: number; same: boolean; right: number }
  const gap = async (color = ""): Promise<Gap> => (await ask("gap", color)) as Gap;
  for (const [name, color] of [["blue", "0.55 0.64 0.85"], ["red", "0.86 0.35 0.3"], ["dark green", "0.1 0.3 0.2"]] as const) {
    const now = await gap(color);
    check(`the gap is the space's own ${name}`, now.seen > 500 && now.off === 0 && now.same && Math.abs(now.color[0]! - Number(color.split(" ")[0])) < 0.15, now);
  }
  await ask("arc edges");
  check("also after Arc sets its frame anew", (await gap("0.55 0.64 0.85")).off === 0, await gap());
  await ask("edge", "-14");
  await Bun.sleep(700);
  const moved = await inside();
  check("Arc can change its frame meanwhile", moved.inside && moved.frame === 22 && moved.right >= 6 && moved.right <= 22, moved);
  await ask("edge", "0");
  await ask("press", "chat");
  check("closed, the page has its room back", await until(async () => { const now = await inside(); return !now.inside && now.edge === 0 && now.wide === 1300 - 240 - 8; }), await inside());
  check("and the theme is as Arc has it", (await gap()).right === 8 && (await gap()).hole === -4, await gap());
  await ask("press", "chat");
  check("and it opens again", await until(async () => (await inside()).inside));
  check("the face in the chat has a shape", (await js(`return [...document.querySelectorAll(".za-face path")].every((each) => (each.getAttribute("d") ?? "").length > 5)`)) === true);

  // MARK: reading
  await send("#agents-sidebar", 'use snapshot {}');
  check("it reads the page and its frame", await until(async () => { const said = await text("#agents-sidebar"); return said.includes("24 pounds") && said.includes("three days"); }), await text("#agents-sidebar"));
  check("a password is never read", !(await text("#agents-sidebar")).includes("hunter2"));
  await send("#agents-sidebar", 'use screenshot {}');
  check("it sees the page", await until(async () => /image\/jpeg \d{4,}/.test(await text("#agents-sidebar"))), (await text("#agents-sidebar")).slice(-300));
  await send("#agents-sidebar", "markdown");
  check("Markdown is drawn", await until(async () => (await js(`return !!document.querySelector("#agents-sidebar strong") && !!document.querySelector("#agents-sidebar table")`)) === true));
  check("and nothing in it runs or loads", (await js(`return !window.pwned && ![...document.querySelectorAll("#agents-sidebar .za-transcript img")].some((each) => /example/.test(each.src)) && !document.querySelector('a[href^="javascript"]')`)) === true);
  await picture("3-chat");
  const bar = await js("return (() => { const said = document.querySelector('#agents-sidebar .za-transcript'); return [document.documentElement.classList.contains('za-bars'), said.offsetWidth - said.clientWidth, said.scrollHeight > said.clientHeight]; })()");
  check("scroll bars that always show are slim in the chat", JSON.stringify(bar) === "[true,8,true]", bar);

  const starts = (): string[] => readFileSync(join(memory, "starts.jsonl"), "utf8").trim().split("\n");
  await send("#agents-sidebar", 'do [["start_task", {}], ["finish", {"summary": "Handed over."}]]');
  check("a chat hands over to a task by itself", await until(async () => starts().some((each) => each.includes("mcp__arcmod__finish"))), (await text("#agents-sidebar")).slice(-400));

  // MARK: a task
  const steps = async (all: unknown[]): Promise<void> => {
    await js(`document.querySelector('#agents-sidebar [aria-label^="New"], #agents-sidebar .za-new')?.click()`);
    await Bun.sleep(300);
    await send("#agents-sidebar", `do ${JSON.stringify(all)}`, true);
    await Bun.sleep(600);
  };
  const openChat = async (): Promise<boolean> => {
    if (!(await inside()).inside) await ask("press", "chat");
    return await until(async () => (await inside()).inside, 5);
  };
  await steps([
    ["snapshot", { tab: "user" }],
    ["click", { tab: "user", ref: "@Test click" }], ["snapshot", { tab: "user" }],
    ["click", { tab: "user", ref: "@Choose delivery" }], ["snapshot", { tab: "user" }],
    ["click", { tab: "user", ref: "@Check stock" }], ["snapshot", { tab: "user" }],
    ["type", { tab: "user", ref: "@Name", text: "Ann" }],
    ["type", { tab: "user", ref: "@Password", text: "secret" }],
    ["click", { tab: "user", ref: "@More kettles" }],
    ["tab_open", { url: `${site}/other` }],
    ["tabs_list", {}],
    ["wait_for", { tab: "user", text: "never there", seconds: 3 }],
    ["finish", { summary: "All of it is done." }],
  ]);
  check("handed over with ⌘↩, its chat stays beside the page", (await inside()).inside);
  // One of its tabs gives its row to the folder; the rows of the others are hidden.
  const whole = (now: Side): boolean => now.folder.length >= 3 && now.at >= 0 && now.hidden.length === now.folder.length - 2 && now.tall === now.folder.length * 40 && now.bare.length === 0;
  check("its tabs are in a folder in Arc's list, in one's place", await until(async () => whole(await side()), 25), await side());
  const during = await side();
  check("the folder's name starts where other tabs' do, not where one with a speaker does", during.name === 36, during);
  check("the face is on the user's own tab", during.faces.length === 1 && during.faces[0]?.tab === during.front && !during.hidden.includes(during.front), during);
  await picture("9-working");
  await windowPicture("9-window");
  const icons = (await ask("icons")) as { sizes: number[]; face: boolean; off: number };
  check("site icons are as small as Arc's", icons.sizes.length >= 2 && icons.sizes.every((each) => each <= 16), icons);
  check("the folder's icon has the face in the middle of its front", icons.face && icons.off < 0.6, icons);
  await ask("reload");
  check("drawn anew by Arc, the list still has it", await until(async () => whole(await side()), 0.3), await side());
  await ask("fold");
  check("a press on it folds it", await until(async () => { const now = await side(); return now.folder.length === 1 && now.tall === 40 && now.bare.length === 0; }, 3), await side());
  await windowPicture("8-folded");
  const shut = (await ask("icons")) as typeof icons;
  check("also when the folder is shut", shut.face && shut.off < 0.6, shut);
  await ask("fold");
  check("and opens it again", await until(async () => whole(await side()), 3), await side());
  await ask("press", "chat");
  // Its own words are in the message too.
  const over = await until(async () => (await text("#agents-sidebar")).split("All of it is done.").length > 2, 25);
  const results = readFileSync(join(memory, "results.txt"), "utf8");
  check("a task runs to its end", over, results.slice(-1500));
  check("a click is a real one", results.includes("Real click") && !results.includes("Fake click"), results.slice(0, 1500));
  check("it clicks in a frame", results.includes("Chosen"));
  check("an alert doesn't hold it up", results.includes("The page said: “Only two left”") && results.includes("Checked"), results.slice(-2500));
  check("it types", (await ask("page", `document.querySelector("[name=who]").value`)) === "Ann");
  check("nothing goes into a password", (await ask("page", `document.querySelector("[type=password]").value`)) === "hunter2");
  const open = (await ask("pages")) as string[];
  check("it opens tabs", results.includes("12 pounds") && open.some((each) => each.endsWith("/other")), open);
  check("a link to a new tab opens in one", open.some((each) => each.endsWith("/more")), [open, results.slice(-1500)]);
  check("the page can't see the bar or the face", (await ask("page", `document.documentElement.outerHTML.includes("arcmod") || "arcmodAgents" in window`)) === false);
  const after = await side();
  check("done, the folder stays", after.folder.length >= 3, after);
  check("and the face goes once it's been seen", await until(async () => (await side()).faces.length === 0, 8), await side());
  check("the chat can be opened again", await openChat());
  await ask("dark", "no");
  await picture("4-task");
  await ask("dark", "yes");
  await picture("5-dark");
  await ask("dark", "no");
  const settings = (await ask("settings")) as { title: string; own: boolean };
  const inSettings = async (code: string): Promise<unknown> => await ask("settings.js", code);
  check("its settings are in a window of their own", settings.own && (await until(async () => String(await inSettings("return document.body.innerText")).includes("Who answers"))), settings);
  check("Handle with Claude is off to begin with", (await inSettings(`return [...document.querySelectorAll(".za-setting")].find((each) => each.innerText.includes("Gmail")).querySelector("input").checked`)) === false);
  if (pictures !== undefined) await ask("settings.picture", join(pictures, "6-settings.png"));
  await ask("rank", "codex,claude,agy");
  check("a new first agent in Max answers here", await until(async () => (await inSettings(`return document.querySelectorAll("select")[1].options[0].text`)) === "First in Settings → Max (Codex)", 3), await inSettings(`return document.querySelectorAll("select")[1].options[0].text`));
  await ask("rank", "agy,-codex,claude");
  check("one that's off in Max isn't offered", await until(async () => (await inSettings(`return [...document.querySelectorAll("select")[1].options].map((each) => each.value).join()`)) === "auto,claude,agy", 3), await inSettings("return document.body.innerText"));
  check("and the chat follows at once", await until(async () => (await js(`return Services.prefs.getStringPref("agents.provider.off", "")`)) === "codex", 3));
  await ask("rank", "claude,codex,agy");
  const choose = async (look: string): Promise<unknown> => await inSettings(`const select = document.querySelector("select"); select.value = "${look}"; select.dispatchEvent(new Event("change")); return select.value`);
  await choose("dark");
  check("the chat can be dark always", await until(async () => (await ask("look")) === "NSAppearanceNameDarkAqua", 3), await ask("look"));
  await choose("light");
  check("or light", await until(async () => (await ask("look")) === "NSAppearanceNameAqua", 3), await ask("look"));

  // MARK: taking over, and what is left behind
  check("⌘↩ is ours while a finished task's chat is there", await until(async () => (await ask("armed", "enter")) === true, 5));
  check("wherever in the window the keyboard is", (await ask("command-return")) === true);
  check("⌘↩ on a finished task closes the chat", await until(async () => !(await inside()).inside, 5));
  check("and its tabs, with their folder", await until(async () => { const now = await side(); return now.folder.length === 0 && now.hidden.length === 0 && now.rows === 1 && now.closed.length >= 2; }, 8), await side());
  // MARK: from the Command Bar, on a favorite, and the folder's cross
  await ask("tell", "assign", { text: `do ${JSON.stringify([["tab_open", { url: `${site}/other` }], ["wait_for", { tab: "t1", text: "never there", seconds: 30 }]])}` });
  check("⌘↩ in the Command Bar opens the chat too", await until(async () => (await inside()).inside, 6));
  check("its folder comes with its first tab", await until(async () => { const now = await side(); return now.folder.length === 2 && now.hidden.length === 0 && now.bare.length === 0; }, 12), await side());
  await windowPicture("10-command-bar");
  await ask("cross");
  check("the folder's cross stops it and closes its tabs", await until(async () => { const now = await side(); return now.folder.length === 0 && now.rows === 1 && now.bare.length === 0; }, 12), await side());
  await ask("favorite", "favorite-two");
  const tiles = (await side()).tiles;
  await windowPicture("11-favorite");
  check("on a favorite the face is on that one alone", tiles.length === 1 && tiles[0] === "favorite-two", tiles);
  await ask("favorite");
  await openChat();
  await steps([["snapshot", { tab: "user" }], ["wait_for", { tab: "user", text: "never there", seconds: 30 }], ["finish", { summary: "Too late" }]]);
  const armed = await until(async () => Boolean(await ask("armed", "stop")) && readFileSync(join(memory, "results.txt"), "utf8").split("snapshot>").length > 6, 8);
  await ask("tell", "key", { name: "stop" });
  await openChat();
  check("⌘. takes over", armed && (await until(async () => /driving|Hand Back/i.test(await text("#agents-sidebar")), 6)), (await text("#agents-sidebar")).slice(-500));
  await picture("7-driving");
  await ask("tell", "key", { name: "enter" });
  check("⌘↩ hands back", await until(async () => !/Hand Back/i.test(await text("#agents-sidebar")), 6), (await text("#agents-sidebar")).slice(-400));
  const running = (): number => Bun.spawnSync(["pgrep", "-f", memory]).stdout.toString().trim().split("\n").filter(Boolean).length;
  check("a CLI runs", running() > 0);
  const kept = readdirSync(join(folder, "Library/Application Support"), { recursive: true }).map(String);
  check("chats are kept in its folder", kept.some((each) => /chats\/.+\.json$/.test(each)), kept);
  const log = starts().join("\n");
  check("the CLI gets none of its own tools", log.includes('"--tools",""') && log.includes("--strict-mcp-config"));
  await ask("off");
  const left = await side();
  check("turned off, nothing is left in Arc's window", left.folder.length === 0 && left.faces.length === 0 && left.hidden.length === 0 && !(await inside()).inside && (await inside()).edge === 0, left);
  check("turning it off ends the CLIs", await until(async () => running() === 0, 5), running());
  console.log(native.filter((line) => /agents?( sidebar)?:/.test(line)).slice(-10).join("\n"));
} catch (error) {
  check("the test itself", false, error instanceof Error ? error.message : error);
} finally {
  await finish();
}
console.log(failed === 0 ? "All passed" : `${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
