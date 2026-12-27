// What was said in a chat, with the answer being written at its end.

import { tell } from "../arc/native.mjs";
import { isOn } from "./settings.mjs";
import { MarkdownView } from "./markdown.mjs";
import { Face, poseOf } from "./face.mjs";
import { iconButton, setIcon } from "./icons.mjs";

export function copy(text) {
  tell("copy", { text });
}

// What to do about an error that the user can put right, with a command to copy.
const HELP = {
  claude: {
    missing: { text: "Install it with the command below, then ask again.", command: "curl -fsSL https://claude.ai/install.sh | bash" },
    auth: { text: "Sign in with this command in Terminal, then ask again.", command: "claude auth login" },
  },
  codex: {
    missing: { text: "Install it with the command below, then ask again.", command: "npm install -g @openai/codex" },
    auth: { text: "Sign in with this command in Terminal, then ask again.", command: "codex login" },
  },
  agy: {
    missing: { text: "Install it with the command below, then ask again.", command: "brew install --cask antigravity-cli" },
    auth: { text: "Open it with this command in Terminal and sign in there, then ask again.", command: "agy" },
  },
};

// Everything it thought, said and did on the way to an answer, in order. Open,
// and folded away with a press.
class Steps {
  #document;
  #openLink;
  #fade;
  #summary;
  #rows = [];

