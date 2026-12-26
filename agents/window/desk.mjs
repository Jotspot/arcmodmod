// The tabs a task works in. Every tool that touches a tab comes through here,
// and only tabs on the desk can be touched: the user's own that came with their
// message ("user"), for as long as that message is being worked on, those the
// task opened, and those its pages opened.

import { nap, on, tell } from "../arc/native.mjs";
import { ask, cornerOf, frames, readTab, send, shootTab } from "./pages.mjs";
import { tabs } from "./tabs.mjs";

const MOST = 10;
const LOAD = 20000;
const SETTLE = 8000;

const KEYS = {
  Enter: [13, "\r"], Escape: [27], Tab: [9], Backspace: [8], Delete: [46], Space: [32, " "],
  ArrowUp: [38], ArrowDown: [40], ArrowLeft: [37], ArrowRight: [39], PageUp: [33], PageDown: [34], Home: [36], End: [35],
};

export class Desk {
  #onTab;
  #show;
  /** id → { id, tab, own, frames, last, frame, acting, said } */
  #tabs = new Map();
  /** Every tab it ever had, so one that comes again has the same id and refs. */
  #known = new WeakMap();
  #count = 0;
  #users = 0;
  #undo = [];
  /** Between messages: what opens then is the user's doing. */
  #resting = false;
  #closed = false;

  /** Waits while the user has taken over. Resolves to whether it had to. */
  gate = async () => false;
  /** Hears what it does now, in words. */
  told = () => {};

  /**
   * @param {(tab) => void} options.onTab Hears of every tab that becomes the task's.
   * @param {object} options.show What shows the work (stage.mjs, Troupe).
   */
  constructor({ onTab, show }) {
    this.#onTab = onTab;
    this.#show = show;
    this.#undo.push(on("dialog", ({ page, type, message }) => {
      const entry = this.#entries().find(({ tab }) => tab.id === page);
      // The user's own tab may ask the user things: only what this task's step
      // brought up is answered.
      if (!entry || !(entry.acting || (entry.own && !entry.tab.selected && !this.#resting))) return;
      // An alert is closed. A question (confirm, prompt) is answered with no:
      // what it asks is for the user to decide.
      const asks = type === "confirm" || type === "prompt";
      entry.said.push(`${String(message).slice(0, 500)}${asks ? " (it asked, and Cancel was pressed)" : ""}`);
      send(entry.tab, "Page.handleJavaScriptDialog", { accept: !asks }).catch(() => {});
    }));
  }

