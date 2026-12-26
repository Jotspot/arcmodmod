// What chats may see of the tabs: the one in front, when it is a web page or a
// file and the user hasn't taken it off the message, and those the user added
// to it. A page is asked through its own DevTools, in a world its scripts can't
// reach (page/main.mjs).

import { call, nap } from "../arc/native.mjs";
import { exportOf } from "./google-files.mjs";
import { isOn } from "./settings.mjs";
import { tabs } from "./tabs.mjs";

const PATIENCE = 8000;
// One slow frame must not hold up the page it is in.
const FRAME_PATIENCE = 2500;
const FRAMES = 40;
const WAKE = 15000;
const SHOT = 1400;
const PICKED = 20000;
const LONGEST = 500000;
const WORLD = "ArcMod Agents";

// Arc's own pages (settings, extensions) stay out of reach.
const READABLE = new Set(["http:", "https:", "file:"]);

/** The page's script, as text. Set at the start (main.mjs). */
let script = "";
export function setPageScript(text) {
  script = text;
}

export class Pages {
  /** Tabs whose page was taken off, with the address it had. */
  #off = new WeakMap();
  /** The same for one put on, while pages don't go along by themselves. */
  #on = new WeakMap();

  /** The page in front: { tab, title, url, shared }, or null if it can't be read. */
  current() {
    const tab = this.tab;
    const page = tab && describe(tab);
    return page ? { ...page, tab, shared: isOn("page-along") ? this.#off.get(tab) !== page.url : this.#on.get(tab) === page.url } : null;
  }

  get tab() {
    return tabs.front;
  }

  share({ tab, url }, on) {
    (on ? this.#on : this.#off).set(tab, url);
    (on ? this.#off : this.#on).delete(tab);
  }

  /**
   * What is selected in the page in front, or null: { text, editable,
   * replace(words) }. replace() resolves to whether the words went in.
   */
  async selection() {
    const { tab } = this;
    if (!tab || !this.canRead(tab)) return null;
    const asked = (await frames(tab)).map((frame) => ask(tab, frame, "selection", { patience: FRAME_PATIENCE }).then((found) => ({ ...found, frame })).catch(() => null));
    const found = (await Promise.all(asked)).find((each) => each?.text?.trim());
    if (!found) return null;
    const { text, frame } = found;
    return {
      text: text.trim().slice(0, PICKED),
      // Claude saw only part of a longer one, so its answer can't replace it.
      editable: found.editable && text.length <= PICKED,
      replace: (words) => ask(tab, frame, "replace", { data: { text: words, was: text } }).then((answer) => !!answer?.done, () => false),
    };
  }

  /** The page in front for one message, whatever tab comes to the front later. */
  handle() {
    const page = this.current();
    return page?.shared ? handleOf(page.tab) : null;
  }

  /** Whether a tab is there, with a page a message can take along. */
  canRead(tab) {
    return !!handleOf(tab);
  }

  /** Tabs the user could add, the last used first and the one in front left out: [{ tab, title, url, space }]. */
  others() {
    return tabs.all.filter((tab) => tab !== tabs.front && this.canRead(tab)).sort((a, b) => b.used - a.used).map((tab) => ({ tab, ...describe(tab), space: tab.space }));
  }

  folder() {
    return null; // Arc doesn't tell which folder a tab is in
  }
}

/** A tab's page as a message takes it along, or null if it can't be read now. */
export function handleOf(tab) {
  const page = tab.isConnected && !tab.closing && describe(tab);
  return page ? { tab, ...page, read: () => borrowed(tab, readTab), screenshot: () => borrowed(tab, shootTab) } : null;
}

// A tab that sleeps has no page. Its address is opened in the background, and
// closed again once it was read: waking the tab itself would bring it to the front.
async function borrowed(tab, run) {
  if (tab.id !== null) return run(tab);
  const other = await tabs.open();
  try {
    const { errorText } = await send(other, "Page.navigate", { url: tab.url });
    if (errorText) throw new Error(`it couldn't be loaded (${errorText})`);
    const end = Date.now() + WAKE;
    do await nap(300);
    while (Date.now() < end && (other.url === "about:blank" || other.busy));
    return await run(other);
  } finally {
    tabs.close(other).catch(() => {});
  }
}

/**
 * All the text of a tab's page. With `refs`, what can be used in it is named:
 * refs(frame) gives { prefix, from }, refs.keep(frame, last) hears how far
 * they went.
 */
export async function readTab(tab, refs) {
  const page = open(tab);
  const read = async (frame, patience) => {
    const answer = await ask(tab, frame, "read", { patience, data: refs ? { refs: refs(frame) } : undefined });
    if (answer && refs) refs.keep(frame, answer.last);
    return answer;
  };
  const file = exportOf(page.url);
  let before = "";
  if (file) {
    try {
      const text = await call("google.export", { page: tab.id, url: file.url });
      before = `(This is ${file.what}.)\n\n${text.slice(0, LONGEST)}`;
      if (!refs) return { ...page, text: before };
      before += "\n\n(And this is the page around it.)\n\n";
    } catch (err) {
      before = `(The file's own text couldn't be had: ${err.message}. This is only what the page around it says; use screenshot for the part on screen.)\n\n`;
    }
  }
  const [top, ...rest] = await frames(tab);
  const first = await read(top);
  if (!first) throw new Error("This page can't be read.");
  if (first.error) throw new Error(first.error);
  if (first.value === "pdf") return { title: first.title || page.title, url: page.url, text: await readPdf(tab, top) };
  const inside = await Promise.all(rest.map((frame) => read(frame, FRAME_PATIENCE).catch(() => null)));
  const parts = [first.text, ...inside.filter((part) => part?.text).map((part) => `[Frame${part.title ? `: ${part.title}` : ""}]\n${part.text}`)];
  return { title: first.title || page.title, url: page.url, text: before + parts.join("\n\n") };
}

async function readPdf(tab, frame) {
  const pieces = [];
  for (let at = 0, last = 1; at < last; at += 1) {
    const answer = await ask(tab, frame, "file", { data: { at }, patience: 30000 });
    if (!answer || answer.error) throw new Error(answer?.error || "the PDF couldn't be had");
    pieces.push(answer.value);
    ({ last } = answer);
  }
  return call("pdf.text", { data: pieces.join("") });
}

/** The part of a tab's page that is on screen, as a JPEG in base64. */
export async function shootTab(tab) {
  open(tab);
  const [top] = await frames(tab);
  const hide = (on) => ask(tab, top, "hide", { data: { on }, patience: 2000 }).catch(() => {});
  await hide(true);
  try {
    const { cssVisualViewport: { clientWidth: width, clientHeight: height, pageX: x, pageY: y } } = await send(tab, "Page.getLayoutMetrics");
    const { data } = await send(tab, "Page.captureScreenshot", { format: "jpeg", quality: 80, clip: { x, y, width, height, scale: Math.min(1, SHOT / Math.max(width, height, 1)) } });
    return data;
  } finally {
    await hide(false);
  }
}

function describe(tab) {
  return READABLE.has(URL.parse(tab.url)?.protocol) ? { title: tab.title || tab.url, url: tab.url } : null;
}

// Asked again at each read: the tab may have gone elsewhere since.
function open(tab) {
  const page = !tab.closing && tab.isConnected && describe(tab);
  if (!page) throw new Error("The tab was closed, or now shows a page that can't be read.");
  return page;
}

// MARK: DevTools

/** Sends a tab's page a DevTools command. */
export function send(tab, method, params = {}) {
  return call("page.send", { page: tab.id, method, params }).then((json) => JSON.parse(json ?? "{}"));
}

/**
 * The page and the frames in it: [{ id, loader, url }]. Frames of other sites
 * have a process of their own and aren't among them.
 */
export async function frames(tab) {
  const found = [];
  const add = ({ frame, childFrames = [] }) => {
    found.push({ id: frame.id, loader: frame.loaderId, url: frame.url });
    childFrames.forEach(add);
  };
  add((await send(tab, "Page.getFrameTree")).frameTree);
  return found.slice(0, FRAMES);
}

/** Where a frame's corner is on the page. */
export async function cornerOf(tab, frame, top) {
  let [x, y] = [0, 0];
  if (frame.id === top.id) return { x, y };
  const { backendNodeId } = await send(tab, "DOM.getFrameOwner", { frameId: frame.id });
  const { model } = await send(tab, "DOM.getBoxModel", { backendNodeId });
  // The box is on the whole page's coordinates, however deep the frame is.
  [x, y] = model.content;
  return { x, y };
}

const isGone = (err) => /context|frame|navigated|destroyed|not found/i.test(err.message);

/** Asks a frame something. Resolves to its answer, with nothing taken for granted. */
export async function ask(tab, frame, name, { data, patience = PATIENCE } = {}) {
  const asked = `globalThis.arcmodAgents ? arcmodAgents(${JSON.stringify(name)}, ${JSON.stringify(data) ?? "undefined"}) : "none"`;
  const run = async () => {
    const { executionContextId: contextId } = await send(tab, "Page.createIsolatedWorld", { frameId: frame.id, worldName: WORLD });
    const evaluate = async (expression) => {
      const { result, exceptionDetails } = await send(tab, "Runtime.evaluate", { expression, contextId, awaitPromise: true, returnByValue: true });
      if (exceptionDetails) throw new Error("the page's script failed");
      return result?.value;
    };
    let answer = await evaluate(asked);
    if (answer === "none") {
      await evaluate(`if (!globalThis.arcmodAgents) { ${script}\n}`);
      answer = await evaluate(asked);
    }
    return plain(answer);
  };
  let late;
  const tooLate = new Promise((_, fail) => {
    if (Number.isFinite(patience)) late = setTimeout(() => fail(new Error("The page didn't answer.")), patience);
  });
  try {
    return await Promise.race([run(), tooLate]);
  } catch (err) {
    if (isGone(err)) throw Object.assign(new Error("The page went away."), { gone: true });
    throw err;
  } finally {
    clearTimeout(late);
  }
}

// The answer comes from the page's own process, so nothing about it is taken
// for granted: text, of a size that can be handled, or nothing.
function plain(answer) {
  if (!answer || typeof answer !== "object") return null;
  const clean = {};
  for (const name of ["title", "text", "label", "risk", "details", "error", "opens"]) clean[name] = typeof answer[name] === "string" ? answer[name].slice(0, LONGEST) : "";
  clean.value = typeof answer.value === "string" ? answer.value.slice(0, 4000000) : "";
  for (const name of ["last", "percent"]) clean[name] = Number.isSafeInteger(answer[name]) ? answer[name] : 0;
  for (const name of ["x", "y"]) clean[name] = Number.isFinite(answer[name]) ? answer[name] : -1;
  for (const name of ["editable", "done"]) clean[name] = answer[name] === true;
  return clean;
}
