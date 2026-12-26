// The list that "@" opens over the box: what can go along with a message,
// narrowed down by what is typed after it.

import { iconOf, icon } from "./icons.mjs";

const MOST_ROWS = 50;
const TALLEST = 330;
// A whole run of letters scores at least this.
const SURE = 45;

const plain = (text) => (text ?? "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();

// How well one word fits a text: 0 is not at all.
function fit(word, text, loosely) {
  const at = text.indexOf(word);
  if (at === 0) return 100;
  if (at > 0) return /[\p{L}\p{N}]/u.test(text[at - 1]) ? 50 : 80;
  if (!loosely || word.length < 2) return 0;
  const starts = text.split(/[^\p{L}\p{N}]+/u).map((each) => each[0] ?? "").join("");
  if (starts.includes(word)) return 40;
  // Its letters in order, close together: "gthb" is github.
  for (let from = text.indexOf(word[0]); from >= 0; from = text.indexOf(word[0], from + 1)) {
    let end = from;
    for (const letter of word.slice(1)) {
      end = text.indexOf(letter, end + 1);
      if (end < 0) return 0;
    }
    if (end - from <= word.length * 2) return 20;
  }
  return 0;
}

/**
 * The entries that fit what was typed, the best first. Those that fit alike
 * stay in their order.
 * @param {{ name: string, about?: string }[]} entries
 */
export function matching(entries, typed) {
  const words = plain(typed).split(/\s+/).filter(Boolean);
  if (!words.length) return entries;
  const scored = entries.map((entry) => {
    const texts = [plain(entry.name), plain(entry.about)];
    const fits = words.map((word) => Math.max(fit(word, texts[0], words.length === 1), fit(word, texts[1], words.length === 1) * 0.9));
    return { entry, score: fits.includes(0) ? 0 : fits.reduce((sum, each) => sum + each, 0) };
  });
  // Loose fits are for when there is nothing better.
  const least = scored.some(({ score }) => score >= SURE) ? SURE : 1;
  return scored.filter(({ score }) => score >= least).sort((a, b) => b.score - a.score).map(({ entry }) => entry);
}

export class TabPicker {
  #input;
  #entries = [];
  #shown = [];
  #at = 0;
  /** Where its "@" is in the box, or -1 while it is closed. */
  #start = -1;
  #end = 0;
  /** How much of what is in the box a press of the button put there. */
  #put = 0;
  #gather;
  #under;
  #onChange;

  /**
   * @param {() => object[]} options.gather What can be picked: { name, about, url or icon, space, chosen, run }.
   * @param {() => Element} options.under What the list stands on.
   * @param {() => void} options.onChange Something was picked, or the words in the box are others.
   */
  constructor({ document, input, gather, under, onChange }) {
    this.#input = input;
    this.#gather = gather;
    this.#under = under;
    this.#onChange = onChange;
    this.element = document.createElement("div");
    this.element.className = "za-picker";
    this.element.id = `za-picker-${Math.random().toString(36).slice(2)}`;
    this.element.setAttribute("role", "listbox");
    this.element.setAttribute("aria-label", "Add to your message");
    this.element.hidden = true;
    // The box keeps the focus.
    this.element.addEventListener("mousedown", (event) => event.preventDefault());
    input.addEventListener("blur", () => this.close());
  }

  get isOpen() {
    return this.#start >= 0;
  }

  /** By the button: an "@" is put where the cursor is. */
  toggle() {
    if (this.isOpen) return this.close({ tidy: true });
    const { value, selectionStart: at } = this.#input;
    const put = at > 0 && !/\s/.test(value[at - 1]) ? " @" : "@";
    this.#input.setRangeText(put, at, this.#input.selectionEnd, "end");
    this.#open(at + put.length - 1, put.length);
    this.#onChange();
  }

  /** The box has other words in it. `typed` is what the user just typed. */
  typed(typed) {
    const { value, selectionStart: at } = this.#input;
    if (this.isOpen) this.#narrow();
    else if (typed === "@" && /(^|\s)@$/.test(value.slice(0, at))) this.#open(at - 1, 0);
  }

  /** What can be picked is different now. */
  refresh() {
    if (!this.isOpen) return;
    const was = this.#shown[this.#at];
    this.#entries = this.#gather();
    this.#narrow();
    // The one the user had moved to, wherever it is now.
    const now = this.#shown.findIndex(({ name, url }) => name === was?.name && url === was?.url);
    if (now > 0) this.#choose(now);
  }

  /** A key pressed in the box. Returns whether it was for the list. */
  key(event) {
    if (!this.isOpen || event.isComposing || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return false;
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
    const picks = event.key === "Enter" || event.key === "Tab";
    if (event.key === "Escape") this.close({ tidy: true });
    else if (step && this.#shown.length) this.#choose((this.#at + step + this.#shown.length) % this.#shown.length);
    else if (picks && this.#shown.length) this.#pick(this.#shown[this.#at]);
    else return false;
    event.preventDefault();
    event.stopPropagation();
    return true;
  }

  /** @param {boolean} [options.tidy] An "@" the button put there goes, if nothing was typed after it. */
  close({ tidy = false } = {}) {
    if (!this.isOpen) return false;
    const { value } = this.#input;
    const start = this.#start;
    this.#start = -1;
    this.element.hidden = true;
    this.element.replaceChildren();
    this.#input.removeAttribute("aria-activedescendant");
    this.#input.removeAttribute("aria-controls");
    if (tidy && this.#put && this.#end === start + 1 && value[start] === "@") {
      this.#input.setRangeText("", start + 1 - this.#put, start + 1, "end");
      this.#onChange();
    }
    return true;
  }

  #open(start, put) {
    this.#start = start;
    this.#put = put;
    this.#entries = this.#gather();
    this.element.hidden = false;
    this.#input.setAttribute("aria-controls", this.element.id);
    this.#narrow();
  }

  #narrow() {
    const { value, selectionStart: end } = this.#input;
    const word = value.slice(this.#start + 1, end);
    if (value[this.#start] !== "@" || end <= this.#start || /^\s|\n/.test(word)) return this.close();
    const shown = matching(this.#entries, word).slice(0, MOST_ROWS);
    // More words and nothing that fits: it was no name of a tab.
    if (!shown.length && /\s/.test(word)) return this.close();
    this.#end = end;
    this.#shown = shown;
    this.element.replaceChildren(...(shown.length ? shown.map((entry, index) => this.#row(entry, index)) : [this.#make("div", "za-picker-none", "No tab by that name")]));
    this.#place();
    this.#choose(0);
  }

  // Right over the box, as tall as there is room for.
  #place() {
    const parent = this.element.offsetParent;
    if (!parent) return;
    const around = parent.getBoundingClientRect();
    const top = this.#under().getBoundingClientRect().top - 8;
    // Over the card the panel grows to hold the list (ui.mjs).
    const roof = this.element.closest("#agents-sidebar")?.getBoundingClientRect().top ?? -Infinity;
    this.element.style.bottom = `${around.bottom - top}px`;
    this.element.style.maxHeight = `${Math.max(120, Math.min(TALLEST, top - roof - 8))}px`;
  }

  #choose(index) {
    this.#at = index;
    const rows = [...this.element.querySelectorAll(".za-picker-row")];
    rows.forEach((row, at) => row.setAttribute("aria-selected", String(at === index)));
    if (!rows[index]) return this.#input.removeAttribute("aria-activedescendant");
    this.#input.setAttribute("aria-activedescendant", rows[index].id);
    rows[index].scrollIntoView({ block: "nearest" });
  }

  #pick(entry) {
    const { value } = this.#input;
    const from = this.#start + 1 - Math.max(this.#put, 1);
    // The space after the name goes with it, if there is one before.
    const to = this.#end + (/^\s/.test(value.slice(this.#end)) && (from === 0 || /\s/.test(value[from - 1])) ? 1 : 0);
    this.close();
    this.#input.setRangeText("", from, to, "end");
    entry.run();
    this.#onChange();
  }

  #row(entry, index) {
    const row = this.#make("div", "za-picker-row");
    row.id = `${this.element.id}-${index}`;
    row.setAttribute("role", "option");
    const badge = this.#make("span", "za-picker-icon");
    if (entry.url) {
      const image = this.#make("img");
      image.src = iconOf(entry.url);
      image.alt = "";
      badge.append(image);
    } else {
      badge.append(icon(this.element.ownerDocument, entry.icon));
    }
    row.append(badge, this.#make("span", "za-picker-name", entry.name), this.#make("span", "za-picker-about", entry.about));
    if (entry.space) row.append(this.#make("span", "za-picker-space", entry.space));
    if (entry.chosen) {
      row.append(icon(this.element.ownerDocument, "check"));
      row.setAttribute("aria-label", `${entry.name}, ${entry.about}. Added; pick it to leave it out`);
    }
    row.title = `${entry.name}\n${entry.about}`;
    row.addEventListener("click", () => this.#pick(entry));
    return row;
  }

  #make(tag, className, text) {
    const element = this.element.ownerDocument.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }
}
