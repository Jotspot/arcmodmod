// The panel: one web view of ArcMod's, which is either the chat beside the page
// or the ⌘J card over it. Where it stands, and its window, are ArcMod's
// (mods/local/Agents.m); this is what the chat's modules need of them.

import { call, on, tell } from "../arc/native.mjs";
import { send } from "./pages.mjs";
import { tabs } from "./tabs.mjs";

export class ArcUI {
  document = document;
  column = document.getElementById("agents-sidebar");
  #over = document.getElementById("agents-over");
  #open = false;
  #placed = "";
  #width = 380;
  #chats = new Map();
  #undo = [];
  /** The chat that is shown whatever tab is in front, or null. */
  pinned = null;
  openSettings = () => {};

  constructor() {
    // The card is as tall as what is in it.
    this.#undo.push(on("theme", (theme) => this.#paint(theme)));
    const sized = new ResizeObserver(() => this.#place());
    sized.observe(this.#over);
    // The "@" list stands above it, and needs room too.
    const listed = new MutationObserver(() => this.#place());
    listed.observe(this.#over, { subtree: true, childList: true, attributes: true, attributeFilter: ["hidden", "style"] });
    this.#undo.push(() => sized.disconnect());
    this.#watchBars();
  }

  remove() {
    for (const step of this.#undo.splice(0)) step();
  }

  /** Whether macOS always shows scroll bars, now and when that changes: they are drawn slimmer then (app.css). */
  #watchBars() {
    const probe = document.createElement("div");
    probe.className = "za-probe";
    const inside = probe.appendChild(document.createElement("div"));
    document.body.append(probe);
    const seen = new ResizeObserver(() => document.documentElement.classList.toggle("za-bars", inside.offsetWidth < probe.offsetWidth));
    seen.observe(inside);
    this.#undo.push(() => (seen.disconnect(), probe.remove()));
  }

  #paint({ accent, glass }) {
    // The glass itself is ArcMod's, behind the page.
    if (glass !== undefined) document.documentElement.classList.toggle("za-glass", glass);
    if (accent) document.documentElement.style.setProperty("--agents-accent", accent);
  }

  #place(focus = false) {
    const mode = this.#over.childElementCount ? "card" : this.#open ? "column" : "none";
    const { width, height } = this.#over.getBoundingClientRect();
    const list = this.#over.querySelector(".za-picker:not([hidden])");
    const more = list ? Math.max(0, list.parentElement.getBoundingClientRect().top - list.getBoundingClientRect().top) : 0;
    const box = this.#over.firstElementChild;
    const place = JSON.stringify([mode, width, height + more, this.#width]);
    if (!focus && place === this.#placed) return;
    this.#placed = place;
    tell("panel", mode === "card" ? { mode, width: Math.ceil(width), height: Math.ceil(height + more), boxWidth: box.offsetWidth, boxHeight: box.offsetHeight, focus } : { mode, width: this.#width, focus });
  }

  // MARK: the chat beside the page

  get columnOpen() {
    return this.#open;
  }

  showColumn(open) {
    this.#open = open;
    this.column.hidden = !open;
    this.#place(open);
  }

  get width() {
    return this.#width;
  }

  set width(asked) {
    this.#width = Math.round(Math.min(720, Math.max(300, asked)));
    if (this.#open) this.#place();
  }

  /** Its left edge is what is dragged. ArcMod moves the panel meanwhile, so the screen's own points count. */
  resizeWith(grip, kept) {
    grip.addEventListener("pointerdown", (down) => {
      grip.setPointerCapture(down.pointerId);
      const [from, width] = [down.screenX, this.width];
      const move = ({ screenX }) => (this.width = width + from - screenX);
      grip.addEventListener("pointermove", move);
      grip.addEventListener("lostpointercapture", () => {
        grip.removeEventListener("pointermove", move);
        kept(this.width);
      }, { once: true });
    });
    grip.addEventListener("dblclick", () => kept((this.width = 380)));
    grip.addEventListener("keydown", ({ key }) => {
      const by = { ArrowLeft: 20, ArrowRight: -20 }[key];
      if (by) kept((this.width += by));
    });
  }

  // MARK: the card

  showOverPage(box) {
    this.#over.append(box);
    // ArcMod slides it up from the page's foot.
    this.#place(true);
  }

  hideOverPage(box) {
    box.remove();
    this.#place();
  }

  /** Escape while the keyboard is in the card. */
  onEscape(box, run) {
    const pressed = (event) => {
      if (event.key !== "Escape" || event.shiftKey || event.isComposing) return;
      event.preventDefault();
      run();
    };
    document.addEventListener("keydown", pressed);
    return () => document.removeEventListener("keydown", pressed);
  }

  /** A press on the page, or anywhere else in ArcMod. */
  onPressOutside(box, run) {
    return on("outside", run);
  }

  focusPage() {
    tell("panel.leave");
  }

  // MARK: tabs

  get tab() {
    return tabs.front;
  }

  chatOf(tab) {
    return this.#chats.get(tab) ?? null;
  }

  setChatOf(tab, id) {
    if (id) this.#chats.set(tab, id);
    else this.#chats.delete(tab);
  }

  addressOf(tab) {
    return tab?.url ?? "";
  }

  onTabSelect(run) {
    return tabs.onChange(({ selected }) => selected && run());
  }

  /** Another tab, or another chat of its own. */
  onTabChange(run) {
    return tabs.onChange(({ selected, gone }) => {
      for (const tab of gone) this.#chats.delete(tab);
      if (selected) run();
    });
  }

  onPageChange(run) {
    return tabs.onChange(() => run());
  }

  goTo(tab) {
    tabs.show(tab).catch(() => {});
  }

  // MARK: the rest

  /**
   * A menu at an element, or at a point of the page.
   * @param {object[]} groups { name, models: [{ name, plain, chosen, words }] }
   * @param {(model: object) => void} run Hears what was chosen.
   */
  async showMenu(anchor, groups, run) {
    const all = groups.flatMap(({ models }) => models);
    const items = groups.map(({ name = "", models }) => ({ name, items: models.map((model) => ({ name: model.name, at: all.indexOf(model), chosen: !!model.chosen, off: !!model.words })) }));
    const box = anchor.getBoundingClientRect?.();
    const chosen = await call("menu", { groups: items, ...(box ? { x: box.left, y: box.top } : { page: anchor.page, x: anchor.x, y: anchor.y }) });
    if (chosen !== null) run(all[chosen]);
  }

  notify(title, text) {
    tell("notify", { title, text });
  }

  /** In a new tab, in front. */
  async openLink(url) {
    const { protocol } = URL.parse(url) ?? {};
    if (protocol === "mailto:") return tell("mailto", { url });
    if (!["http:", "https:"].includes(protocol)) return;
    const tab = await tabs.open();
    await send(tab, "Page.navigate", { url });
    await tabs.show(tab);
  }
}
