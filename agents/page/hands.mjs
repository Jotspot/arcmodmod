// What a task does in a page: finds what can be used, gives each a ref (e12),
// says where to click, and types and scrolls. The clicks and keys themselves
// come from the engine (window/desk.mjs), so a page can't tell them from a
// person's. Nothing here decides
// whether something may be done: look() says what it would do, and the tools
// ask (tools.mjs).

const USABLE =
  "a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button], [role=link], [role=checkbox], [role=radio], [role=switch], " +
  "[role=tab], [role=menuitem], [role=menuitemcheckbox], [role=menuitemradio], [role=option], [role=combobox], [role=textbox], [role=searchbox], [onclick]";
const TYPED = new Set(["text", "search", "email", "tel", "url", "number", ""]);
const SET = new Set(["date", "time", "datetime-local", "month", "week", "color", "range"]);
const SHORT = 120;

// Buttons that send, spend, publish, agree or delete, where no form says so.
// A press that isn't known here goes through, so the list leans to asking.
const COMMITS = new RegExp(
  "(?<![\\p{L}\\p{N}])(?:" +
    [
      "buy", "purchase", "pay", "order", "checkout", "check out", "send", "post", "publish", "tweet", "reply", "submit", "delete", "remove", "confirm",
      "book", "reserve", "subscribe", "unsubscribe", "sign up", "register", "transfer", "withdraw", "donate", "bid", "accept", "agree", "apply", "share", "invite", "turn in", "hand in",
      "kaufen", "bezahlen", "bestellen", "senden", "absenden", "löschen", "veröffentlichen", "bestätigen", "buchen",
      "acheter", "payer", "commander", "envoyer", "publier", "supprimer", "confirmer", "réserver",
      "comprar", "pagar", "enviar", "publicar", "eliminar", "borrar", "confirmar", "reservar", "excluir",
      "acquista", "paga", "ordina", "invia", "pubblica", "elimina", "conferma", "prenota",
      "kopen", "betalen", "bestellen", "verzenden", "versturen", "plaatsen", "verwijderen", "bevestigen", "boeken",
    ].join("|") +
    ")(?![\\p{L}\\p{N}])|购买|付款|支付|发送|发布|提交|删除|确认|購入|注文|送信|投稿|削除|確認|구매|결제|보내기|게시|삭제|확인",
  "iu",
);

const tidy = (text, most = SHORT) => (text ?? "").replace(/\s+/g, " ").trim().slice(0, most);
const up = (node) => node.assignedSlot ?? node.parentNode ?? node.host ?? null;

function within(node, outer) {
  for (let each = node; each; each = up(each)) if (each === outer) return true;
  return false;
}

/** The nearest element at or above `el` that `test` accepts, out through shadow roots. */
function above(el, test) {
  for (let each = el; each; each = up(each)) if (each.nodeType === 1 && test(each)) return each;
  return null;
}

export function nameOf(el) {
  const root = el.getRootNode();
  const by = (el.getAttribute("aria-labelledby") ?? "").split(/\s+/).map((id) => (id && root.getElementById?.(id)?.textContent) || "").join(" ");
  const own = ["input", "select", "textarea"].includes(el.localName)
    ? (["submit", "button", "reset"].includes(el.type) && el.value) || el.labels?.[0]?.innerText || el.placeholder || el.alt || el.name
    : el.innerText;
  return tidy(by || el.getAttribute("aria-label") || own || el.title || el.querySelector?.("img[alt]")?.alt || el.querySelector?.("svg title")?.textContent);
}

export class Hands {
  #win;
  #isSecret;
  #prefix = "";
  #last = 0;
  #refs = new WeakMap();
  #found = new Map();

  constructor(win, isSecret) {
    this.#win = win;
    this.#isSecret = isSecret;
  }

