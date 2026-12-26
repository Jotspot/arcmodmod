// The chat at the right of the page. It shows the chat of the tab in front, or
// the one pinned in this window.

import { ChatView } from "./chat-view.mjs";
import { iconOf, icon, iconButton, setIcon } from "./icons.mjs";
import { Face, poseOf } from "./face.mjs";
import { isOn } from "./settings.mjs";

const WIDTH_PREF = "agents.sidebar.width";

// The heading a chat of that time is under, and how its time is written there.
function daysAgo(time) {
  const start = new Date();
  start.setHours(0, 0, 0, 0);
  return Math.ceil((start - time) / 86400000);
}
function dayOf(time) {
  const ago = daysAgo(time);
  if (ago <= 0) return "Today";
  if (ago === 1) return "Yesterday";
  if (ago < 7) return "This week";
  return new Date(time).toLocaleDateString(undefined, { month: "long", year: "numeric" });
}
function whenOf(time) {
  const when = new Date(time);
  if (daysAgo(time) <= 1) return when.toLocaleTimeString(undefined, { timeStyle: "short" });
  return when.toLocaleDateString(undefined, daysAgo(time) < 7 ? { weekday: "short" } : { day: "numeric", month: "short" });
}

export class Sidebar {
  #host;
  #ui;
  #tabsOf;
  #document;
  #parts = {};
  #view;
  #undo = [];
  /** Words typed and not sent, by tab, or by this sidebar while a chat is pinned. */
  #drafts = new WeakMap();
  #place = null;

  constructor({ host, ui, pages, desk, tabsOf }) {
    this.#host = host;
    this.#tabsOf = tabsOf;
    this.#ui = ui;
    this.#document = ui.column.ownerDocument;
    this.#view = new ChatView({
      host,
      document: this.#document,
      pages,
      desk,
      openLink: (url) => ui.openLink(url),
      placeholder: (name) => `Message ${name}`,
      showMenu: (...about) => ui.showMenu(...about),
      openSettings: () => ui.openSettings(),
      place: () => this.#sendingFrom(),
      onChange: () => this.#look(),
      // Its tabs are closed, and the chat goes with them.
      onDone: () => this.isOpen && this.toggle(),
      onChoice: () => this.#parts.status && this.#showNow(),
      onList: () => {
        if (!this.#parts.history.hidden) this.#fillList();
        this.#showNeeds();
      },
    });
    this.#build();
    // Also with the keyboard elsewhere in the chat.
    ui.column.addEventListener("keydown", (event) => {
      if (event.key !== "Enter" || !event.metaKey || event.defaultPrevented || this.#parts.talk.hidden) return;
      event.preventDefault();
      this.#view.finish();
    });

    ui.width = Services.prefs.getIntPref(WIDTH_PREF, 380);
    ui.resizeWith(this.#parts.grip, (width) => Services.prefs.setIntPref(WIDTH_PREF, width));
    this.#undo.push(ui.onTabChange(() => this.#look()));
    this.#undo.push(host.subscribe(({ id }) => this.isOpen && id && id === this.#view.chat?.id && this.#showNow()));
    this.#undo.push(ui.onPageChange(() => this.#view.showContext()));
    ui.showColumn(false);
    this.#look();
  }

  remove() {
    for (const step of this.#undo.splice(0)) step();
    this.#view.remove();
    this.#ui.column.replaceChildren();
  }

  get isOpen() {
    return this.#ui.columnOpen;
  }

  /** Whether a chat can be seen in it now. */
  isShowing(id) {
    return this.isOpen && !this.#parts.talk.hidden && this.#view.chat?.id === id;
  }

  get hasFocus() {
    return this.isOpen && this.#ui.column.contains(this.#document.activeElement);
  }

  toggle() {
    this.#setOpen(!this.isOpen);
    if (this.isOpen) this.#look().then(() => this.#view.input.focus());
    else this.#ui.focusPage();
  }

  /** Opens it on a chat from the ⌘J box, or with words not yet sent. */
  async take(id, draft) {
    this.#setOpen(true);
    this.#showList(false);
    if (id) {
      this.#ui.pinned = null;
      this.#ui.setChatOf(this.#ui.tab, id);
    }
    await this.#look();
    if (draft) this.#view.draft = draft;
    this.#view.input.focus();
  }

  #setOpen(open) {
    this.#ui.showColumn(open);
  }

  // MARK: which chat

  get #id() {
    return this.#ui.pinned ?? this.#ui.chatOf(this.#ui.tab);
  }

