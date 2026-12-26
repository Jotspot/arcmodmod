// A chat and the box to write in: the part the sidebar and the ⌘J box share.

import { Transcript } from "./transcript.mjs";
import { handleOf } from "./pages.mjs";
import { tabs } from "./tabs.mjs";
import { TabPicker } from "./tab-picker.mjs";
import { iconOf, setIcon } from "./icons.mjs";
import { isOn, onSetting } from "./settings.mjs";

const MODE_PREF = "agents.mode";
// The mode, the provider and its model.
const PREFS = "agents.";
// Besides the one in front.
const MOST_TABS = 20;

const siteOf = (url) => (URL.parse(url)?.host || "A file on this Mac").replace(/^www\./, "");

export const doneWith = (tabs) => `Done, close ${tabs === 1 ? "its tab" : `its ${tabs} tabs`}`;

export class ChatView {
  #host;
  #pages;
  #document;
  #options;
  #transcript;
  #chat = null;
  #looks = 0;
  #frame = 0;
  #sending = null;
  #selection = null;
  /** What is selected in the page, whether it goes along or not. */
  #selectable = null;
  #picker;
  /** Said beside the chips when there were too many tabs. */
  #limit = "";
  /** The editable words an answer can replace: those last sent along. */
  #target = null;
  #selectionLooks = 0;
  /** Tabs added by the user: by chat id, or for a chat not yet begun by the tab it is in. */
  #added = new Map();
  #loose = new WeakMap();
  #unsubscribe;
  #unsettle;
  #untabbed;