  constructor(document, openLink, fade = false) {
    this.#document = document;
    this.#openLink = openLink;
    this.#fade = fade;
    this.element = document.createElement("details");
    this.element.className = "za-steps";
    this.element.open = isOn("steps.open", false);
    this.element.hidden = true;
    this.#summary = document.createElement("summary");
    this.element.append(this.#summary);
  }

  show(steps) {
    this.element.hidden = !steps.length;
    const words = `${steps.length} ${steps.length === 1 ? "step" : "steps"}`;
    if (this.#summary.textContent !== words) this.#summary.textContent = words;
    for (const { element } of this.#rows.splice(steps.length)) element.remove();
    for (const [at, { kind, text, failed = false }] of steps.entries()) {
      const row = (this.#rows[at] ??= this.#row(kind));
      if (row.text === text && row.failed === failed) continue;
      Object.assign(row, { text, failed });
      if (row.view) row.view.show(text);
      else row.element.textContent = failed ? `${text} (didn’t work)` : text;
    }
  }

  #row(kind) {
    const element = this.#document.createElement("div");
    element.className = `za-step za-step-${kind}`;
    this.element.append(element);
    return { element, view: kind === "did" ? null : new MarkdownView(element, this.#openLink, { fade: this.#fade }) };
  }
}

export class Transcript {
  #document;
  #scroller;
  #openLink;
  /** The chat drawn, and how many of its messages are. */
  #shown = { id: undefined, count: 0 };
  #live = null;

  #answer;
  #handBack;
  #latest;

  /**
   * @param {boolean} [options.latest] Only the newest response, or what is going on now.
   * @param {(yes: boolean) => void} options.answer Hears the user's OK or no.
   * @param {() => void} options.handBack Lets a paused task go on.
   */
  constructor(scroller, { openLink, answer, handBack, latest = false }) {
    this.#latest = latest;
    this.#answer = answer;
    this.#handBack = handBack;
    this.#document = scroller.ownerDocument;
    this.#scroller = scroller;
    this.#openLink = openLink;
  }

  /** @param {object|null} chat As AgentHost.view gives it; null: a new chat. */
  show(chat) {
    if (this.#latest) return this.#showLatest(chat);
    const id = chat?.id ?? null;
    const { id: was } = this.#shown;
    const another = was !== id;
    const follow = another || this.#atEnd;
    if (another) {
      this.#scroller.replaceChildren();
      this.#shown = { id, count: 0 };
      this.#live = null;
    }
    const messages = chat?.messages ?? [];
    // Opened while it worked, they stay open.
    const isOpen = !!this.#live?.steps?.element.open;
    this.#live?.element.remove();
    this.#live = null;
    const fresh = messages.slice(this.#shown.count);
    this.#shown.count = messages.length;
    // Just sent, not an older chat being opened.
    const sent = fresh.length === 1 && fresh[0].role === "user" && (!another || (was === null && messages.length === 1));
    for (const message of fresh) {
      const element = this.#message(message);
      if (isOpen) element.querySelector(".za-steps")?.setAttribute("open", "");
      if (sent) element.classList.add("za-sent");
      this.#scroller.append(element);
    }
    if (chat?.live) {
      this.showLive(chat.live);
      if (isOpen && !fresh.length) this.#live.steps.element.open = true;
    }
    // Your own words just sent are always brought into view.
    if (follow || fresh.some(({ role }) => role === "user")) this.#toEnd();
  }

  #showLatest(chat) {
    const live = chat?.live;
    const last = chat?.messages.at(-1);
    // Its question is the newest thing said; otherwise what was is past.
    const said = last && last.role !== "user" && (!live || live.question?.kind === "ask") ? [this.#message(last)] : [];
    // What is being drawn stays, so the face doesn't begin again.
    if (!live || said.length) this.#live = null;
    this.#scroller.replaceChildren(...said, ...(this.#live ? [this.#live.element] : []));
    if (live) this.showLive(live);
    else this.#scroller.scrollTop = 0;
  }

  /** The answer as far as it is written. */
  showLive(live) {
    const follow = this.#atEnd;
    if (!live) return;
    if (!this.#live) {
      const element = this.#make("div", "za-message za-assistant");
      const status = this.#make("p", "za-status");
      const body = this.#make("div", "za-body");
      const steps = this.#latest ? null : new Steps(this.#document, this.#openLink, true);
      const words = this.#make("span");
      const face = new Face(this.#document);
      status.append(face.element, words);
      element.append(...(steps ? [steps.element] : []), body, status);
      this.#scroller.append(element);
      this.#live = { element, status, words, face, steps, view: new MarkdownView(body, this.#openLink, { fade: true }) };
    }
    // What it is doing at this moment is said under them, by its face.
    const now = !this.#latest && live.state === "reading" && live.steps.at(-1)?.kind === "did" ? live.steps.at(-1) : null;
    this.#live.steps?.show(now ? live.steps.slice(0, -1) : live.steps);
    this.#live.view.show(live.text);
    const { question } = live;
    const wants = live.state === "driving" ? "driving" : question?.kind === "permit" ? "permit" : "";
    if (wants !== (this.#live.wants ?? "")) {
      this.#live.card?.remove();
      this.#live.card = wants === "driving" ? this.#paused(live.name) : wants ? this.#permit(question) : null;
      this.#live.wants = wants;
      if (this.#live.card) this.#live.element.append(this.#live.card);
    }
    const asking = question?.kind === "permit" ? "" : "Waiting for your answer";
    this.#live.face.show(poseOf(live));
    this.#live.words.textContent = { queued: "Waiting for another chat to finish…", thinking: live.task ? "Working…" : "Thinking…", reading: now ? `${now.text}…` : live.doing, writing: "", driving: "", asking }[live.state];
    this.#live.status.hidden = !this.#live.words.textContent;
    if (follow) this.#toEnd();
  }

  get #atEnd() {
    const { scrollHeight, scrollTop, clientHeight } = this.#scroller;
    return scrollHeight - scrollTop - clientHeight < 24;
  }

  #toEnd() {
    this.#scroller.scrollTop = this.#scroller.scrollHeight;
  }

  #paused(name) {
    const card = this.#make("div", "za-permit");
    card.append(this.#make("p", "", "You’re driving"), this.#make("p", "za-details", `${name} waits until you hand the tab back (⌘↩ in the page).`));
    const buttons = this.#make("div", "za-permit-buttons");
    const button = this.#make("button", "za-back", "Hand Back");
    button.addEventListener("click", () => this.#handBack());
    buttons.append(button);
    card.append(buttons);
    return card;
  }

  #permit({ text, details }) {
    const card = this.#make("div", "za-permit");
    card.setAttribute("role", "alertdialog");
    card.setAttribute("aria-label", text);
    card.append(this.#make("p", "", text));
    if (details) card.append(this.#make("p", "za-details", details));
    const buttons = this.#make("div", "za-permit-buttons");
    for (const [label, yes] of [["Don't allow", false], ["Allow", true]]) {
      const button = this.#make("button", yes ? "za-yes" : "za-no", label);
      button.addEventListener("click", () => this.#answer(yes));
      buttons.append(button);
    }
    card.append(buttons);
    return card;
  }

  #message(message) {
    const element = this.#make("div", `za-message za-${message.role}`);
    if (message.role === "user") {
      const about = [...[message.page, ...(message.pages ?? [])].map((page) => page?.title || page?.url), message.selection && `“${message.selection.replace(/\s+/g, " ").slice(0, 80)}”`].filter(Boolean);
      for (const each of about) element.append(this.#make("div", "za-about", each));
      element.append(this.#make("div", "za-body", message.text));
    } else if (message.role === "note") {
      element.textContent = message.text;
    } else if (message.role === "error") {
      this.#error(element, message);
    } else {
      if (message.steps && !this.#latest) {
        const steps = new Steps(this.#document, this.#openLink);
        steps.show(message.steps);
        element.append(steps.element);
      }
      if (message.text) {
        const body = this.#make("div", "za-body");
        new MarkdownView(body, this.#openLink).show(message.text);
        element.append(body);
      }
      const foot = this.#make("div", "za-foot");
      if (message.stopped) foot.append(this.#make("span", "za-status", message.cut ? "Interrupted by a restart. Say “continue” and it goes on" : "Stopped"));
      if (message.text) foot.append(this.#copyButton(message.text));
      element.append(foot);
    }
    return element;
  }

  #error(element, { code, text, resetsAt, provider = "claude" }) {
    element.setAttribute("role", "alert");
    element.append(this.#make("p", "", text));
    if (resetsAt) {
      const when = new Date(resetsAt).toLocaleString(undefined, { weekday: "long", hour: "numeric", minute: "2-digit" });
      element.append(this.#make("p", "", `It resets on ${when}.`));
    }
    const help = HELP[provider]?.[code];
    if (!help) return;
    element.append(this.#make("p", "", help.text), this.#make("code", "za-command", help.command), this.#copyButton(help.command));
  }

  #copyButton(text) {
    const button = iconButton(this.#document, "copy", "Copy", () => {
      copy(text);
      setIcon(button, "check", "Copied");
      this.#document.defaultView.setTimeout(() => setIcon(button, "copy", "Copy"), 1200);
    });
    return button;
  }

  #make(tag, className, text) {
    const element = this.#document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }
}
