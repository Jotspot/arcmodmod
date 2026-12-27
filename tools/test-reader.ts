// The reader's script in headless Chrome, asked as Reader.m asks it: in a world of its own, on a page whose security policy allows no styles or scripts of ours.
// Usage: bun tools/test-reader.ts [folder for pictures]
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const root = join(import.meta.dir, ".."), work = mkdtempSync(join(tmpdir(), "arcmod-reader-")), pictures = process.argv[2];
let failures = 0;
const check = (name: string, good: boolean): void => {
  console.log(`${good ? "ok     " : "FAILED "} ${name}`);
  if (!good) failures++;
};

writeFileSync(join(work, "main.swift"), `import Foundation
var prefs = ReaderPrefs(); let first = Reader.enter(prefs); prefs.theme = .calm; prefs.mode = .dark
print(String(decoding: try! JSONEncoder().encode(["script": Reader.script, "enter": first, "calm": Reader.configure(prefs), "leave": Reader.leave, "readable": Reader.readable, "showing": Reader.showing]), as: UTF8.self))`);
const built = Bun.spawnSync(["xcrun", "swiftc", join(work, "main.swift"), join(root, "mods/local/ReaderPage.swift"), join(root, "mods/local/ReaderThemes.swift"), "-o", join(work, "scripts")]);
if (!built.success) throw new Error(built.stderr.toString());
const js = JSON.parse(Bun.spawnSync([join(work, "scripts")]).stdout.toString()) as Record<string, string>;

const prose = (n: number): string => `<p>Paragraph ${n}. ${"The harbor was quiet that morning, and the boats had not yet gone out. ".repeat(6)}</p>`;
const article = `<!doctype html><title>Tab</title><style nonce="page">body{margin:0;background:#fde;}main{font:15px Verdana}nav,aside{background:#cbf;padding:20px}main{width:600px;margin:auto}</style>
<nav>Home News Sport</nav><aside><p>Subscribe now to our newsletter, it is full of things that you will not want to read at all.</p></aside>
<main><h1>The harbor</h1>${Array.from({ length: 12 }, (_, n) => prose(n)).join("")}</main><footer>All rights reserved</footer>`;
const feed = `<!doctype html><title>Feed</title>${Array.from({ length: 20 }, (_, n) => `<div><h2>Story ${n}</h2><p><a href="#">Read what happened in story ${n} today</a></p></div>`).join("")}`;
const site = Bun.serve({ port: 0, fetch: (request) => new Response(new URL(request.url).pathname === "/feed" ? feed : article, { headers: { "content-type": "text/html; charset=utf-8",
  "content-security-policy": "default-src 'none'; style-src 'nonce-page'; script-src 'none'; require-trusted-types-for 'script'" } }) });

const chrome = Bun.spawn(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${join(work, "profile")}`, "--no-first-run", "--window-size=1000,800", "about:blank"], { stdout: "ignore", stderr: "pipe" });
try {
  let text = "";
  const reader = chrome.stderr.getReader();
  while (!/ws:\/\/\S+/.test(text)) {
    const { value, done } = await reader.read();
    if (done) throw new Error("Chrome didn't start");
    text += new TextDecoder().decode(value);
  }
  const port = new URL(/ws:\/\/\S+/.exec(text)?.[0] ?? "").port;
  const tabs = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()) as { type: string; webSocketDebuggerUrl: string }[];
  const socket = new WebSocket(tabs.find((tab) => tab.type === "page")?.webSocketDebuggerUrl ?? "");
  await new Promise((resolve) => socket.addEventListener("open", resolve));
  const waiting = new Map<number, (result: any) => void>();
  socket.addEventListener("message", (message) => { const data = JSON.parse(String(message.data)); waiting.get(data.id)?.(data.result ?? {}); });
  let id = 0;
  const send = (method: string, params: object = {}): Promise<any> => new Promise((resolve) => { waiting.set(++id, resolve); socket.send(JSON.stringify({ id, method, params })); });
  const open = async (path: string): Promise<void> => { await send("Page.navigate", { url: `http://127.0.0.1:${site.port}${path}` }); await Bun.sleep(700); };
  // As Run() in Reader.m does: the world is asked for by name every time.
  const ask = async (expression: string, script = true): Promise<unknown> => {
    const frame = (await send("Page.getFrameTree")).frameTree.frame.id;
    const { executionContextId } = await send("Page.createIsolatedWorld", { frameId: frame, worldName: "ArcModReader" });
    return (await send("Runtime.evaluate", { expression: `${script ? js["script"] : ""}\n${expression}`, contextId: executionContextId, awaitPromise: true, returnByValue: true })).result?.value;
  };
  const page = async (expression: string): Promise<unknown> => (await send("Runtime.evaluate", { expression, returnByValue: true })).result?.value;
  const picture = async (name: string): Promise<void> => { if (pictures) writeFileSync(join(pictures, name), Buffer.from((await send("Page.captureScreenshot")).data, "base64")); };

  await send("Page.enable");
  await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: "light" }] });
  await open("/");
  check("an article is offered", (await ask(js["readable"] ?? "")) === true);
  check("nothing is shown before", (await ask(js["showing"] ?? "", false)) === false);
  check("it opens", (await ask(js["enter"] ?? "")) === "read");
  await Bun.sleep(900);
  check("the next question finds it", (await ask(js["showing"] ?? "", false)) === true);
  check("the page can't see its script", (await page("typeof window.__yabReader")) === "undefined");
  const seen = String(await page("document.getElementById('yab-reader').innerText"));
  check("the title and the whole article", seen.includes("The harbor") && seen.includes("Paragraph 0.") && seen.includes("Paragraph 11."));
  check("and nothing around it", !/Subscribe|Home News|All rights/.test(seen));
  check("styled, though the page allows no styles", (await page("getComputedStyle(document.documentElement).backgroundColor + getComputedStyle(document.body).display")) === "rgb(255, 255, 255)none");
  check("in the site's face", String(await page("getComputedStyle(document.querySelector('#yab-reader p:not(.yab-from)')).fontFamily")) === "Verdana");
  await picture("reader.png");
  await ask(js["calm"] ?? "");
  check("another theme, in the dark", (await page("getComputedStyle(document.documentElement).backgroundColor")) === "rgb(58, 51, 43)");
  await picture("reader-calm.png");
  check("it leaves", (await ask(js["leave"] ?? "", false)) === "left");
  await Bun.sleep(800);
  check("and the page is as it was", (await page("!document.getElementById('yab-reader') && !document.adoptedStyleSheets.length && document.documentElement.className === '' && getComputedStyle(document.body).display === 'block'")) === true);
  await ask(js["enter"] ?? "");
  await Bun.sleep(700);
  await send("Page.reload");
  await Bun.sleep(700);
  check("a page that's loaded again has none", (await ask(js["showing"] ?? "", false)) === false);
  await open("/feed");
  check("a page of headlines isn't offered", (await ask(js["readable"] ?? "")) === false);
  check("and has nothing to read", (await ask(js["enter"] ?? "")) === "none");
} finally {
  chrome.kill();
  await chrome.exited;
  site.stop(true);
  rmSync(work, { recursive: true, force: true });
}
process.exit(failures ? 1 : 0);
