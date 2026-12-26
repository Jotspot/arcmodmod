// The agent on the page it works in: a bar at the foot that says what it does,
// and its face, which glides to what it clicks. It stands in a closed shadow
// root and only shows: what its buttons do is decided in the app, and only a
// real click on them counts.

const NAME = "agents-show";
const GLIDE = 430;
const still = matchMedia("(prefers-reduced-motion: reduce)");

const STYLE = `
:host { all: initial !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; pointer-events: none !important; display: block !important; }
.bar { position: absolute; bottom: 14px; left: 0; right: 0; box-sizing: border-box; display: flex; align-items: center; gap: 8px; width: fit-content; max-width: calc(100% - 24px); height: 36px; margin-inline: auto; padding-inline: 11px 4px;
  border-radius: 12px; background: rgb(30 30 32 / .96); color: #f4f4f5; box-shadow: 0 0 0 1px rgb(255 255 255 / .1), 0 4px 18px rgb(0 0 0 / .3); font: 12.5px/1.4 system-ui, sans-serif; pointer-events: auto; transition: transform .3s cubic-bezier(.2,.8,.2,1), opacity .2s, background-color .25s, color .25s; }
.bar.light { background: rgb(252 252 253 / .97); color: #1b1b1d; box-shadow: 0 0 0 1px rgb(0 0 0 / .1), 0 4px 18px rgb(0 0 0 / .2); }
.bar.away { transform: translateY(56px); opacity: 0; pointer-events: none; }
.words { min-width: 140px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.buttons { display: flex; flex: none; gap: 4px; }
button { all: unset; box-sizing: border-box; display: flex; align-items: center; height: 28px; padding-inline: 10px; border-radius: 8px; background: color-mix(in srgb, currentColor 13%, transparent); cursor: default; }
button:hover { background: color-mix(in srgb, currentColor 22%, transparent); }
button:focus-visible { outline: 2px solid currentColor; }
.keys { margin-inline-start: 7px; opacity: .6; }
svg { display: block; flex: none; width: 16px; height: 16px; fill: none; stroke: currentColor; stroke-width: 2; stroke-linecap: round; }
.pointer { position: absolute; top: 0; left: 0; width: 24px; height: 24px; opacity: 0; transition: transform ${GLIDE}ms cubic-bezier(.4,0,.2,1), opacity .25s; }
.pointer.here { opacity: 1; }
.disc { position: absolute; inset: 0; display: grid; place-content: center; border-radius: 50%; background: rgb(30 30 32 / .96); color: #f4f4f5; box-shadow: 0 0 0 1px rgb(255 255 255 / .35), 0 2px 8px rgb(0 0 0 / .35); }
.press .disc { animation: tap .42s; }
@keyframes tap { 40% { transform: scale(.82); } }
@media (prefers-reduced-motion: reduce) { .bar, .pointer { transition: none; } .press .disc { animation: none; } }
@media print { :host { display: none !important; } }
`;

const SVG = "http://www.w3.org/2000/svg";
const POSES = { hand: "M9.5 9.75v2.500M14.500 9.750v2.500", done: "M8.500 11l1-1.200 1 1.200M13.500 11l1-1.200 1 1.200", stuck: "M9.500 10v2M14.500 10v2" };

export class Show {
  #host = null;
  #parts = {};
  #waiting = null;
  #spot = null;
  #hidden = 0;

  // Made with the element's own calls: a page can forbid HTML given as text.
  #build() {
    if (this.#host?.isConnected) return;
    if (!this.#host) {
      this.#host = document.createElement(NAME);
      this.#host.setAttribute("aria-hidden", "true");
      const root = this.#host.attachShadow({ mode: "closed" });
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(STYLE);
      root.adoptedStyleSheets = [sheet];
      const make = (className, ...inside) => {
        const element = document.createElement("div");
        element.className = className;
        element.append(...inside);
        return element;
      };
      const p = this.#parts;
      p.face = face();
      p.words = make("words");
      p.buttons = make("buttons");
      p.bar = make("bar away", p.face, p.words, p.buttons);
      p.mark = face();
      p.pointer = make("pointer", make("disc", p.mark));
      root.append(p.pointer, p.bar);
    }
    document.documentElement.append(this.#host);
  }

  /** @param {{ bar: { words, light, buttons: { label, words, keys, id }[] }|null, pose: string, pointer: boolean }|null} what */
  set(what) {
    if (!what) {
      this.#host?.remove();
      this.#spot = null;
      this.#answer("");
      return;
    }
    this.#build();
    const { bar, words, buttons, pointer, face: drawn, mark } = this.#parts;
    for (const each of [drawn, mark]) each.lastChild.setAttribute("d", POSES[what.pose] ?? "M9.500 9.750v2.500M14.500 9.750v2.500");
    bar.classList.toggle("away", !what.bar);
    bar.inert = !what.bar;
    if (!what.pointer) pointer.classList.remove("here");
    if (!what.bar) return;
    bar.classList.toggle("light", !!what.bar.light);
    words.textContent = what.bar.words;
    // Made again only when they differ, or a click could miss its button.
    const key = JSON.stringify(what.bar.buttons);
    if (key === buttons.dataset.key) return;
    buttons.dataset.key = key;
    buttons.replaceChildren(...what.bar.buttons.map(({ id, label, words: said, keys }) => {
      const button = document.createElement("button");
      button.title = label;
      button.append(said);
      if (keys) {
        const hint = document.createElement("span");
        hint.className = "keys";
        hint.textContent = keys;
        button.append(hint);
      }
      button.addEventListener("click", (event) => event.isTrusted && this.#answer(id));
      return button;
    }));
  }

  /** Whether the mouse is on the bar: a press there is none on the page. */
  over() {
    return { done: !!this.#parts.bar?.matches(":hover") };
  }

  /** Resolves to the id of the button that is pressed next, or "" when the bar goes. */
  pressed() {
    this.#answer("");
    return new Promise((give) => (this.#waiting = give));
  }

  #answer(value) {
    this.#waiting?.({ value });
    this.#waiting = null;
  }

  /** The face glides there. Resolves once it has arrived. */
  async point({ x, y, press }) {
    if (document.hidden || still.matches) return;
    this.#build();
    const { pointer } = this.#parts;
    const move = (left, top) => (pointer.style.transform = `translate(${left - 12}px, ${top - 12}px)`);
    if (!pointer.classList.contains("here")) {
      const from = this.#spot ?? { x: innerWidth / 2, y: innerHeight - 40 };
      pointer.style.transition = "none";
      move(from.x, from.y);
      pointer.getBoundingClientRect();
      pointer.style.transition = "";
      pointer.classList.add("here");
    }
    this.#spot = { x, y };
    move(x, y);
    await new Promise((go) => setTimeout(go, GLIDE));
    if (!press) return;
    pointer.classList.remove("press");
    pointer.getBoundingClientRect();
    pointer.classList.add("press");
  }

  /** Out of the way for a click or a picture of the page, and back. */
  hide(on) {
    this.#hidden += on ? 1 : -1;
    if (this.#host) this.#host.style.setProperty("visibility", this.#hidden > 0 ? "hidden" : "visible", "important");
  }
}

function face() {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  const line = document.createElementNS(SVG, "path");
  line.setAttribute("d", "M12 3a9 9 0 1 0 0 18a9 9 0 0 0 0-18");
  svg.append(line, document.createElementNS(SVG, "path"));
  return svg;
}