  /**
   * Refs go on from `from`, so one from a page that was here before never
   * means something else on this one.
   */
  begin({ prefix, from }) {
    this.#prefix = prefix;
    this.#last = Math.max(this.#last, from);
  }

  get last() {
    return this.#last;
  }

  // MARK: naming

  /** { ref, kind, state, whole } for what can be used, or null. */
  mark(el, style) {
    const kind = this.#kind(el, style);
    if (!kind) return null;
    let ref = this.#refs.get(el);
    if (!ref) {
      ref = `${this.#prefix}e${(this.#last += 1)}`;
      this.#refs.set(el, ref);
      this.#found.set(ref, new WeakRef(el));
    }
    const says = (name) => el.getAttribute(`aria-${name}`);
    const state = [
      (el.disabled || says("disabled") === "true") && "disabled",
      (says("checked") === "true" || (el.localName === "label" && el.control?.checked)) && "checked",
      says("selected") === "true" && "selected",
      says("pressed") === "true" && "pressed",
      says("expanded") === "true" && "open",
      says("expanded") === "false" && "closed",
    ].filter(Boolean).join(", ");
    const name = nameOf(el);
    // One that holds others, or a lot of text, is named and then read inside.
    const whole = kind !== "editor" && !el.querySelector(USABLE) && (el.innerText ?? "").length <= SHORT;
    return { ref, kind, state, name, whole };
  }

  #kind(el, style) {
    const name = el.localName;
    if (name === "a" && el.href) return "link";
    if (["button", "summary"].includes(name)) return "button";
    if (["input", "select", "textarea"].includes(name)) return "field";
    if (name === "label") {
      // A checkbox drawn by its label: the real one isn't there to click.
      const { control } = el;
      return control && ["checkbox", "radio", "file"].includes(control.type) && !control.checkVisibility() ? control.type : null;
    }
    if (el.isContentEditable) return el.parentElement?.isContentEditable ? null : "editor";
    const role = el.getAttribute("role");
    if (role && el.matches(USABLE)) return role;
    if (el.hasAttribute("onclick")) return "button";
    if (style.cursor !== "pointer" || name === "body" || name === "html") return null;
    const parent = el.parentElement;
    if (!parent || this.#win.getComputedStyle(parent).cursor === "pointer") return null;
    return above(el, (each) => each.matches(`${USABLE}, label`)) ? null : "button";
  }

