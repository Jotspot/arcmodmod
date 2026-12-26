// "Handle with Claude" beside Reply at an open email in Gmail. It only starts a
// task or a question; what that task writes waits for the user's OK before it
// is sent, in Auto too.

import { ask as askPage, frames } from "./pages.mjs";

const PREF = "agents.gmail-button";
const LOOK_AGAIN = 2000;
const FOREVER = Infinity;
const ASKS = [
  { id: "handle", name: "Handle It", text: "Handle this email.", task: true },
  { id: "reply", name: "Draft a Reply", text: "Draft a reply to this email. Don't send it.", task: true },
  { id: "sum", name: "Summarize", text: "Summarize this email, and say what I need to do, if anything.", task: false },
];

/** Whether an address is that of one open email in Gmail. */
export function isOpenMail(address) {
  const url = URL.parse(address);
  return url?.protocol === "https:" && url.hostname === "mail.google.com" && /\/(?:[A-Za-z]{24,}|[0-9a-f]{16})$/.test(url.hash.split("?")[0]);
}

export class Mail {
  #host;
  #ui;
  #start;
  #isBusy;
  /** The tab with the button: { tab, key }. */
  #row = null;
  #again = 0;
  #undo = [];

  /**
   * @param {(tab, ask: object, provider: string) => void} options.start
   * @param {(tab) => boolean} options.isBusy Whether something of ours is over that tab's page already.
   */
  constructor({ host, ui, start, isBusy }) {
    this.#host = host;
    this.#ui = ui;
    this.#start = start;
    this.#isBusy = isBusy;
    const look = () => this.look();
    Services.prefs.addObserver("agents.", look);
    this.#undo.push(ui.onTabSelect(look), ui.onPageChange(look), host.subscribe(({ type }) => type !== "text" && look()), () => Services.prefs.removeObserver("agents.", look));
    this.look();
  }

  remove() {
    for (const step of this.#undo.splice(0)) step();
    this.#take();
  }

  #take() {
    clearTimeout(this.#again);
    if (!this.#row) return;
    const { tab } = this.#row;
    this.#row = null;
    this.#tell(tab, "mail-off").catch(() => {});
  }

  #tell(tab, message, about) {
    return frames(tab).then(([top]) => askPage(tab, top, message, about));
  }

  look() {
    const { tab } = this.#ui;
    if (!tab) return this.#take();
    const wanted = Services.prefs.getBoolPref(PREF, false) && isOpenMail(this.#ui.addressOf(tab)) && !this.#isBusy(tab);
    if (!wanted) return this.#take();
    const [{ id, name }] = this.#host.providers;
    this.#inRow(tab, id, name);
  }

  #inRow(tab, id, name) {
    const key = `${id} ${this.#ui.addressOf(tab)}`;
    if (this.#row?.tab === tab && this.#row.key === key) return;
    this.#take();
    const row = { tab, key };
    this.#row = row;
    const isOn = () => this.#row === row;
    const wait = () => {
      this.#tell(tab, "mail", { data: { name }, patience: FOREVER }).then((pressed) => {
        if (!isOn() || !pressed) return;
        if (pressed.value === "handle") this.#start(tab, ASKS[0], id);
        else this.#menu(tab, { page: tab.id, x: pressed.x, y: pressed.y });
        if (isOn()) wait();
      }).catch(() => {
        // The page went away; the next one is looked at anew.
        if (!isOn()) return;
        this.#take();
        this.#again = setTimeout(() => this.look(), LOOK_AGAIN);
      });
    };
    wait();
  }

  #menu(tab, anchor) {
    const groups = this.#host.providers.map((who) => ({ name: who.name, models: ASKS.map((ask) => ({ name: ask.name, plain: true, run: () => this.#start(tab, ask, who.id) })) }));
    groups.push({ models: [{ name: "Hide This Button", plain: true, run: () => Services.prefs.setBoolPref(PREF, false) }] });
    this.#ui.showMenu(anchor, groups, ({ run }) => run());
  }
}
