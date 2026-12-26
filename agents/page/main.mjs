// What ArcMod puts in a page, in a world of its own: the page's scripts can
// neither see nor call it. It only answers when asked, by window/pages.mjs.

import { Hands } from "./hands.mjs";
import { MailRow } from "./mail-row.mjs";
import { Reader, isSecret, selectionOf, watchSecrets } from "./reader.mjs";
import { Show } from "./show.mjs";

const PIECE = 3000000; // a DevTools message holds 8 MiB
const LARGEST = 40000000;

const hands = new Hands(window, isSecret);
const show = new Show();
let picked = null;
let mail = null;
let file = "";
watchSecrets(document);

const answers = {
  selection() {
    picked = selectionOf(window);
    return { text: picked?.text ?? "", editable: !!picked?.put };
  },
  replace({ text, was }) {
    const now = picked;
    picked = null;
    // Something else may have been selected and asked about since.
    return { done: now?.text === was && !!now.put?.(text) };
  },
  mail: (about) => (mail ??= new MailRow(window)).ask(about),
  "mail-off": () => mail?.off(),
  state: () => ({ value: document.readyState }),
  has: ({ text }) => ({ done: (document.body?.innerText ?? "").toLowerCase().includes(text.toLowerCase()) }),
  show: (what) => show.set(what),
  over: () => show.over(),
  pressed: () => show.pressed(),
  point: (spot) => show.point(spot),
  hide: ({ on }) => show.hide(on),
  async read(about) {
    if (document.readyState === "loading") await new Promise((go) => document.addEventListener("DOMContentLoaded", go, { once: true }));
    if (document.contentType === "application/pdf") return { title: document.title, value: "pdf" };
    // Frames too small to read are trackers and the like.
    if (window.parent !== window && (innerWidth < 100 || innerHeight < 50)) return null;
    if (about?.refs) hands.begin(about.refs);
    return { title: document.title, text: new Reader(window, about?.refs ? hands : null).read(), last: hands.last };
  },
  /** The file this tab shows, in base64 and in pieces: value is one, last how many there are. */
  async file({ at }) {
    if (at === 0) {
      const said = await fetch(location.href, { credentials: "include", cache: "force-cache" });
      const all = await said.blob();
      if (all.size > LARGEST) throw new Error("this file is too large");
      file = await new Promise((give, fail) => {
        const reader = new FileReader();
        reader.onload = () => give(reader.result.slice(reader.result.indexOf(",") + 1));
        reader.onerror = () => fail(new Error("the file couldn't be had"));
        reader.readAsDataURL(all);
      });
    }
    const last = Math.ceil(file.length / PIECE);
    const value = file.slice(at * PIECE, (at + 1) * PIECE);
    if (at + 1 >= last) file = "";
    return { value, last };
  },
};

globalThis.arcmodAgents = async (name, data) => {
  try {
    if (["look", "aim", "click", "type", "scroll"].includes(name)) return hands[name](data);
    return (await answers[name]?.(data)) ?? null;
  } catch (err) {
    return { error: err.message };
  }
};
