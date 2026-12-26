// "Handle with Claude" in Gmail's own row of Reply and Forward. The page can't
// press it: only a real click counts, and what it starts asks before it sends.

/** Its element's name, which reading the page leaves out. */
export const MAIL_BUTTON = "agents-button";

// Gmail's names: the row under an email, its buttons, and Forward.
const ROW = ".amn";
const BUTTON = ".ams";
const FORWARD = ".bkG";
const HTML = "http://www.w3.org/1999/xhtml";
const SVG = "http://www.w3.org/2000/svg";
const COPIED = ["height", "border", "border-radius", "box-shadow", "background-color", "color", "font-family", "font-size", "font-weight", "letter-spacing"];

export class MailRow {
  #win;
  #element = null;
  #answer = null;
  #timer = 0;

  constructor(win) {
    this.#win = win;
  }

  /** Puts it there, and again whenever Gmail draws the row anew. Resolves when it is pressed: { value: "handle" | "more", x, y }. */
  ask({ name }) {
    this.off();
    for (const old of this.#win.document.querySelectorAll(MAIL_BUTTON)) old.remove();
    this.#element = this.#draw(name);
    this.#timer = setInterval(() => this.#place(), 400);
    this.#place();
    return new Promise((resolve) => (this.#answer = resolve));
  }

  off() {
    clearInterval(this.#timer);
    this.#element?.remove();
    this.#element = null;
    this.#answer?.(null);
    this.#answer = null;
  }

  #place() {
    const { document } = this.#win;
    if (document.hidden) return;
    // Emails opened before stay in the page, hidden.
    const row = [...document.querySelectorAll(ROW)].filter((each) => each.checkVisibility({ visibilityProperty: true }) && each.querySelector(BUTTON)).at(-1);
    if (!row) return this.#element.remove();
    if (this.#element.parentNode === row) return this.#keepApart();
    const like = this.#win.getComputedStyle(row.querySelector(BUTTON));
    for (const each of COPIED) this.#element.style.setProperty(each, like.getPropertyValue(each));
    if (like.borderTopWidth === "0px" && like.boxShadow === "none") this.#element.style.border = "1px solid rgb(128 128 128 / 0.7)";
    let before = row.querySelector(FORWARD);
    while (before && before.parentNode !== row) before = before.parentNode;
    row.insertBefore(this.#element, before);
    this.#keepApart();
  }

  /** Gmail's own buttons bring their space along; what an extension put there may not. */
  #keepApart() {
    const before = this.#element.previousElementSibling;
    const isGmails = !before || before.matches(BUTTON) || before.querySelector(BUTTON);
    this.#element.style.marginInlineStart = isGmails ? "0" : "8px";
  }

  #draw(name) {
    const { document } = this.#win;
    const make = (tag, parent, style) => {
      const element = document.createElementNS(HTML, tag);
      element.style.cssText = style;
      parent.append(element);
      return element;
    };
    const element = document.createElementNS(HTML, MAIL_BUTTON);
    element.style.cssText = "display: inline-flex; align-items: center; box-sizing: border-box; min-height: 32px; margin-inline-end: 8px; overflow: hidden; vertical-align: top; white-space: nowrap;";
    const root = element.attachShadow({ mode: "closed" });
    const press = "all: unset; box-sizing: border-box; display: inline-flex; align-items: center; height: 100%; cursor: pointer;";
    const main = make("button", root, `${press} gap: 8px; padding-inline: 14px 6px;`);
    const face = document.createElementNS(SVG, "svg");
    face.setAttribute("viewBox", "0 0 24 24");
    face.style.cssText = "width: 18px; height: 18px; fill: none; stroke: currentColor; stroke-width: 2; stroke-linecap: round;";
    const line = document.createElementNS(SVG, "path");
    line.setAttribute("d", "M12 3a9 9 0 1 0 0 18a9 9 0 0 0 0-18M9.500 9.750v2.500M14.500 9.750v2.500");
    face.append(line);
    main.append(face, `Handle with ${name}`);
    main.title = `${name} reads this email and does what it needs. Nothing is sent without your OK`;
    const more = make("button", root, `${press} padding-inline: 6px 12px;`);
    more.textContent = "▾";
    more.title = "More to do with this email";
    for (const [button, value] of [[main, "handle"], [more, "more"]]) {
      for (const type of ["mousedown", "mouseup", "click"]) {
        button.addEventListener(type, (event) => {
          event.stopPropagation();
          if (type !== "click" || !event.isTrusted) return;
          const box = more.getBoundingClientRect();
          this.#answer?.({ value, x: box.left, y: box.bottom + 4 });
          this.#answer = null;
        });
      }
    }
    return element;
  }
}