  #setId(id) {
    if (this.#ui.pinned) this.#ui.pinned = id;
    else this.#ui.setChatOf(this.#ui.tab, id);
  }

  // Shows the chat that belongs here now.
  async #look() {
    if (this.#place) this.#drafts.set(this.#place, this.#view.draft);
    const id = this.#id;
    const chat = await this.#view.show(id);
    if (chat === undefined) return; // another look is on its way
    // Deleted, perhaps from another window.
    if (id && !chat) this.#setId(null);
    const place = this.#ui.pinned ? this : this.#ui.tab;
    if (place !== this.#place) {
      this.#place = place;
      this.#view.draft = this.#drafts.get(place) ?? "";
      this.#view.showContext();
    }
    this.#parts.title.textContent = chat?.title ?? "New chat";
    this.#parts.empty.hidden = !!chat;
    this.#showNow();
    this.#parts.pinned.toggleAttribute("hidden", !this.#ui.pinned);
    this.#showTabs();
    this.#showNeeds();
  }

  // Under its name: what it does, or what will answer.
  #showNow() {
    const id = this.#view.chat?.id;
    const live = id ? this.#host.live(id) : null;
    const words = !live ? [this.#host.choice, this.#host.nearLimit].filter(Boolean).join(" · ") : { asking: "Needs you", driving: "You’re driving", queued: "Waiting…", writing: "Writing…" }[live.state] ?? live.doing ?? (live.task ? "Working…" : "Thinking…");
    if (this.#parts.status.textContent !== words) this.#parts.status.textContent = words;
    this.#parts.face.show(live ? poseOf(live) : "watch");
  }

  // The tabs its task opened, to go to.
  #showTabs() {
    const its = this.#view.chat ? this.#tabsOf(this.#view.chat.id) : [];
    this.#parts.tabs.hidden = !its.length;
    this.#parts.tabs.replaceChildren(...its.map((tab) => {
      const button = this.#make("button", "za-its-tab");
      const image = this.#make("img");
      image.src = iconOf(tab.url);
      image.alt = "";
      button.append(image, this.#make("span", "", tab.title || "New tab"));
      button.title = `${tab.title}\n${tab.url}`;
      button.addEventListener("click", () => (this.#ui.goTo(tab)));
      return button;
    }));
  }