  #tell(tab, pose, words) {
    this.#show.act(tab, pose, words);
    this.told(words);
  }

  get alive() {
    return !this.#closed;
  }

  /** Forgets the tabs. They stay open, as the user's. */
  close() {
    if (this.#closed) return;
    this.rest();
    this.#closed = true;
    for (const step of this.#undo.splice(0)) step();
    this.#show.close();
    this.#tabs.clear();
  }

  /**
   * A message begins. The user's pages that came with it can be worked in
   * until rest(). Returns those tabs' ids.
   */
  begin(pages) {
    this.#resting = false;
    this.#show.begin();
    return pages.map((page) => (this.#entries().find(({ tab }) => tab === page.tab) ?? this.#add(page.tab, false)).id);
  }

  /** The tabs it opened that are still there, but for those the user has pinned or opened from them since. */
  get leftover() {
    return this.alive ? this.#entries().filter(({ tab, own, late }) => own && !late && !tab.pinned).map(({ tab }) => tab) : [];
  }

  /** Closes those. Pinned ones are asked for first: a tab can have been pinned a moment ago. */
  async clear() {
    await tabs.refresh().catch(() => {});
    for (const tab of this.leftover) tabs.close(tab).catch(() => {});
  }

  /** Between messages the user's tabs are only the user's. */
  rest() {
    this.#resting = true;
    for (const { id, tab, own } of [...this.#tabs.values()]) {
      if (this.#isThere(tab)) tell("page.watch", { page: tab.id, on: false });
      if (own && this.#isThere(tab)) send(tab, "Emulation.setFocusEmulationEnabled", { enabled: false }).catch(() => {});
      if (!own) this.#tabs.delete(id);
    }
  }

  #add(tab, own) {
    const entry = this.#known.get(tab) ?? { id: own ? `t${(this.#count += 1)}` : `user${(this.#users += 1) > 1 ? this.#users : ""}`, tab, own, last: new Map(), frames: new Map(), frame: null, acting: false, said: [], late: this.#resting };
    this.#known.set(tab, entry);
    this.#tabs.set(entry.id, entry);
    this.#show.join(tab, own);
    return entry;
  }

  // MARK: tabs

  list() {
    const all = this.#entries().map(({ id, tab, own }) => `${id}: ${this.#where(tab)}${own ? "" : ". The user's own tab"}`);
    return all.join("\n") || "You have no tabs yet. Open one with tab_open.";
  }

  async open(address) {
    const url = webAddress(address);
    if (this.#entries().filter(({ own }) => own).length >= MOST) throw new Error(`You already opened ${MOST} tabs. Use navigate in one of them.`);
    const tab = await tabs.open();
    // Stopped while it was opening: nobody would close it.
    if (this.#closed || this.#resting) {
      tabs.close(tab).catch(() => {});
      throw new Error("The user stopped this. Do nothing more.");
    }
    this.#onTab(tab);
    const entry = this.#add(tab, true);
    this.#tell(tab, "load", `Opening ${siteOf(url)}`);
    await this.#goTo(entry, url);
    return entry.id;
  }

  async navigate(id, address) {
    const url = webAddress(address);
    const entry = this.#entry(id);
    this.#tell(entry.tab, "load", `Opening ${siteOf(url)}`);
    await this.#pass();
    await this.#goTo(entry, url);
  }

  async #goTo(entry, url) {
    const { errorText, loaderId } = await send(entry.tab, "Page.navigate", { url });
    if (errorText && !/ERR_ABORTED/.test(errorText)) throw new Error(`${url} couldn't be loaded (${errorText}). Check the address, or try another site.`);
    await this.#loaded(entry, loaderId);
  }

  // A tab its page opened is the task's too: ArcMod says which page that was.
  async #adopt(opener) {
    const target = (await send(opener.tab, "Target.getTargetInfo").catch(() => null))?.targetInfo?.targetId;
    if (!target) return;
    for (const tab of tabs.loaded) {
      if (this.#known.has(tab)) continue;
      const its = await send(tab, "Target.getTargetInfo").catch(() => null);
      if (its?.targetInfo?.openerId !== target) continue;
      this.#onTab(tab);
      this.#add(tab, true);
    }
  }

  #isThere(tab) {
    return tab.isConnected && !tab.closing;
  }

  #entries() {
    for (const [id, { tab }] of this.#tabs) if (!this.#isThere(tab)) this.#tabs.delete(id);
    return [...this.#tabs.values()];
  }

  #entry(id) {
    if (!this.alive || this.#resting) throw new Error("This task is over.");
    const all = this.#entries();
    const entry = all.find((each) => each.id === id);
    if (entry) {
      tell("page.watch", { page: entry.tab.id, on: true });
      // A page nobody looks at would otherwise think it isn't being used.
      if (entry.own) send(entry.tab, "Emulation.setFocusEmulationEnabled", { enabled: true }).catch(() => {});
      return entry;
    }
    const yours = all.map((each) => each.id).join(", ") || "none. Open one with tab_open";
    if (/^user\d*$/.test(id)) throw new Error(`No tab of the user's came with this message, or it was closed. Your tabs: ${yours}.`);
    throw new Error(`There is no tab "${id}" of yours${Number(id.slice(1)) <= this.#count ? "; it may have been closed" : ""}. Your tabs: ${yours}.`);
  }

  #where(tab) {
    return `${tab.title || "Untitled"} (${tab.url})`;
  }

  /** The address of a tab, for saying what is being done. */
  siteOf(id) {
    return siteOf(this.#tabs.get(id)?.tab.url);
  }

  // MARK: reading

  async read(id) {
    const entry = this.#entry(id);
    if (entry.tab.url === "about:blank") throw new Error("The page hasn't loaded yet. Wait a moment, then try snapshot.");
    const [top] = await frames(entry.tab);
    const refs = (frame) => {
      const prefix = this.#prefix(entry, frame, top);
      return { prefix, from: entry.last.get(prefix) ?? 0 };
    };
    refs.keep = (frame, last) => {
      const prefix = this.#prefix(entry, frame, top);
      entry.last.set(prefix, Math.max(last, entry.last.get(prefix) ?? 0));
    };
    this.#tell(entry.tab, "read", "Reading the page");
    return readTab(entry.tab, refs);
  }

  async screenshot(id) {
    const { tab } = this.#entry(id);
    this.#tell(tab, "read", "Looking at the page");
    await nap(150); // it may just have been woken
    return shootTab(tab);
  }

  // Refs in the page itself are e1, e2…; in a frame f1e1, f1e2…
  #prefix(entry, frame, top) {
    if (frame.id === top.id) return "";
    if (!entry.frames.has(frame.id)) entry.frames.set(frame.id, entry.frames.size + 1);
    return `f${entry.frames.get(frame.id)}`;
  }

  async #frameOf(entry, ref) {
    const [, number] = ref.match(/^(?:f(\d+))?e\d+$/) ?? [];
    const all = await frames(entry.tab);
    const found = number ? all.find((each) => entry.frames.get(each.id) === Number(number)) : all[0];
    if (!found) throw new Error(`There is no ${ref} on this page now. Take a new snapshot and use a ref from it.`);
    return { frame: found, top: all[0] };
  }

  // MARK: acting

  /**
   * What an action would do: { label, risk, details, site }.
   * @param {"click"|"enter"|"space"} how
   */
  async look(id, { ref, how }) {
    const entry = this.#entry(id);
    const frame = ref ? (await this.#frameOf(entry, ref)).frame : await this.#keyFrame(entry);
    const seen = await this.#ask(entry, frame, "look", { ref, how });
    return { ...seen, site: this.siteOf(id) };
  }

  /**
   * @param {string} about.label What it is called, to say it.
   * @param {string} [about.expect] The name the user said yes to, if they were asked.
   */
  async click(id, ref, { label, expect }) {
    const entry = this.#entry(id);
    const { frame, top } = await this.#frameOf(entry, ref);
    entry.frame = frame;
    this.#tell(entry.tab, "click", label ? `Clicking “${label}”` : "Clicking");
    await this.#point(entry, frame, top, ref, true);
    return this.#act(entry, async () => {
      const hide = (on) => ask(entry.tab, top, "hide", { data: { on }, patience: 2000 }).catch(() => {});
      await hide(true);
      try {
        const { x: left, y: down, opens } = await this.#ask(entry, frame, "click", { ref, expect });
        if (opens) return opens;
        const corner = await cornerOf(entry.tab, frame, top);
        const [x, y] = [left + corner.x, down + corner.y];
        await send(entry.tab, "Input.dispatchMouseEvent", { type: "mouseMoved", x, y });
        await send(entry.tab, "Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", buttons: 1, clickCount: 1 });
        await send(entry.tab, "Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", clickCount: 1 });
      } finally {
        hide(false);
      }
    });
  }

  async type(id, ref, text) {
    const entry = this.#entry(id);
    const { frame, top } = await this.#frameOf(entry, ref);
    entry.frame = frame;
    this.#tell(entry.tab, "type", "Typing");
    await this.#point(entry, frame, top, ref, false);
    const { value } = await this.#ask(entry, frame, "type", { ref, text });
    return value;
  }

  async press(id, asked) {
    const entry = this.#entry(id);
    this.#tell(entry.tab, "type", `Pressing ${asked}`);
    await this.#pass();
    const shift = asked.startsWith("Shift+");
    const name = shift ? asked.slice(6) : asked;
    const [code, text] = KEYS[name];
    const event = { key: name === "Space" ? " " : name, code: name, windowsVirtualKeyCode: code, nativeVirtualKeyCode: code, modifiers: shift ? 8 : 0 };
    return this.#act(entry, async () => {
      await send(entry.tab, "Input.dispatchKeyEvent", { ...event, type: text ? "keyDown" : "rawKeyDown", ...(text ? { text, unmodifiedText: text } : {}) });
      await send(entry.tab, "Input.dispatchKeyEvent", { ...event, type: "keyUp" });
    });
  }

  async scroll(id, direction, ref) {
    const entry = this.#entry(id);
    const frame = ref ? (await this.#frameOf(entry, ref)).frame : (await frames(entry.tab))[0];
    this.#tell(entry.tab, "read", "Scrolling");
    await this.#pass();
    const { percent } = await this.#ask(entry, frame, "scroll", { direction, ref });
    await nap(400); // what comes in as you scroll
    return percent;
  }

  /** Resolves to whether it happened in time. */
  async waitFor(id, { text, gone, seconds, stopped }) {
    const end = Date.now() + seconds * 1000;
    this.#tell(this.#entry(id).tab, "load", "Waiting for the page");
    for (;;) {
      const { tab } = this.#entry(id);
      const all = await frames(tab).catch(() => []);
      const seen = await Promise.all(all.map((frame) => ask(tab, frame, "has", { data: { text }, patience: 2000 }).then((answer) => !!answer?.done, () => false)));
      if (all.length && seen.includes(true) !== gone) return true;
      if (Date.now() > end || stopped()) return false;
      await nap(300);
    }
  }

  // The face goes there first, where it can be seen. Then, if the user took
  // over meanwhile, nothing is done: what it was about may have changed.
  async #point({ tab }, frame, top, ref, press) {
    if (tab.selected) {
      const spot = await ask(tab, frame, "aim", { data: { ref }, patience: 2000 }).catch(() => null);
      if (spot && !spot.error) {
        const corner = await cornerOf(tab, frame, top).catch(() => null);
        if (corner) await this.#show.point(tab, { x: spot.x + corner.x, y: spot.y + corner.y }, press);
      }
    }
    await this.#pass();
  }

  async #pass() {
    if (await this.gate()) throw new Error("This wasn't done: the user took over just then, and has handed back now. Take a new snapshot and go on from what is there.");
  }

  // Keys go to where the task last clicked or typed.
  async #keyFrame(entry) {
    const all = await frames(entry.tab);
    return all.find(({ id }) => id === entry.frame?.id) ?? all[0];
  }

  async #ask({ tab }, frame, name, data) {
    const answer = await ask(tab, frame, name, { data });
    if (answer?.error) throw new Error(answer.error);
    return answer ?? {};
  }

  /**
   * Does something that may change the page, and waits until it has settled.
   * Resolves to what came of it, in words. `run` resolves to an address when
   * the page wants that in a new tab.
   */
  async #act(entry, run) {
    const { tab } = entry;
    const address = tab.url;
    const before = new Set(this.#tabs.keys());
    entry.acting = true;
    entry.said = [];
    try {
      const opens = await run().catch((err) => {
        // A page that went elsewhere on the spot can't answer any more.
        if (!err.gone) throw err;
      });
      if (opens) await this.open(opens);
      await this.#settle(entry);
      if (this.#isThere(tab)) await this.#adopt(entry);
    } finally {
      entry.acting = false;
    }
    const notes = entry.said.map((words) => `The page said: “${words}”.`);
    for (const [id, other] of this.#tabs) {
      if (before.has(id) || !this.#isThere(other.tab)) continue;
      await this.#loaded(other).catch(() => {});
      notes.push(`It opened a new tab of yours, ${id}: ${this.#where(other.tab)}.`);
    }
    return { moved: this.#isThere(tab) && tab.url !== address, closed: !this.#isThere(tab), notes };
  }

  async #settle({ tab }) {
    const end = Date.now() + SETTLE;
    await nap(300);
    for (let quiet = 0; quiet < 2 && Date.now() < end && this.#isThere(tab); ) {
      quiet = tab.busy && !(await this.#isReadable(tab)) ? 0 : quiet + 1;
      await nap(120);
    }
  }

  // On a slow line the last pictures take long: what counts is the document.
  async #isReadable(tab, loader) {
    const [top] = await frames(tab).catch(() => []);
    if (!top || (loader && top.loader !== loader)) return false;
    const state = await ask(tab, top, "state", { patience: 1000 }).catch(() => null);
    return state?.value === "interactive" || state?.value === "complete";
  }

  /** @param {string} [loader] The document that has to be there; none for a place on the same page. */
  async #loaded(entry, loader) {
    const { tab } = entry;
    const end = Date.now() + LOAD;
    let since = 0;
    while (Date.now() < end) {
      await nap(100);
      if (!this.#isThere(tab)) throw new Error("The tab was closed.");
      if (tab.url === "about:blank") continue;
      if (!(await this.#isReadable(tab, Date.now() < end - LOAD + 3000 ? loader : undefined))) continue;
      since ||= Date.now();
      if (!tab.busy || Date.now() - since > 1500) return;
    }
    if (tab.url === "about:blank") throw new Error("The page hasn't loaded yet. Wait a moment, then try snapshot.");
  }
}

function siteOf(url) {
  const { host, pathname } = URL.parse(url ?? "") ?? {};
  return host?.replace(/^www\./, "") || pathname?.split("/").at(-1) || "a page";
}

// Web pages only: not the user's files, and none of the browser's own pages.
export function webAddress(text) {
  const asked = text.trim();
  const url = URL.parse(/^[a-z][a-z0-9+.-]*:/i.test(asked) && !/^[\w.-]+:\d+(\/|$)/.test(asked) ? asked : `https://${asked}`);
  if (!url || !["http:", "https:"].includes(url.protocol) || !url.hostname) throw new Error(`"${asked.slice(0, 200)}" isn't a web address. It has to be like https://example.com/page.`);
  if (url.username || url.password) throw new Error("An address with a name or password in it can't be opened.");
  return url.href;
}