  /**
   * @param {object} options
   * @param {(name: string) => string} options.placeholder Given who answers.
   * @param {Function} options.showMenu As in ui.mjs.
   * @param {Function} options.openSettings As there too.
   * @param {string} [options.send] What the send button says. Without it, it
   *   is an icon.
   * @param {(view: ChatView) => { name: string, run: Function }|null} [options.primary] What
   *   Return does while nothing is typed and no answer is being written.
   * @param {(id: string) => object} options.desk Makes the tabs of a task.
   * @param {() => { began: Function, isHere: Function }} options.place Where a
   *   message is being sent from: began(id) hears its chat, isHere() says
   *   whether that place is still the one shown.
   * @param {boolean} [options.latest] Show only the newest response.
   * @param {Function} [options.onDone] The user is done with a task, and its tabs are closed.
   * @param {Function} options.onChange The chat shown has changed or is gone.
   * @param {string} [options.followUp] The placeholder once something was said.
   * @param {Function} [options.onChoice] Another provider or mode was chosen.
   * @param {Function} options.onList The list of chats has changed.
   */
  constructor({ host, document, pages, openLink, ...options }) {
    this.#host = host;
    this.#pages = pages;
    this.#document = document;
    this.#options = options;
    this.#build();
    this.#transcript = new Transcript(this.transcript, { openLink, answer: (yes) => this.#host.answer(this.#chat.id, yes), handBack: () => this.#host.resume(this.#chat.id), latest: options.latest });
    Services.prefs.addObserver(PREFS, this.#showChoices);
    this.#unsettle = onSetting("page-along", () => this.#drawContext());
    this.#untabbed = tabs.onChange(({ gone }) => gone.length && setTimeout(() => this.#showState(), 0));
    this.#unsubscribe = host.subscribe((event) => this.#heard(event));
    this.showContext();
  }

  remove() {
    this.#unsubscribe();
    this.#untabbed();
    Services.prefs.removeObserver(PREFS, this.#showChoices);
    this.#unsettle();
    this.#looks += 1;
    this.#document.defaultView.cancelAnimationFrame(this.#frame);
  }

  get chat() {
    return this.#chat;
  }

  /** Resolves to its chat's id once a message on its way has one, or to null. */
  get sent() {
    return this.#sending ?? Promise.resolve(null);
  }

  /** What an answer can replace, or null. */
  get target() {
    return this.#target;
  }

  /** The button's words for a moment, after it did something. */
  say(words) {
    this.#label(words);
    this.send.disabled = true;
  }

  get draft() {
    return this.input.value;
  }

  set draft(text) {
    this.#picker.close();
    this.input.value = text;
    this.#fitInput();
    this.#showState();
  }

  /**
   * Shows a chat (null: a new one). Resolves to it, to null if there is none,
   * or to undefined when another was asked for meanwhile.
   */
  async show(id) {
    const look = (this.#looks += 1);
    const chat = id ? await this.#host.view(id) : null;
    if (look !== this.#looks) return undefined;
    const another = this.#chat?.id !== chat?.id;
    this.#chat = chat;
    // Each chat has its own tabs along.
    if (another) {
      this.#picker.close({ tidy: true });
      this.#limit = "";
      this.#drawContext();
    }
    this.#transcript.show(chat);
    this.#showState();
    return chat;
  }

  #heard({ type, id }) {
    if (type === "list") {
      this.#options.onList?.();
    } else if (!id || id !== this.#chat?.id) {
      return;
    } else if (type === "chat") {
      this.#options.onChange(id);
    } else if (type === "end") {
      this.#showState();
    } else if (!this.#frame) {
      // However fast the words come, they are drawn once a frame.
      this.#frame = this.#document.defaultView.requestAnimationFrame(() => {
        this.#frame = 0;
        const live = this.#chat && this.#host.live(this.#chat.id);
        if (live) this.#transcript.showLive(live);
      });
    }
  }

  // MARK: what goes along with a message

  /** The page and selection as they are now, as chips above the box. */
  async showContext() {
    const look = (this.#selectionLooks += 1);
    this.#drawContext();
    const selection = await this.#pages.selection().catch(() => null);
    if (look !== this.#selectionLooks) return;
    this.#selection = selection;
    this.#selectable = selection;
    this.#picker.refresh();
    this.#drawContext();
  }

  #drawContext() {
    const page = this.#pages.current();
    const chips = [];
    if (page?.shared) {
      const icon = this.#make("img");
      icon.src = iconOf(page.url);
      icon.alt = "";
      chips.push(this.#chip("This page", page.title, "Leave this page out", () => this.#pages.share(page, false), icon));
    } else if (page) {
      const add = this.#make("button", "za-quiet za-add", "+ This page");
      add.title = `Let ${this.#name} read ${page.title}`;
      add.addEventListener("click", () => {
        this.#pages.share(page, true);
        this.#drawContext();
        this.input.focus();
      });
      chips.push(add);
    }
    for (const tab of this.#extras) {
      const { title, url } = handleOf(tab);
      const icon = this.#make("img");
      icon.src = iconOf(url);
      icon.alt = "";
      chips.push(this.#chip(title, `${title}\n${url}`, "Leave this tab out", () => this.#extras.delete(tab), icon));
    }
    if (this.#selection) {
      chips.push(this.#chip(`“${this.#selection.text.replace(/\s+/g, " ").slice(0, 60)}”`, "Selected text", "Leave the selected text out", () => (this.#selection = null)));
    }
    if (this.#limit) {
      const limit = this.#make("span", "za-limit", this.#limit);
      limit.setAttribute("role", "status");
      chips.push(limit);
    }
    this.context.replaceChildren(...chips);
    this.context.hidden = !chips.length;
  }

  // The tabs added here, without those closed since or in a space locked since.
  get #extras() {
    const { key, where } = this.#chat ? { key: this.#chat.id, where: this.#added } : { key: this.#pages.tab ?? this, where: this.#loose };
    if (!where.has(key)) where.set(key, new Set());
    const tabs = where.get(key);
    for (const tab of tabs) if (!this.#pages.canRead(tab)) tabs.delete(tab);
    return tabs;
  }

  /** Opens the list of what can go along, as "@" does. */
  pickTabs() {
    this.#refresh();
    this.input.focus();
    this.#picker.toggle();
  }

  /** Closes that list. Returns whether it was open. */
  closeList() {
    return this.#picker.close({ tidy: true });
  }

  #refresh() {
    tabs.refresh().then(() => this.#picker.refresh(), () => {});
  }

  // What the list has: this tab, what is selected, its folder, then the
  // others, the last used first.
  #pickable() {
    const extras = this.#extras;
    const page = this.#pages.current();
    const picked = this.#selectable;
    const folder = this.#pages.folder();
    const entries = [];
    if (page) entries.push({ name: "This tab", about: page.title, url: page.url, chosen: page.shared, run: () => this.#pages.share(page, !page.shared) });
    if (picked) entries.push({ name: "Selection", about: `“${picked.text.replace(/\s+/g, " ").slice(0, 80)}”`, icon: "compose", chosen: !!this.#selection, run: () => (this.#selection = this.#selection ? null : picked) });
    if (folder) {
      entries.push({ name: "All tabs in this folder", about: `${folder.name ? `${folder.name}, ` : ""}${folder.tabs.length + 1} tabs`, icon: "folder", run: () => {
        if (page) this.#pages.share(page, true);
        this.#addTabs(folder.tabs);
      } });
    }
    for (const { tab, title, url, space } of this.#pages.others()) {
      entries.push({ name: title, about: siteOf(url), url, space, chosen: extras.has(tab), run: () => extras.delete(tab) || this.#addTabs([tab]) });
    }
    return entries;
  }

  #addTabs(tabs) {
    const extras = this.#extras;
    const fresh = tabs.filter((tab) => !extras.has(tab));
    const room = MOST_TABS - extras.size;
    for (const tab of fresh.slice(0, room)) extras.add(tab);
    const left = fresh.length - Math.max(room, 0);
    this.#limit = left > 0 ? `${MOST_TABS} tabs can be added, so ${left === 1 ? "one was" : `${left} were`} left out` : "";
  }

  #chip(words, title, off, remove, icon) {
    const chip = this.#make("span", "za-chip");
    chip.title = title;
    const button = this.#make("button");
    setIcon(button, "close", off);
    button.addEventListener("click", () => {
      remove();
      this.#limit = "";
      this.#drawContext();
      this.input.focus();
    });
    chip.append(...(icon ? [icon] : []), this.#make("span", "", words), button);
    return chip;
  }

  // MARK: sending

  /** Has it do what is written, or what was talked about, in this tab or in tabs of its own. */
  doIt() {
    if (this.task.disabled || this.task.hidden || this.#sending || this.#busy) return false;
    this.#send({ task: true });
    return true;
  }

  /** The user is done with what the task did: the tabs it opened go. */
  finish() {
    if (!this.done.hidden && this.#host.closeTabs(this.#chat.id)) this.#options.onDone?.();
  }

  /** Sends something said for the user, such as a suggestion they pressed. */
  ask(text, about) {
    this.#send({ ...about, text });
  }

  #send({ task = false, text: said = this.input.value } = {}) {
    const text = said.trim() || (task ? "Do it." : "");
    if (text && this.#asking) {
      this.draft = "";
      this.#host.answer(this.#chat.id, text);
      return;
    }
    if (!text || this.#sending || this.#busy) return;
    const place = this.#options.place();
    const about = { page: this.#pages.handle(), pages: [...this.#extras].map(handleOf), selection: this.#selection, task, desk: this.#options.desk };
    const extras = this.#extras;
    this.#sending = (async () => {
      try {
        const id = await this.#host.send(this.#chat?.id ?? null, text, about);
        // They stay with the chat, for what is asked next.
        this.#added.set(id, new Set(extras));
        if (!this.#chat) extras.clear();
        place.began(id);
        if (!place.isHere()) return id;
        this.draft = "";
        // It has gone along once; a follow-up doesn't need it again.
        if (this.#selection) this.#target = this.#selection.editable ? this.#selection : null;
        this.#selection = null;
        this.#limit = "";
        this.#drawContext();
        this.#options.onChange(id);
        return id;
      } catch (err) {
        this.#host.log.error("a message wasn't sent", err);
        return null;
      } finally {
        this.#sending = null;
      }
    })();
  }

  get #busy() {
    return !!this.#chat && !!this.#host.live(this.#chat.id);
  }

  /** It wants to know something, and what is written next is the answer. */
  get #asking() {
    return this.#busy && this.#host.live(this.#chat.id).question?.kind === "ask";
  }

  get #primary() {
    return this.#busy || this.input.value.trim() ? null : (this.#options.primary?.(this) ?? null);
  }

  #showState() {
    const primary = this.#primary;
    const written = !!this.input.value.trim();
    const asking = this.#asking;
    const left = this.#chat && isOn("done") ? this.#host.leftover(this.#chat.id) : 0;
    this.done.hidden = !left;
    if (left) {
      this.done.replaceChildren("Done", this.#make("kbd", "", "⌘↵"));
      this.done.title = doneWith(left);
      this.done.setAttribute("aria-label", doneWith(left));
    }
    this.input.placeholder = asking ? `Answer ${this.#name}` : this.#followUp && this.#chat?.messages.length ? this.#followUp : this.#options.placeholder(this.#name);
    // A task's chat goes on as a task.
    this.send.classList.toggle("za-stops", this.#busy && !(asking && written));
    this.task.hidden = this.#busy || !!this.#chat?.task;
    this.task.disabled = !written && !this.#chat?.messages.length;
    if (this.#busy && !(asking && written)) this.#label("Stop", "stop");
    else this.#label(primary?.name ?? this.#options.send ?? "Send", "send");
    this.send.disabled = !this.#busy && !primary && !written;
  }

  get #followUp() {
    return this.#options.followUp;
  }

  /** Who answers here. */
  get #name() {
    return this.#host.nameOf(this.#chat?.id);
  }

  #showChoices = () => {
    this.#showMode();
    const near = this.#host.nearLimit;
    this.model.textContent = [this.#host.choice, near].filter(Boolean).join(" · ");
    this.model.title = `What answers. Press to choose another${near ? `. ${near} of your Claude limit is used` : ""}`;
    this.model.setAttribute("aria-label", `${this.#host.choice}. ${this.model.title}`);
    setIcon(this.task, "task", `Do it: ${this.#name} does this in your browser (⌘↵)`);
    this.#options.onChoice?.();
    this.#showState();
  };

  #limits() {
    const { limits } = this.#host;
    return limits.length ? [{ models: limits.map((name) => ({ name, plain: true, words: true })) }] : [];
  }

  /** Whether a task asks before it sends, submits or buys. */
  get asksFirst() {
    return Services.prefs.getStringPref(MODE_PREF, "auto") === "ask";
  }

  set asksFirst(asks) {
    Services.prefs.setStringPref(MODE_PREF, asks ? "ask" : "auto");
  }

  #showMode() {
    const asks = this.asksFirst;
    this.mode.textContent = asks ? "Ask" : "Auto";
    this.mode.title = asks ? "Ask: tasks wait for your OK before they submit, send or buy. Press for Auto" : "Auto: tasks do what you asked without stopping for your OK. Press for Ask";
    this.mode.setAttribute("aria-label", this.mode.title);
  }

  #label(words, icon) {
    if (!this.#options.send) return setIcon(this.send, icon, words);
    const hint = this.#make("kbd", "", "↵");
    this.send.replaceChildren(words, ...(words === "Stop" ? [] : [hint]));
    this.send.setAttribute("aria-label", words);
  }

  #fitInput() {
    this.input.style.height = "auto";
    this.input.style.height = `${this.input.scrollHeight}px`;
  }

  #build() {
    this.transcript = this.#make("div", "za-transcript");
    this.transcript.setAttribute("role", "log");
    this.context = this.#make("div", "za-context");
    this.input = this.#make("textarea", "za-input");
    this.input.rows = 1;
    this.input.setAttribute("aria-label", "Message");
    this.input.addEventListener("input", (event) => {
      if (event.data === "@" && isOn("tab-picker")) this.#limit = "";
      if (event.data === "@" && isOn("tab-picker")) this.#refresh();
      if (this.#picker.isOpen || isOn("tab-picker")) this.#picker.typed(event.data);
      this.#fitInput();
      this.#showState();
    });
    this.#picker = new TabPicker({ document: this.#document, input: this.input, gather: () => this.#pickable(), under: () => (this.context.hidden ? this.input : this.context), onChange: () => {
      this.#drawContext();
      this.#fitInput();
      this.#showState();
    } });
    this.list = this.#picker.element;
    this.input.addEventListener("focus", () => {
      this.#host.prepare(this.#chat?.id ?? null);
      this.showContext();
    });
    this.input.addEventListener("keydown", (event) => {
      if (this.#picker.key(event)) return;
      // Return that finishes a word in Japanese or Chinese isn't a send.
      if (event.key !== "Enter" || event.shiftKey || event.isComposing) return;
      event.preventDefault();
      if (event.metaKey && !this.done.hidden && !this.input.value.trim()) this.finish();
      else if (event.metaKey && !this.task.hidden) this.doIt();
      else if (this.#primary) this.#primary.run();
      else this.#send();
    });
    this.done = this.#make("button", "za-done");
    this.done.hidden = true;
    this.done.addEventListener("click", () => this.finish());
    this.send = this.#make("button", "za-send");
    this.send.addEventListener("click", () => {
      if (this.#busy && !(this.#asking && this.input.value.trim())) this.#host.cancel(this.#chat.id);
      else if (this.#primary) this.#primary.run();
      else this.#send();
    });
    this.task = this.#make("button", "za-task za-quiet za-icon-button");
    this.task.addEventListener("click", () => this.doIt());
    this.add = this.#make("button", "za-add-tabs za-quiet za-icon-button");
    setIcon(this.add, "plus", `Add tabs to your message${isOn("tab-picker") ? " (@)" : ""}`);
    // The box keeps the focus, and the list with it.
    this.add.addEventListener("mousedown", (event) => event.preventDefault());
    this.add.addEventListener("click", () => this.pickTabs());
    this.mode = this.#make("button", "za-mode za-quiet");
    this.mode.addEventListener("click", () => (this.asksFirst = !this.asksFirst));
    this.model = this.#make("button", "za-model za-quiet");
    this.model.addEventListener("click", () => this.chooseModel(this.model));
    this.#showChoices();
  }

  /** What answers, in a menu at an element. */
  chooseModel(anchor) {
    this.#options.showMenu(anchor, [...this.#host.choices(), ...this.#limits(), { models: [{ name: "All Settings…", plain: true, settings: true }] }], (model) => (model.settings ? this.#options.openSettings() : this.#host.choose(model)));
  }

  #make(tag, className, text) {
    const element = this.#document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }
}
