// The ⌘J card: a question about the page, asked and answered over it. It shows
// one thing, the newest answer or what is being done now; the whole chat is an
// ordinary one, for the sidebar.

import { ChatView } from "./chat-view.mjs";
import { iconButton } from "./icons.mjs";
import { copy } from "./transcript.mjs";

export class Quick {
  #host;
  #ui;
  #pages;
  #toChat;
  #desk;
  #keys = "";
  #box = null;
  #view = null;
  #tab = null;
  #onShown;
  /** Tabs whose card was closed while its chat was still at work. */
  #left = new WeakMap();
  #undo = [];
  /** Ends what the open box listens to. */
  #ends = [];

  /** @param {(id: string|null, draft: string) => void} toChat Opens the sidebar.
   * @param {() => void} onShown The card came, went or shows another chat. */
  constructor({ host, ui, pages, desk, toChat, onShown }) {
    this.#onShown = onShown;
    this.#desk = desk;
    this.#host = host;
    this.#ui = ui;
    this.#pages = pages;
    this.#toChat = toChat;
    // It is about the page it came up over.
    this.#undo.push(ui.onTabSelect(() => this.close()));
    this.#undo.push(ui.onPageChange(() => this.#view?.showContext()));
  }

  remove() {
    for (const step of this.#undo.splice(0)) step();
    this.close({ still: true });
  }

  get isOpen() {
    return !!this.#box;
  }

  /** How its shortcut is written, for the hint. */
  set keys(text) {
    this.#keys = text;
  }

  /** Whether it shows this chat now. */
  isShowing(id) {
    return !!this.#view && this.#view.chat?.id === id;
  }

  /** @param {string} [asked] The chat to show; without it, the one left at work in this tab, or a new one. */
  open(asked) {
    if (this.#box && asked) this.close({ still: true });
    if (this.#box) return this.#view.input.focus();
    const { tab } = this.#ui;
    const { document } = this.#ui;
    const make = (tag, className, text) => {
      const element = document.createElement(tag);
      element.className = className;
      if (text) element.textContent = text;
      return element;
    };
    const box = make("div", "za-root");
    box.id = "agents-quick";
    box.setAttribute("role", "dialog");
    box.setAttribute("aria-label", "Ask about this page");

    let id = asked ?? this.#left.get(tab) ?? null;
    this.#left.delete(tab);
    const resumed = id;
    const view = new ChatView({
      host: this.#host,
      document,
      pages: this.#pages,
      openLink: (url) => this.#ui.openLink(url),
      placeholder: (name) => `Ask ${name}…`,
      followUp: "Ask a follow-up…",
      showMenu: (...about) => this.#ui.showMenu(...about),
      openSettings: () => this.#ui.openSettings(),
      desk: this.#desk,
      latest: true,
      send: "Run",
      place: () => ({ began: (begun) => (id = begun), isHere: () => this.#view === view }),
      primary: (view) => {
        const last = view.chat?.messages.at(-1);
        if (last?.role !== "assistant" || !last.text) return null;
        // Half an answer is no replacement.
        const target = last.stopped ? null : view.target;
        return { name: target ? "Replace" : "Copy", run: () => this.#handOver(view, last.text, target) };
      },
      onChange: (chat) => update(chat),
      onDone: () => {
        this.close();
        this.#ui.focusPage();
      },
    });
    const update = async (chat) => {
      // Seen before it is filled, or it can't go to its end.
      view.transcript.hidden = false;
      const shown = await view.show(chat);
      if (shown === null) return this.close(); // deleted
      if (!shown || this.#view !== view) return;
      // A task at work needs no box to write in, until it asks something.
      const live = this.#host.live(chat);
      const working = !!live?.task && live.state !== "asking";
      const began = working && !box.classList.contains("za-working");
      box.classList.toggle("za-working", working);
      take.hidden = !working || live.state === "driving";
      if (began) this.#ui.focusPage();
      else if (live?.state === "asking") view.input.focus();
      this.#onShown();
    };
    view.transcript.hidden = true;

    const toChat = iconButton(document, "chat", `Open in chat${this.#keys ? ` (${this.#keys})` : ""}`, () => this.expand());
    toChat.classList.add("za-to-chat");
    const foot = make("div", "za-quick-foot");
    const take = make("button", "za-quiet za-take", "Take Over");
    take.append(make("kbd", "", "⌘."));
    take.hidden = true;
    take.addEventListener("click", () => this.#host.pause(view.chat.id));
    foot.append(toChat, view.add, view.model, view.mode, take, view.done, view.task, view.send);
    box.append(view.context, view.transcript, view.input, foot, view.list);

    this.#ends.push(
      this.#ui.onEscape(box, () => {
        if (view.closeList()) return;
        this.close();
        this.#ui.focusPage();
      }),
      // Back to the page with nothing asked or typed: it was only in the way.
      // Focus alone doesn't say so: pages like Gmail take it by themselves.
      this.#ui.onPressOutside(box, () => {
        if (!id && !view.draft) this.close();
      }),
    );

    this.#box = box;
    this.#view = view;
    this.#tab = tab;
    this.#ui.showOverPage(box);
    view.input.focus();
    if (resumed) update(resumed);
    else this.#onShown();
  }

  close({ still = false } = {}) {
    const box = this.#box;
    if (!box) return;
    this.#box = null;
    const id = this.#view.chat?.id;
    if (id && this.#host.live(id)) this.#left.set(this.#tab, id);
    for (const end of this.#ends.splice(0)) end();
    this.#view.remove();
    this.#view = null;
    this.#ui.hideOverPage(box, still);
    this.#onShown();
  }

  // Return on an answer: in place of the words it is about, or copied.
  async #handOver(view, text, target) {
    if (target) {
      // The page's own editor has to have the focus to take it.
      this.#ui.focusPage();
      if (await target.replace(text)) return this.close();
    }
    copy(text);
    if (this.#view !== view) return;
    view.say(target ? "Couldn't replace it, so it's copied" : "Copied");
    this.#ui.document.defaultView.setTimeout(() => {
      if (this.#view !== view) return;
      this.close();
      this.#ui.focusPage();
    }, target ? 2000 : 600);
  }

  /** Into the sidebar, with the chat so far or the words not yet sent. */
  async expand() {
    const view = this.#view;
    if (!view) return;
    // Just sent, it has a chat before it shows it.
    const sent = await view.sent;
    if (this.#view !== view) return;
    const id = sent ?? view.chat?.id ?? null;
    const { draft } = view;
    this.close();
    this.#toChat(id, draft);
  }
}
