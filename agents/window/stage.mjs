// Shows an agent at work: a bar at the foot of the page it works in, which says
// what it is doing, and its face gliding to what it clicks (page/show.mjs).
// ArcMod is told each task's tabs, for the face on them and the task's folder in
// the sidebar (mods/local/AgentSidebar.m). It only shows; what may be done is
// settled in the host and desk.mjs.

import { on, tell } from "../arc/native.mjs";
import { doneWith } from "./chat-view.mjs";
import { ask, frames } from "./pages.mjs";
import { isOn, onSetting } from "./settings.mjs";
import { tabs } from "./tabs.mjs";

// How long a step shows before the face goes back to thinking.
const STEP = 2200;
// How long the bar says it is done.
const ENDED = 4000;
// How long a tab is looked at before what is new in it has been seen.
const SEEN = 1500;

/** Asks a tab's page itself, and never minds a page that isn't there. */
async function askTop(tab, name, data, patience = 3000) {
  try {
    const [top] = await frames(tab);
    return await ask(tab, top, name, { data, patience });
  } catch {
    return null;
  }
}

export class Stage {
  #host;
  #ui;
  #chat;
  #troupes = new Map();
  #undo = [];
  #armed = "";
  #said = "[]";

  /**
   * @param {(id: string) => void} options.showChat Opens a task's chat, or its card.
   * @param {(id: string) => boolean} options.isChatShown Whether it is there now.
   * @param {(id: string) => boolean} options.isCardShown Whether the ⌘J card shows it, in place of the bar.
   * @param {(id: string) => void} options.onFinished Its tabs are closed: the chat goes too.
   */
  constructor({ host, ui, showChat, isChatShown, isCardShown, onFinished }) {
    this.#host = host;
    this.#ui = ui;
    this.#chat = { showChat, isChatShown, isCardShown, onFinished };
    this.#undo.push(
      host.subscribe((event) => {
        this.#troupes.get(event.id)?.heard(event);
        if (event.type !== "text") this.#arm();
      }),
      tabs.onChange(() => this.redraw()),
      // A hand of the user's on the page: the agent takes its own off.
      on("input", async ({ page, mouse }) => {
        const tab = tabs.get(page);
        if (!tab || (mouse && (await askTop(tab, "over", undefined, 500))?.done)) return;
        this.#at(tab)?.yield();
        this.#each((troupe) => troupe.touched(tab, !mouse));
        this.#arm();
      }),
      on("key", ({ name }) => this.#key(name)),
      on("task", (asked) => this.#asked(asked)),
      onSetting("show.", () => this.redraw()),
      onSetting("done", () => this.redraw()),
    );
  }

  remove() {
    for (const step of this.#undo.splice(0)) step();
    this.#each((troupe) => troupe.close());
    this.#troupes.clear();
  }

  /** Whether an agent's bar or face is over a tab's page. */
  isOver(tab) {
    return !!this.#at(tab);
  }

  /** The card came or went. */
  redraw() {
    this.#each((troupe) => troupe.heard({ type: "chat" }));
    this.#arm();
  }

  /** What shows the task of a chat. */
  troupe(id) {
    if (!this.#troupes.has(id)) this.#troupes.set(id, new Troupe({ id, host: this.#host, ui: this.#ui, ...this.#chat, drawn: () => this.#show(), gone: () => {
      this.#troupes.delete(id);
      this.#show();
    } }));
    return this.#troupes.get(id);
  }

  /** The tabs a task opened that are still there. */
  tabsOf(id) {
    return this.#troupes.get(id)?.own ?? [];
  }

  // Every task's tabs, told again when something about them is different.
  #show() {
    const titles = new Map(this.#host.list().map(({ id, title }) => [id, title]));
    const tasks = [...this.#troupes].map(([id, troupe]) => troupe.told(id, titles.get(id) ?? "Task")).filter(Boolean);
    const said = JSON.stringify(tasks);
    if (said === this.#said) return;
    this.#said = said;
    tell("tasks", { tasks });
  }

  // From its folder in the sidebar.
  #asked({ id, action, page }) {
    const troupe = this.#troupes.get(id);
    if (!troupe) return;
    const tab = tabs.get(page);
    if (action === "chat") this.#chat.showChat(id);
    else if (action === "stop") this.#host.cancel(id);
    else if (action === "back") troupe.handBack();
    else if (action === "done") troupe.dismiss();
    else if (action === "loose") troupe.letGo();
    else if (action === "show" && tab) tabs.show(tab).catch(() => {});
    else if (action === "close" && tab && troupe.own.includes(tab)) tabs.close(tab).catch(() => {});
  }

  #each(run) {
    for (const troupe of [...this.#troupes.values()]) run(troupe);
  }

  #at(tab) {
    return [...this.#troupes.values()].find((troupe) => troupe.working && troupe.has(tab));
  }

  get #running() {
    const working = [...this.#troupes.values()].filter((troupe) => troupe.working);
    return working.find((troupe) => troupe.has(tabs.front)) ?? working[0];
  }

  get #finished() {
    return [...this.#troupes.values()].find((troupe) => troupe.offersDone(tabs.front));
  }

  // ⌘. takes over and ⌘↩ hands back or is done, while there is something to
  // take over. The rest of the time both belong to the page and to Arc, so
  // ArcMod is told when they are ours.
  #arm() {
    const running = this.#running;
    const armed = { stop: !!running && !running.driving, enter: [...this.#troupes.values()].some((troupe) => troupe.driving) || !!this.#finished };
    if (JSON.stringify(armed) === this.#armed) return;
    this.#armed = JSON.stringify(armed);
    tell("keys", armed);
  }

  #key(name) {
    if (name === "enter") {
      // A task waiting for the page comes before one that is done.
      const driving = [...this.#troupes.values()].find((troupe) => troupe.driving);
      if (driving) driving.handBack();
      else this.#finished?.finish();
    } else if (name === "stop") {
      this.#running?.takeOver();
    }
  }
}

class Troupe {
  #id;
  #host;
  #ui;
  #showChat;
  #isChatShown;
  #isCardShown;
  #gone;
  #name = "Claude";
  /** tab → { own, drawn, listens, unread, seen } */
  #tabs = new Map();
  #told = null;
  #drawn;
  #onFinished;
  /** The user took its tabs out of the folder. */
  #loose = false;
  /** Its tabs are to be closed as soon as it has stopped. */
  #dismissed = false;
  /** { tab, pose, words, at } */
  #step = null;
  #ended = null;
  /** Tabs the user did something in since it ended. */
  #touched = new WeakSet();
  /** Those they typed in. */
  #typed = new WeakSet();
  #timer = 0;

  constructor({ id, host, ui, showChat, isChatShown, isCardShown, onFinished, drawn, gone }) {
    this.#id = id;
    this.#host = host;
    this.#ui = ui;
    this.#showChat = showChat;
    this.#isChatShown = isChatShown;
    this.#isCardShown = isCardShown;
    this.#gone = gone;
    this.#drawn = drawn;
    this.#onFinished = onFinished;
  }

  // MARK: what the desk tells

  /** A new message: the user's tabs of the one before are theirs again. */
  begin() {
    this.#ended = null;
    this.#step = null;
    this.#loose = false;
    this.#dismissed = false;
    for (const [tab, { own }] of this.#tabs) if (!own) this.#leave(tab);
  }

  join(tab, own) {
    if (!this.#tabs.has(tab)) this.#tabs.set(tab, { own, drawn: "null", listens: false, unread: false, seen: 0 });
    this.#draw();
  }

  /** What it does now, and where. */
  act(tab, pose, words) {
    this.#step = { tab, pose, words, at: Date.now() };
    this.#draw();
  }

  /** The face glides to a point of the page, and presses. Resolves when it is there, at once if nobody sees. */
  async point(tab, { x, y }, press) {
    if (!this.#tabs.has(tab) || !tab.selected || !tabs.active || !isOn("show.pointer")) return;
    await askTop(tab, "point", { x, y, press });
  }

  close() {
    clearTimeout(this.#timer);
    for (const tab of [...this.#tabs.keys()]) this.#leave(tab);
    this.#gone();
  }

  // MARK: what the host and the user tell

  get #live() {
    return this.#host.live(this.#id);
  }

  get working() {
    const { state } = this.#live ?? {};
    return !!state && state !== "queued";
  }

  get driving() {
    return this.#live?.state === "driving";
  }

  get own() {
    return [...this.#tabs].filter(([tab, { own }]) => own && tab.isConnected && !tab.closing).map(([tab]) => tab);
  }

  has(tab) {
    return this.#tabs.has(tab);
  }

  /** What ArcMod shows of it in the sidebar, or null. Its own tabs stay in their folder until they're closed. */
  told(id, name) {
    const live = this.#live;
    const works = !!live && live.state !== "queued";
    const step = this.#step && Date.now() - this.#step.at < STEP ? this.#step : null;
    const its = [...this.#tabs].map(([tab, there]) => ({ tab, own: there.own, pose: this.#wears(live, step, tab, there) })).filter(({ tab, own, pose }) => tab.isConnected && !tab.closing && (own || works || pose));
    if (!its.length) return null;
    return {
      id, name, works, faces: isOn("show.faces"), folder: isOn("show.folders") && !this.#loose,
      pose: this.#headPose(live, step),
      note: { asking: "Needs you", driving: "You’re driving", queued: "Waiting" }[live?.state] ?? (!live && this.#ended?.how === "failed" ? "Couldn’t finish" : ""),
      tabs: its.map(({ tab, own, pose }) => ({ page: tab.id, own, pose })),
    };
  }

  // The face on a tab in the sidebar: on every one the task uses, and after it
  // until the user has seen what is there. The rules are Zen Agents'.
  #wears(live, step, tab, there) {
    if (!live) {
      if (!this.#ended) return "";
      const { how, at } = this.#ended;
      if (!there.unread && !(there.seen && Date.now() - there.seen < ENDED) && Date.now() - at >= (tab.selected ? ENDED : 0)) return "";
      return { failed: "stuck", stopped: "watch" }[how] ?? "done";
    }
    if (live.state === "queued") return "";
    if (live.state === "asking") return "hand";
    if (live.state === "driving") return "drive";
    if (step?.tab === tab) return step.pose;
    if (tab.busy) return "load";
    return !this.#step || this.#step.tab === tab ? "think" : "watch";
  }

  #headPose(live, step) {
    if (live) return { asking: "hand", driving: "drive", queued: "watch" }[live.state] ?? step?.pose ?? "think";
    const fresh = this.#ended && (Date.now() - this.#ended.at < ENDED || [...this.#tabs.values()].some(({ unread }) => unread));
    return (fresh && { done: "done", failed: "stuck" }[this.#ended.how]) || "watch";
  }

  /** The cross on its folder: it stops, and the tabs it opened are closed. */
  dismiss() {
    if (!this.#live) return this.finish() || this.closeOwn();
    this.#dismissed = true;
    this.#host.cancel(this.#id);
  }

  letGo() {
    this.#loose = true;
    this.#draw();
  }

  /** Closes the tabs it opened, also of a task that was stopped. */
  closeOwn() {
    if (this.#live) return;
    // Pinned ones are asked for first: a tab can have been pinned a moment ago.
    tabs.refresh().catch(() => {}).then(() => {
      for (const tab of this.own) if (!tab.pinned) tabs.close(tab).catch(() => {});
      this.#onFinished(this.#id);
      this.#draw();
    });
  }

  heard({ type, how, words }) {
    if (type === "name") return this.#drawn();
    if (type === "end") {
      this.#touched = new WeakSet();
      this.#typed = new WeakSet();
      this.#ended = { how, words, at: Date.now() };
      this.#step = null;
      for (const [tab, there] of this.#tabs) Object.assign(there, { unread: how !== "stopped" && !tab.selected, seen: 0 });
      if (this.#dismissed) this.closeOwn();
    }
    this.#draw();
    if (type !== "text") this.#tell(type === "end" && how !== "stopped" ? { how, words } : null);
  }

  // Arc isn't in front: the Mac says that it is done, or needs the user.
  #tell(ended) {
    const question = this.#live?.question?.text;
    if (!question) this.#told = null;
    if (tabs.active || (!ended && (!question || question === this.#told)) || !isOn("notify")) return;
    this.#told = question ?? null;
    const name = this.#live?.name ?? this.#name;
    const title = ended ? (ended.how === "failed" ? `${name} couldn’t finish` : `${name} is done`) : `${name} needs you`;
    this.#ui.notify(title, ended ? ended.words : question);
  }

  /** The user clicked or typed in a tab it works in. */
  yield() {
    if (this.#live?.state !== "asking") this.#host.pause(this.#id);
  }

  takeOver() {
    if (!this.#host.pause(this.#id)) return;
    const last = this.#step?.tab;
    if (!this.has(tabs.front) && last && this.has(last)) tabs.show(last).catch(() => {});
  }

  handBack() {
    return this.#host.resume(this.#id);
  }

  touched(tab, typed) {
    if (!this.#ended) return;
    this.#touched.add(tab);
    if (typed) this.#typed.add(tab);
  }

  /** How many tabs of its own there are to be done with. */
  get #left() {
    return isOn("done") ? this.#host.leftover(this.#id) : 0;
  }

  /**
   * Whether ⌘↩ means Done now: while its chat is there, and for a moment after
   * it ended, unless the user has begun something in the tab in front.
   */
  offersDone(tab) {
    if (!this.#ended || !this.#left) return false;
    // With its chat beside the page it's clear what is meant, but for a page being written in, such as an email.
    if (!this.#typed.has(tab) && (this.#isCardShown(this.#id) || this.#isChatShown(this.#id))) return true;
    if (!tab || this.#touched.has(tab)) return false;
    return (this.has(tab) || this.own.length > 0) && Date.now() - this.#ended.at < ENDED;
  }

  finish() {
    if (!this.#host.closeTabs(this.#id)) return false;
    this.#onFinished(this.#id);
    return true;
  }

  // MARK: drawing it

  // Where everything stands now; again when the step has run its time.
  #draw() {
    clearTimeout(this.#timer);
    const live = this.#live;
    const now = Date.now();
    const step = this.#step && now - this.#step.at < STEP ? this.#step : null;
    const since = this.#ended ? now - this.#ended.at : 0;
    for (const [tab, there] of this.#tabs) {
      if (!tab.isConnected || tab.closing) {
        this.#tabs.delete(tab);
        continue;
      }
      if (there.unread && tab.selected && tabs.active) {
        there.seen ||= now;
        if (now - there.seen >= SEEN) there.unread = false;
      }
      const bar = tab.selected ? this.#bar(live, step, tab, since) : null;
      // Turned off, it still comes when it is the user's turn.
      const shown = bar && (isOn("show.bar") || bar.light) ? bar : null;
      const works = !!live && live.state !== "queued";
      this.#put(tab, there, shown || (works && tab.selected) ? { bar: shown, pose: this.#pose(live, step, tab), pointer: works && live.state !== "driving" && isOn("show.pointer") } : null);
    }
    this.#drawn();
    const next = step ? STEP - (now - step.at) : this.#ended && since < ENDED ? ENDED - since : live ? 1500 : [...this.#tabs.values()].some(({ seen }) => seen && now - seen < ENDED) ? 500 : 0;
    if (next) this.#timer = setTimeout(() => this.#draw(), next + 30);
  }

  // Sent only when it says something else, or the page is another.
  #put(tab, there, what) {
    const { bar, ...rest } = what ?? {};
    const shown = what && { ...rest, bar: bar && { words: bar.words, light: !!bar.light, buttons: bar.buttons.filter(Boolean).map(({ id, label, words, keys }) => ({ id, label, words, keys })) } };
    there.runs = new Map((bar?.buttons ?? []).filter(Boolean).map(({ id, run }) => [id, run]));
    const key = JSON.stringify(shown) + (shown ? `${tab.url} ${tab.busy}` : "");
    if (key === there.drawn) return;
    there.drawn = key;
    askTop(tab, "show", shown);
    if (bar) this.#listen(tab, there);
  }

  async #listen(tab, there) {
    if (there.listens) return;
    there.listens = true;
    while (this.#tabs.get(tab) === there && there.runs?.size) {
      const answer = await askTop(tab, "pressed", undefined, Infinity);
      if (!answer) break; // the page went away; it is drawn anew
      there.runs.get(answer.value)?.();
      if (!answer.value) break;
    }
    there.listens = false;
    there.drawn = "";
  }

  #pose(live, step, tab) {
    if (!live) return { failed: "stuck", done: "done" }[this.#ended?.how] ?? "watch";
    if (live.state === "asking") return "hand";
    return step?.tab === tab ? step.pose : "think";
  }

  // { words, light, buttons }, or null when there is nothing to say.
  #bar(live, step, tab, since) {
    if (this.#isCardShown(this.#id)) return null;
    // Once it has ended, nobody else says who it was.
    const name = (this.#name = live?.name ?? this.#name);
    const chat = !this.#isChatShown(this.#id) && { id: "chat", words: "Show Chat", label: "Show what it did and said", run: () => this.#showChat(this.#id) };
    if (!live) {
      if (!this.#ended || since >= ENDED) return null;
      const { how, words } = this.#ended;
      const says = how === "stopped" ? `You stopped ${name}` : how === "failed" ? `${name} couldn’t finish` : words ? `Done · ${words}` : `${name} is done`;
      const left = how === "done" && this.#left;
      return { words: says, buttons: how === "stopped" ? [] : [left && { id: "done", words: "Done", keys: "⌘↩", label: doneWith(left), run: () => this.finish() }, chat] };
    }
    if (live.state === "queued") return null;
    const stop = { id: "stop", words: "Stop", label: "Stop", run: () => this.#host.cancel(this.#id) };
    if (live.state === "asking") return { words: live.question.kind === "permit" ? `${name} needs your OK` : `${name} has a question`, light: true, buttons: [chat && { ...chat, words: "Answer" }, stop] };
    if (live.state === "driving") return { words: "You’re driving", light: true, buttons: [{ id: "back", words: "Hand Back", keys: "⌘↩", label: `Hand back to ${name}`, run: () => this.handBack() }, stop] };
    const words = step ? (step.tab === tab ? step.words : `${name} is working in another tab`) : `${name} is working in this tab`;
    return { words, buttons: [{ id: "over", words: "Take Over", keys: "⌘.", label: `Take over from ${name}`, run: () => this.takeOver() }, stop, chat] };
  }

  #leave(tab) {
    const there = this.#tabs.get(tab);
    this.#tabs.delete(tab);
    if (!there || !tab.isConnected) return;
    if (there.drawn !== "null") askTop(tab, "show", null);
  }
}
