#!/usr/bin/env bun
// Tests Browse for Me's page, and asking about it, with the real BrowseForMe.m and headless Chrome in the engine's place (mods/local/BrowseForMe.test.m).
//   bun tools/test-browse-for-me.ts [folder for pictures]
import { spawn } from "bun";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const pictures = process.argv[2];
const folder = mkdtempSync(join(tmpdir(), "arcmod-browse-"));
let failed = 0;
const check = (name: string, right: boolean, saw?: unknown): void => {
  if (!right) failed += 1;
  console.log(`${right ? "ok  " : "FAIL"} ${name}${right || saw === undefined ? "" : `: ${JSON.stringify(saw)?.slice(0, 900)}`}`);
};
const built = Bun.spawnSync(["clang", "-arch", "arm64", "-mmacosx-version-min=13.0", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-DARCMOD_BROWSE_TEST", "-Ibuild", "-framework", "AppKit", "-framework", "WebKit",
  "mods/local/BrowseForMe.m", "mods/local/PageText.m", "mods/local/BrowseForMe.test.m", "-o", join(folder, "browse-test")], { cwd: root, stderr: "inherit" });
if (!built.success) throw new Error("the test program doesn't compile");

const words = "Sea otters hold hands while they sleep on the water. They do it so that they don't drift apart from each other. ".repeat(4);
const server = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: (request) => new Response(`<title>Otters</title><article><p>${request.url.endsWith("/rafts") ? "A raft of otters can hold a hundred of them. They rest together, tied up in kelp, and leave it to eat. ".repeat(4) : words}</p></article>`, { headers: { "Content-Type": "text/html" } }) });
const address = "https://search.arc.net/?type=ask-arc&q=why%20do%20otters%20hold%20hands";
const chrome = spawn(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${join(folder, "chrome")}`, "--no-first-run", "--use-mock-keychain",
  "--window-size=1000,900", "about:blank"], { stdout: "ignore", stderr: "pipe" });
const app = spawn([join(folder, "browse-test"), `http://127.0.0.1:${server.port}`, address], { stdin: "pipe", stdout: "pipe", stderr: "ignore", env: { ...process.env, CFFIXED_USER_HOME: folder } });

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
type FollowUp = { pages: string; earlier: { question: string; answer: string }[]; question: string };
type Message = { id?: number; sessionId?: string; method?: string; params?: Record<string, unknown>; result?: Record<string, unknown> };

try {
  let endpoint = "";
  for await (const line of linesOf(chrome.stderr)) {
    endpoint = /ws:\/\/\S+/.exec(line)?.[0] ?? "";
    if (endpoint !== "") break;
  }
  const socket = new WebSocket(endpoint);
  await new Promise((resolve) => socket.addEventListener("open", resolve, { once: true }));
  let count = 0;
  let session = "";
  const waiting = new Map<number, (message: Message) => void>();
  const send = async (method: string, params: unknown = {}): Promise<Record<string, unknown>> => {
    count += 1;
    const id = count;
    const answer = new Promise<Message>((resolve) => waiting.set(id, resolve));
    socket.send(JSON.stringify({ id, method, params, ...(session === "" ? {} : { sessionId: session }) }));
    return (await answer).result ?? {};
  };
  const requests: string[] = [];
  socket.addEventListener("message", ({ data }) => {
    const message = JSON.parse(String(data)) as Message;
    if (message.id !== undefined) waiting.get(message.id)?.(message);
    if (message.method === "Fetch.requestPaused") {
      requests.push(JSON.stringify(message.params));
      app.stdin.write(`${JSON.stringify(message.params)}\n`);
      void app.stdin.flush();
    }
  });
  const { targetInfos } = (await send("Target.getTargets")) as { targetInfos: { targetId: string; type: string }[] };
  const { sessionId } = (await send("Target.attachToTarget", { targetId: targetInfos.find(({ type }) => type === "page")?.targetId, flatten: true })) as { sessionId: string };
  session = sessionId;
  const asked: FollowUp[] = [];
  const searched: string[] = [];
  const ready = Promise.withResolvers<void>();
  void (async () => {
    for await (const line of linesOf(app.stdout)) {
      const said = JSON.parse(line) as { ready?: boolean; searched?: string; followUp?: FollowUp; method?: string; params?: unknown };
      if (said.ready === true) ready.resolve();
      else if (said.searched !== undefined) searched.push(said.searched);
      else if (said.followUp !== undefined) asked.push(said.followUp);
      else if (said.method !== undefined) await send(said.method, said.params);
    }
  })();
  await ready.promise;
  const js = async (expression: string): Promise<unknown> => ((await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true })) as { result?: { value?: unknown } }).result?.value;
  const until = async (test: () => Promise<boolean>, seconds = 10): Promise<boolean> => {
    for (const end = Date.now() + seconds * 1000; Date.now() < end; await Bun.sleep(50)) if (await test()) return true;
    return false;
  };
  const text = async (selector: string): Promise<string> => String(await js(`document.querySelector(${JSON.stringify(selector)})?.innerText ?? ""`));
  const picture = async (name: string, scheme: string): Promise<void> => {
    if (pictures === undefined) return;
    mkdirSync(pictures, { recursive: true });
    await send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: scheme }] });
    await Bun.sleep(400);
    const { data } = (await send("Page.captureScreenshot", { format: "png" })) as { data: string };
    writeFileSync(join(pictures, `${name}.png`), Buffer.from(data, "base64"));
  };
  const ask = async (question: string): Promise<void> => {
    await js(`document.getElementById("question").focus()`);
    await send("Input.insertText", { text: question });
    await send("Input.dispatchKeyEvent", { type: "keyDown", key: "Enter", code: "Enter", windowsVirtualKeyCode: 13, text: "\r" });
    await send("Input.dispatchKeyEvent", { type: "keyUp", key: "Enter", code: "Enter", windowsVirtualKeyCode: 13 });
  };

  await send("Page.navigate", { url: address });
  check("the report comes", await until(async () => (await text("h1")) === "Otters hold hands"), await text("body"));
  check("then the box to ask in", await until(async () => (await js(`!document.getElementById("ask").hidden`)) === true));
  await ask("How long? 100% sure – é?");
  check("the question is shown", await until(async () => (await text(".asked")) === "How long? 100% sure – é?"), await text("#talk"));
  check("its report comes, as text only", await until(async () => (await text(".turn h1")) === "Up to <b>an hour</b> at a time"), await text("#talk"));
  check("in sections like the first, with a quote from a new page", await until(async () => (await js(`document.querySelectorAll(".turn section").length === 2 && !!document.querySelector(".turn blockquote") && !!document.querySelector(".turn .read")`)) === true), await text("#talk"));
  check("it searched the web again", searched.length === 2 && searched[1] === "rafts: How long? 100% sure – é?", searched);
  check("new pages come first", asked[0] !== undefined && asked[0].pages.indexOf("/rafts") >= 0 && asked[0].pages.indexOf("/rafts") < asked[0].pages.indexOf("/otters"), asked[0]?.pages);
  check("the agent gets the first search and its report", asked[0]?.earlier.length === 1 && asked[0].earlier[0]?.question === "why do otters hold hands" && asked[0].earlier[0].answer.includes("Otters hold hands"), asked[0]?.earlier);
  const order = `[...document.querySelectorAll("#main,#talk,#ask,#found")].map((e) => e.id).join() + ":" + (document.getElementById("ask").getBoundingClientRect().bottom < document.getElementById("found").getBoundingClientRect().top)`;
  check("the box is after the reports and before all results", (await js(order)) === "main,talk,ask,found:true", await js(order));
  check("all results has each page once", (await js(`document.querySelectorAll("#links .link").length`)) === 2);
  await js(`document.head.append(Object.assign(document.createElement("style"), { textContent: "::-webkit-scrollbar{width:15px}" }))`);
  check("the box has no scroll bar", (await js(`(() => { const b = document.getElementById("question"); return b.scrollHeight <= b.clientHeight && b.offsetWidth === b.clientWidth; })()`)) === true);
  await picture("browse-1-light", "light");
  await picture("browse-2-dark", "dark");
  await ask("And where?");
  await until(async () => asked.length === 2 && (await js(`document.getElementById("go").textContent`)) === "Ask");
  check("and what was asked before", asked[1]?.earlier.length === 2 && asked[1].earlier[1]?.question.startsWith("How long?") === true && asked[1].earlier[1].answer.includes("In kelp"), asked[1]?.earlier);
  await ask("slow");
  check("it can be stopped", await until(async () => (await js(`document.getElementById("go").textContent`)) === "Stop"));
  await js(`document.getElementById("go").click()`);
  check("and says so", await until(async () => (await text("#talk")).trimEnd().endsWith("Stopped."), 3), await text("#talk"));
  await ask("fail");
  check("a failure says what to do", await until(async () => (await text("#talk")).includes("couldn’t answer")), await text("#talk"));
  await send("Page.reload");
  check("reloading keeps the talk", await until(async () => (await js(`document.querySelectorAll(".asked").length`)) === 4), await text("#talk"));
  check("and asks no agent again", asked.length === 4, asked.length);
  await js(`fetch("/arcmod/ask" + location.search, { method: "POST", body: "sneaky" }).catch(() => {})`);
  await Bun.sleep(300);
  check("a request without the header asks nothing", asked.length === 4);
} catch (error) {
  check("the test itself", false, error instanceof Error ? error.message : error);
} finally {
  app.kill();
  chrome.kill();
  await chrome.exited;
  await server.stop(true);
  rmSync(folder, { recursive: true, force: true });
}
console.log(failed === 0 ? "All passed" : `${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
