// Arc's tabs as the agents know them. ArcMod tells which pages there are and
// which one is in front (event "pages"); a tab that Arc has put to sleep has
// no page, only its address.

import { call, on } from "../arc/native.mjs";

export class Tab {
  id = null;
  url = "";
  title = "";
  busy = false;
  pinned = false;
  space = "";
  used = 0;
  isConnected = true;
  closing = false;

  constructor(about) {
    Object.assign(this, about);
  }

  get selected() {
    return tabs.front === this;
  }

  hasAttribute(name) {
    return name === "busy" && this.busy;
  }
}

class Tabs {
  front = null;
  /** Whether ArcMod is the app in front, and the keyboard is in the page. */
  active = false;
  pageFocused = false;
  #loaded = new Map();
  #asleep = new Map();
  #changed = new Set();

  constructor() {
    on("pages", (now) => this.take(now));
  }

  take({ pages, front, active, focused }) {
    const was = { tab: this.front, url: this.front?.url, title: this.front?.title };
    const there = new Set();
    for (const { id, ...about } of pages) {
      there.add(id);
      const tab = this.#loaded.get(id);
      if (tab) Object.assign(tab, about);
      else this.#loaded.set(id, new Tab({ id, ...about }));
    }
    const gone = [];
    for (const [id, tab] of this.#loaded) {
      if (there.has(id)) continue;
      tab.isConnected = false;
      this.#loaded.delete(id);
      gone.push(tab);
    }
    this.front = this.#loaded.get(front) ?? null;
    if (this.front) this.front.used = Date.now();
    this.active = active;
    this.pageFocused = focused;
    const selected = this.front !== was.tab;
    if (selected || gone.length || this.front?.url !== was.url || this.front?.title !== was.title) for (const run of [...this.#changed]) run({ selected, gone });
  }

  /** run({ selected, gone }): another tab is in front, or its page changed, or tabs were closed. */
  onChange(run) {
    this.#changed.add(run);
    return () => this.#changed.delete(run);
  }

  get(id) {
    return this.#loaded.get(id) ?? null;
  }

  get loaded() {
    return [...this.#loaded.values()];
  }

  /** Those of the sidebar as last asked for, each with its page if it has one. */
  all = [];

  /** Asks Arc for the sidebar's tabs. */
  async refresh() {
    const free = new Set(this.#loaded.values());
    const next = new Map();
    this.all = (await call("sidebar")).map(({ key, url, title, space, pinned }) => {
      const page = [...free].find((tab) => tab.url === url && tab.title === title) ?? [...free].find((tab) => tab.url === url);
      if (page) free.delete(page);
      const tab = page ?? this.#asleep.get(key) ?? new Tab({});
      if (!page) next.set(key, Object.assign(tab, { url, title }));
      return Object.assign(tab, { space, pinned });
    });
    for (const [key, tab] of this.#asleep) if (next.get(key) !== tab) tab.isConnected = this.all.includes(tab);
    this.#asleep = next;
    return this.all;
  }

  /** Opens a page in the background, in the profile of the tab in front. */
  async open() {
    const id = await call("page.open", { beside: this.front?.id ?? null });
    if (!this.#loaded.has(id)) this.#loaded.set(id, new Tab({ id, url: "about:blank" }));
    return this.#loaded.get(id);
  }

  close(tab) {
    tab.closing = true;
    return call("page.close", { page: tab.id });
  }

  show(tab) {
    return call("page.show", { page: tab.id });
  }
}

export const tabs = new Tabs();