  // The tab a message is sent from, even if another is in front by the time
  // its chat has begun.
  #sendingFrom() {
    const { tab, pinned } = this.#ui;
    const place = pinned ? this : tab;
    return {
      began: (id) => {
        if (!pinned) this.#ui.setChatOf(tab, id);
        this.#drafts.delete(place);
      },
      isHere: () => this.#place === place,
    };
  }

  // MARK: the list of chats

  #showList(on) {
    this.#parts.history.hidden = !on;
    this.#parts.talk.hidden = on;
    this.#parts.chats.setAttribute("aria-expanded", String(on));
    if (!on) return;
    this.#parts.search.value = "";
    this.#fillList();
    this.#parts.search.focus();
  }

  // A task in another chat waits for the user: a dot leads to it.
  #showNeeds() {
    const needs = this.#host.list().some(({ id }) => id !== this.#view.chat?.id && this.#host.live(id)?.state === "asking");
    this.#parts.chats.classList.toggle("za-needs", needs);
    const label = needs ? "Chats: one needs you" : "Chats";
    this.#parts.chats.title = label;
    this.#parts.chats.setAttribute("aria-label", label);
  }

  #fillList() {
    const wanted = this.#parts.search.value.trim().toLowerCase();
    const chats = this.#host.list().filter(({ title, site = "" }) => `${title} ${site}`.toLowerCase().includes(wanted)).map((chat) => ({ chat, live: this.#host.live(chat.id) }));
    const items = [];
    let day = null;
    for (const { chat, live } of chats.sort((a, b) => !!b.live - !!a.live)) {
      const head = live ? "Now" : dayOf(chat.updated);
      if (head !== day) items.push(this.#make("li", "za-day", (day = head)));
      items.push(this.#chatItem(chat, live));
    }
    if (!items.length) items.push(this.#make("li", "za-none", wanted ? "No chat by that name" : "Your chats will be here"));
    this.#parts.list.replaceChildren(...items);
  }

  #chatItem({ id, title, updated, task, page, site, cut }, live) {
    const open = this.#make("button", "za-row");
    const badge = this.#make("span", "za-row-icon");
    if (live) {
      const face = new Face(this.#document);
      face.show(poseOf(live));
      badge.append(face.element);
    } else if (page) {
      const image = this.#make("img");
      image.src = iconOf(page);
      image.alt = "";
      badge.append(image);
    } else {
      badge.append(icon(this.#document, task ? "task" : "bubble"));
    }
    const words = this.#make("span", "za-row-words");
    words.append(this.#make("span", "za-row-title", title), this.#make("span", "za-row-about", [task ? "Task" : "Chat", cut && !live && "Interrupted", site].filter(Boolean).join(" · ")));
    const now = live && (live.state === "asking" ? "Needs you" : live.state === "driving" ? "Paused" : live.state === "queued" ? "Waiting" : "Working");
    open.append(badge, words, now ? this.#make("span", "za-row-now", now) : this.#make("span", "za-row-when", whenOf(updated)));
    open.title = title;
    if (id === this.#view.chat?.id) open.setAttribute("aria-current", "true");
    open.addEventListener("click", () => this.#open(id));
    // A second press means it: there is no undo.
    const remove = iconButton(this.#document, "trash", `Delete ${title}`, () => {
      if (remove.dataset.sure) this.#host.remove(id).catch((err) => this.#host.log.error("a chat wasn't deleted", err));
      remove.dataset.sure = "true";
      remove.textContent = "Delete?";
    });
    remove.addEventListener("blur", () => {
      delete remove.dataset.sure;
      setIcon(remove, "trash", `Delete ${title}`);
    });
    const item = this.#make("li", "za-item");
    item.append(open, remove);
    return item;
  }

  async #open(id) {
    this.#showList(false);
    if (id === null) this.#ui.pinned = null;
    this.#setId(id);
    await this.#look();
    this.#view.input.focus();
  }

  #pin() {
    const { pinned } = this.#ui;
    if (pinned) {
      // It stays with the tab it was unpinned over.
      this.#ui.pinned = null;
      this.#ui.setChatOf(this.#ui.tab, pinned);
    } else if (this.#view.chat) {
      this.#ui.pinned = this.#view.chat.id;
    }
    this.#look();
  }

  // Everything else the head does.
  #more() {
    const { pinned } = this.#ui;
    this.#ui.showMenu(this.#parts.more, [
      { models: [
        ...(this.#view.chat ? [{ name: "Pin in Every Tab", chosen: !!pinned, run: () => this.#pin() }] : []),
        { name: "Ask Before Sending or Buying", chosen: this.#view.asksFirst, run: () => (this.#view.asksFirst = !this.#view.asksFirst) },
      ] },
      { models: [{ name: "Settings…", run: () => this.#ui.openSettings() }] },
    ], ({ run }) => run());
  }

  // MARK: building it

  #build() {
    const parts = this.#parts;
    parts.grip = this.#make("div", "za-grip");
    parts.grip.setAttribute("role", "separator");
    parts.grip.setAttribute("aria-orientation", "vertical");
    parts.grip.setAttribute("aria-label", "Resize the sidebar");
    parts.grip.tabIndex = 0;

    parts.chats = iconButton(this.#document, "chats", "Chats", () => this.#showList(this.#parts.history.hidden));
    parts.chats.setAttribute("aria-expanded", "false");
    parts.title = this.#make("span", "za-title");
    parts.status = this.#make("span", "za-now");
    parts.face = new Face(this.#document);
    parts.face.show("watch");
    const plate = this.#make("div", "za-plate");
    plate.append(parts.face.element);
    const about = this.#make("button", "za-about-chat");
    about.title = "What answers. Press to choose another";
    about.addEventListener("click", () => this.#view.chooseModel(about));
    parts.pinned = icon(this.#document, "pin");
    parts.pinned.setAttribute("hidden", "");
    const name = this.#make("span", "za-name");
    name.append(parts.pinned, parts.title, icon(this.#document, "next"));
    about.append(name, parts.status);
    const middle = this.#make("div", "za-middle");
    middle.append(plate, about);
    parts.fresh = iconButton(this.#document, "compose", "New chat", () => this.#open(null));
    parts.more = iconButton(this.#document, "dots", "More", () => this.#more());
    parts.close = iconButton(this.#document, "close", "Close the chat (⇧⎋)", () => this.toggle());
    const head = this.#make("header", "za-head");
    head.append(parts.chats, parts.fresh, middle, parts.more, parts.close);

    parts.list = this.#make("ul", "za-list");
    parts.search = this.#make("input", "za-search");
    parts.search.placeholder = "Search chats";
    parts.search.setAttribute("aria-label", "Search chats");
    parts.search.addEventListener("input", () => this.#fillList());
    parts.search.addEventListener("keydown", (event) => {
      if (event.key === "Enter" && !event.isComposing) parts.list.querySelector(".za-row")?.click();
    });
    parts.history = this.#make("div", "za-history");
    parts.history.hidden = true;
    parts.history.append(parts.search, parts.list);

    parts.empty = this.#welcome();
    const { context, done, transcript, input, add, task, send, list } = this.#view;
    const line = this.#make("div", "za-line");
    line.append(add, input, done, task, send);
    const composer = this.#make("div", "za-composer");
    composer.append(context, line, list);
    composer.addEventListener("click", ({ target }) => [composer, line].includes(target) && input.focus());
    parts.talk = this.#make("div", "za-talk");
    parts.tabs = this.#make("div", "za-its-tabs");
    parts.talk.append(parts.empty, transcript, parts.tabs, composer);

    this.#ui.column.replaceChildren(parts.grip, head, parts.history, parts.talk);
  }

  // What a new chat shows: the face, and a few things to begin with.
  #welcome() {
    const empty = this.#make("div", "za-empty");
    const face = new Face(this.#document);
    face.show("watch");
    const starts = this.#make("div", "za-starts");
    for (const [name, run] of [
      ["Summarize this page", () => this.#view.ask("Summarize this page.")],
      ["What should I do here?", () => this.#view.ask("What does this page want from me, if anything? Say it in a few short points.")],
      ["Compare some tabs…", () => this.#view.pickTabs()],
    ]) {
      const button = this.#make("button", "", name);
      button.addEventListener("click", run);
      starts.append(button);
    }
    empty.append(face.element, this.#make("p", "za-hello", "What can I do for you?"), this.#make("p", "", `Ask about this page, add more tabs with ${isOn("tab-picker") ? "@" : "+"}, or hand over a task with ⌘↵.`), starts);
    return empty;
  }

  #make(tag, className, text) {
    const element = this.#document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }
}
