// Reads a page: its text as a person would see it, and what is selected in it.
// Runs in a world of its own in the page (main.mjs), which the page's scripts
// can't reach.

const ENOUGH = 400000;
// The last ones are ours (mail-row.mjs, show.mjs).
const SKIPPED = new Set(["script", "style", "noscript", "template", "svg", "head", "object", "embed", "canvas", "datalist", "agents-button", "agents-show"]);
const CELLS = new Set(["td", "th"]);
// What is typed into these is never read.
const SECRET = /(^|\s)(cc-|current-password|new-password|one-time-code)/i;

// Fields that say what they hold by their name only.
const SECRET_NAME = /pass-?(word|wort|code|phrase)|passwd|\bpwd\b|contrase|mot.?de.?passe|\b(cvc|cvv|csc|otp|totp|pin)\b|(card|karten|cc)[-_ ]?(number|num|nummer|no)\b|security.?code|one.?time|verification.?code/i;
/** Fields that were a password's before the page showed what is in them. */
const was = new WeakSet();

/** Remembers those, from when the page is first read or worked in. */
export function watchSecrets(document) {
  new MutationObserver((changes) => {
    for (const { target, oldValue } of changes) if (oldValue?.toLowerCase() === "password") was.add(target);
  }).observe(document, { subtree: true, attributes: true, attributeFilter: ["type"], attributeOldValue: true });
}

export function isSecret(field) {
  if (field.type === "password" || was.has(field) || SECRET.test(field.getAttribute("autocomplete") ?? "")) return true;
  if (!isTextField(field)) return false;
  return [field.name, field.id, field.placeholder, field.getAttribute("aria-label"), field.labels?.[0]?.textContent].some((text) => text && text.length < 80 && SECRET_NAME.test(text));
}

const isTextField = (field) => field.localName === "input" && /^(text|search|url|tel|email|password|number)$/.test(field.type);

/** { text, put }: put(words) is there when the text can be edited. */
export function selectionOf(win) {
  const { document } = win;
  const field = document.activeElement;
  if (field && ["input", "textarea"].includes(field.localName)) {
    const isText = field.localName === "textarea" || isTextField(field);
    if (isSecret(field) || !isText) return null;
    const { selectionStart: start, selectionEnd: end } = field;
    const text = field.value.slice(start, end);
    if (text) {
      const put = (words) => {
        if (!field.isConnected || field.value.slice(start, end) !== text) return false;
        field.focus();
        field.setSelectionRange(start, end);
        return insert(document, text, words, () => field.value.slice(start, end) !== text);
      };
      return { text, put: field.readOnly || field.disabled ? null : put };
    }
  }

  const selection = win.getSelection();
  const text = selection?.toString() ?? "";
  if (!text || !selection.rangeCount) return null;
  const range = selection.getRangeAt(0).cloneRange();
  const host = editorOf(range.startContainer);
  if (!host || host !== editorOf(range.endContainer)) return { text, put: null };
  const put = (words) => {
    if (!host.isConnected) return false;
    host.focus();
    selection.removeAllRanges();
    selection.addRange(range);
    if (selection.toString() !== text) return false;
    const before = host.textContent;
    return insert(document, text, words, () => host.textContent !== before);
  };
  return { text, put };
}

/** The outermost element the text at `node` is edited in, or null. */
function editorOf(node) {
  let el = node.nodeType === 1 ? node : node.parentElement;
  if (el?.ownerDocument.designMode === "on") return el.ownerDocument.body;
  if (!el?.isContentEditable) return null;
  while (el.parentElement?.isContentEditable) el = el.parentElement;
  return el;
}

// As if typed: the page hears of it, and ⌘Z takes it back. An editor may do
// the work itself and say no, so what counts is whether the text changed.
function insert(document, old, words, changed) {
  const around = old.match(/^(\s*)[\s\S]*?(\s*)$/);
  document.execCommand("insertText", false, around[1] + words.trim() + around[2]);
  return changed();
}

/** What a person would see on the page, as lines of text. */
export class Reader {
  #win;
  #lines = [];
  #line = "";
  #size = 0;
  #start = "";
  /** Gives what can be used its ref, when a task reads. */
  #hands;
  /** How many table cells deep: what is in one stays on its row. */
  #cells = 0;

  constructor(win, hands) {
    this.#win = win;
    this.#hands = hands;
  }

  read(body = this.#win.document.body) {
    if (body) this.#element(body);
    this.#break();
    return this.#lines.join("\n").replace(/\n{3,}/g, "\n\n").trim();
  }