  #find(ref) {
    const el = this.#found.get(ref)?.deref();
    if (!el?.isConnected) throw new Error(`There is no ${ref} on this page now. Take a new snapshot and use a ref from it.`);
    return el;
  }

  // MARK: what something would do

  /** { label, risk, details }: risk is "submit", "commit" or "". */
  look({ ref, how }) {
    const el = ref ? this.#find(ref) : this.#focused;
    if (how === "enter") return this.#lookEnter(el);
    return el && el !== this.#win.document.body ? this.#lookClick(el) : { label: "", risk: "" };
  }

  #lookClick(el) {
    const button = above(el, (each) => each.matches("button, input[type=submit], input[type=image], [role=button], a, summary")) ?? el;
    const label = nameOf(el) || nameOf(button) || button.localName;
    const form = button.form ?? null;
    if (form && (button.type === "submit" || button.type === "image")) return { label, risk: "submit", details: this.#filled(form) };
    if (button.type === "reset") return { label, risk: "" };
    // A long text that has one of the words somewhere is something to read.
    const said = [label, button.getAttribute("aria-label"), button.title].some((text) => text && text.length <= 40 && COMMITS.test(text));
    const field = ["input", "select", "textarea"].includes(el.localName) && !["button", "submit", "image"].includes(el.type);
    return { label, risk: said && !field && el.localName !== "label" ? "commit" : "" };
  }

  #lookEnter(el) {
    if (!el || el === this.#win.document.body) return { label: "", risk: "" };
    if (this.#isField(el)) return { label: nameOf(el), risk: "submit", details: el.form ? this.#filled(el.form) : tidy(el.value ?? el.innerText, 200) };
    return this.#lookClick(el);
  }

  // What would be sent along, for the person who is asked.
  #filled(form) {
    const fields = [...form.elements].filter((el) => ["input", "select", "textarea"].includes(el.localName) && !["hidden", "submit", "button", "image", "reset"].includes(el.type));
    return fields
      .filter((el) => (["checkbox", "radio"].includes(el.type) ? el.checked : el.value))
      .map((el) => {
        const name = nameOf(el).replace(/\s*[:*]+$/, "") || "Field";
        if (["checkbox", "radio"].includes(el.type)) return `✓ ${name}`;
        return `${name}: ${this.#isSecret(el) ? "(hidden)" : tidy(el.localName === "select" ? el.selectedOptions[0]?.label : el.value, 80)}`;
      })
      .join("\n")
      .slice(0, 600);
  }

  get #focused() {
    let el = this.#win.document.activeElement;
    while (el?.shadowRoot?.activeElement) el = el.shadowRoot.activeElement;
    return el;
  }

  #isField(el) {
    return (el.localName === "input" && (TYPED.has(el.type) || SET.has(el.type) || el.type === "password")) || el.localName === "textarea" || el.isContentEditable;
  }

  // MARK: doing it

  /** @param {string} about.expect The name the user said yes to, if they were asked. */
  click({ ref, expect }) {
    const el = this.#find(ref);
    if (expect !== undefined && this.#lookClick(el).label !== expect) throw new Error(`${ref} changed while the user was being asked. Take a new snapshot.`);
    if (el.localName === "select") throw new Error(`${ref} is a list to choose from. Use type with one of: ${options(el)}`);
    if (el.type === "file" || el.control?.type === "file") throw new Error("You can't choose files. Ask the user to do it, with ask_user.");
    if (el.disabled || el.getAttribute("aria-disabled") === "true") throw new Error(`${ref} is disabled now. Something else on the page has to be filled in or chosen first.`);
    const link = above(el, (each) => each.matches("a[href]"));
    // The engine opens no window for a tab that isn't on screen, so the desk does it.
    const opens = link && /^(_blank|_new)$/i.test(link.target || this.#win.document.querySelector("base[target]")?.target || "") && /^https?:$/.test(link.protocol) ? link.href : "";
    return { ...this.#point(el, ref), opens };
  }

  /** Where it is, for the face to go there. */
  aim({ ref }) {
    return this.#point(this.#find(ref), ref);
  }

  // A point of it that a press would reach.
  #point(el, ref) {
    const { innerWidth: width, innerHeight: height } = this.#win;
    const target = el.getClientRects().length ? el : (el.labels?.[0] ?? el);
    target.scrollIntoView({ block: "center", inline: "nearest", behavior: "instant" });
    let front = null;
    const rects = [...target.getClientRects()].filter((box) => box.width > 0 && box.height > 0).slice(0, 4);
    for (const box of rects) {
      const [left, top] = [Math.max(box.left, 0), Math.max(box.top, 0)];
      const [right, bottom] = [Math.min(box.right, width), Math.min(box.bottom, height)];
      if (right <= left || bottom <= top) continue;
      for (const [across, down] of [[0.5, 0.5], [0.2, 0.5], [0.8, 0.5], [0.5, 0.2], [0.5, 0.8]]) {
        const x = left + (right - left) * across;
        const y = top + (bottom - top) * down;
        const hit = this.#at(x, y);
        if (hit && (within(hit, target) || above(hit, (each) => each.localName === "label" && each.control === el))) return { x, y };
        front ??= hit;
      }
    }
    if (front) throw new Error(`Something is in front of ${ref}: “${nameOf(front) || front.localName}”. Close that first, then take a new snapshot.`);
    throw new Error(`${ref} can't be seen on the page now. Take a new snapshot.`);
  }

  #at(x, y) {
    let hit = this.#win.document.elementFromPoint(x, y);
    for (let root; (root = hit?.shadowRoot); ) {
      const inner = root.elementFromPoint(x, y);
      if (!inner || inner === hit) break;
      hit = inner;
    }
    return hit;
  }

  /** Puts `text` in a field, in place of what it holds. */
  type({ ref, text }) {
    let el = this.#find(ref);
    if (!this.#isField(el) && el.localName !== "select") el = el.querySelector("input, textarea, [contenteditable]") ?? el;
    if (el.localName === "input" && ["checkbox", "radio"].includes(el.type)) throw new Error(`${ref} is a ${el.type}. Use click.`);
    if (this.#isSecret(el)) throw new Error("Passwords, card numbers and one-time codes are never typed by you. Ask the user to fill this in, with ask_user.");
    if (el.disabled || el.readOnly) throw new Error(`${ref} can't be changed now.`);
    if (el.localName === "select") return this.#choose(el, text, ref);
    if (!this.#isField(el)) throw new Error(`${ref} isn't a field. Take a new snapshot and use the ref of a field.`);

    const { document } = this.#win;
    (el.getClientRects().length ? el : el.parentElement)?.scrollIntoView({ block: "center", behavior: "instant" });
    el.focus();
    if (el.isContentEditable) {
      this.#win.getSelection().selectAllChildren(el);
      document.execCommand(text ? "insertText" : "delete", false, text);
      return { value: tidy(el.innerText, 300) };
    }
    if (SET.has(el.type)) {
      put(el, text);
      if (text && !el.value) throw new Error(`“${text}” doesn't fit a ${el.type} field. A date is written 2026-01-31, a time 14:30.`);
      return { value: el.value };
    }
    el.select();
    document.execCommand(text ? "insertText" : "delete", false, text);
    // Some pages refuse the first way.
    if (text && !el.value) put(el, text);
    return { value: el.value.slice(0, 300) };
  }

  #choose(el, text, ref) {
    const wanted = text.trim().toLowerCase();
    const all = [...el.options].filter((option) => !option.disabled);
    const option = all.find((each) => each.label.trim().toLowerCase() === wanted || each.value.toLowerCase() === wanted) ?? (wanted && all.find((each) => each.label.toLowerCase().includes(wanted)));
    if (!option) throw new Error(`${ref} has no “${text}”. It has: ${options(el)}`);
    el.focus();
    option.selected = true;
    for (const type of ["input", "change"]) el.dispatchEvent(new this.#win.Event(type, { bubbles: true }));
    return { value: option.label };
  }

  scroll({ direction, ref }) {
    const { document } = this.#win;
    const scrolls = (el) => el.scrollHeight > el.clientHeight + 4 && /auto|scroll|overlay/.test(this.#win.getComputedStyle(el).overflowY);
    const page = document.scrollingElement ?? document.documentElement;
    let box = ref ? above(this.#find(ref), scrolls) : null;
    if (!box && page.scrollHeight <= page.clientHeight + 4) {
      // The page itself stands still: the list or panel in its middle moves.
      box = above(this.#at(this.#win.innerWidth / 2, this.#win.innerHeight / 2), scrolls);
    }
    box ??= page;
    const step = box.clientHeight * 0.85;
    box.scrollBy({ top: direction === "up" ? -step : step, behavior: "instant" });
    const most = box.scrollHeight - box.clientHeight;
    return { percent: most > 0 ? Math.round((box.scrollTop / most) * 100) : 100 };
  }
}

// As a page's own script would, past what a framework put over `value`.
function put(el, text) {
  const { set } = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), "value");
  set.call(el, text);
  for (const type of ["input", "change"]) el.dispatchEvent(new Event(type, { bubbles: true }));
}

function options(el) {
  return [...el.options].slice(0, 60).map((option) => tidy(option.label, 60)).filter(Boolean).join(", ");
}