  #break() {
    if (this.#cells) return this.#say(" ");
    const line = this.#line.trimEnd();
    this.#line = "";
    if (!line.trim()) return;
    this.#lines.push(this.#start + line);
    this.#size += line.length;
    this.#start = "";
  }

  #gap() {
    this.#break();
    if (this.#cells) return;
    if (this.#lines.at(-1)) this.#lines.push("");
  }

  #say(text) {
    const words = text.replace(/\s+/g, " ");
    if (!this.#line && words === " ") return;
    this.#line += !this.#line || this.#line.endsWith(" ") ? words.trimStart() : words;
  }

  #nodes(nodes) {
    for (const node of nodes) {
      if (this.#size > ENOUGH) return;
      if (node.nodeType === 3) this.#say(node.data);
      else if (node.nodeType === 1) this.#element(node);
    }
  }

  #inside(el) {
    const shadow = el.shadowRoot;
    if (shadow) return this.#nodes(shadow.childNodes);
    if (el.localName === "slot") {
      const given = el.assignedNodes();
      if (given.length) return this.#nodes(given);
    }
    this.#nodes(el.childNodes);
  }

  #element(el) {
    const name = el.localName;
    if (SKIPPED.has(name)) return;
    const style = this.#win.getComputedStyle(el);
    if (!style || style.display === "none") return;
    if (style.display !== "contents" && !el.checkVisibility({ visibilityProperty: true })) {
      // Something inside can still be made visible again.
      if (style.visibility === "visible") return;
      for (const child of el.children) this.#element(child);
      return;
    }

    const field = ["input", "textarea", "select"].includes(name);
    const mark = this.#hands?.mark(el, style);
    if (mark && !field) {
      const { ref, kind, state, whole } = mark;
      const words = `${ref} ${kind}${mark.name && (whole || kind === "editor") ? `: ${mark.name}` : ""}${state ? ` (${state})` : ""}`;
      this.#say(` [${words}] `);
      if (whole) return;
    }

    switch (name) {
      case "br":
        return this.#break();
      case "hr":
        return this.#gap();
      case "img":
        if (el.alt.trim()) this.#say(` [image: ${el.alt}] `);
        return;
      case "input":
      case "textarea":
      case "select":
        return this.#field(el, mark);
      case "pre":
        if (this.#cells) return this.#say(el.innerText);
        this.#gap();
        this.#lines.push(el.innerText);
        this.#size += el.innerText.length;
        return this.#gap();
    }

    const heading = name.match(/^h([1-6])$/)?.[1] ?? (el.getAttribute("role") === "heading" ? el.getAttribute("aria-level") || 2 : 0);
    if (heading) {
      this.#gap();
      this.#start = `${"#".repeat(Math.min(Number(heading) || 2, 6))} `;
      this.#inside(el);
      this.#gap();
      this.#start = "";
    } else if (CELLS.has(name)) {
      if (this.#line) this.#line += " | ";
      this.#cells += 1;
      this.#inside(el);
      this.#cells -= 1;
    } else if (name === "li") {
      this.#break();
      this.#start = "- ";
      this.#inside(el);
      this.#break();
      this.#start = "";
    } else if (name === "p") {
      const start = this.#start;
      if (start) this.#break();
      else this.#gap();
      this.#start = start;
      this.#inside(el);
      this.#gap();
    } else if (/^(inline|contents|ruby)/.test(style.display)) {
      this.#inside(el);
    } else {
      const start = this.#start;
      this.#break();
      this.#start = start;
      this.#inside(el);
      this.#break();
    }
  }

  #field(el, mark) {
    const ref = mark ? `${mark.ref} ` : "";
    const disabled = mark?.state ? ` (${mark.state})` : "";
    const name = (el.labels?.[0]?.innerText || el.getAttribute("aria-label") || el.placeholder || el.name || "").replace(/\s+/g, " ").trim().slice(0, 80);
    const { type } = el;
    if (type === "hidden") return;
    let value;
    if (isSecret(el)) value = "(hidden)";
    else if (type === "checkbox" || type === "radio") value = el.checked ? "on" : "off";
    else if (el.localName === "select") value = [...el.selectedOptions].map((option) => option.label).join(", ");
    else if (["submit", "button", "reset", "image"].includes(type)) return this.#say(` [${ref}${ref ? "button: " : ""}${el.value || name || type}${disabled}] `);
    else value = el.value.slice(0, 2000);
    if (ref) this.#say(` [${ref}${el.localName === "select" ? "list" : type === "checkbox" || type === "radio" ? type : "field"}: ${name || "no name"} = ${value || "(empty)"}${disabled}] `);
    else this.#say(` [${[name, value].filter(Boolean).join(": ") || "empty field"}] `);
  }
}
