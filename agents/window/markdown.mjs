// Markdown, drawn as elements and text nodes. The sidebar runs with the
// browser's own rights, so an answer never becomes HTML: there is no innerHTML
// here, links carry no href, and images are only named.

const FENCE = /^ {0,3}(`{3,}|~{3,})\s*([^`]*)$/;
const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/;
const RULE = /^ {0,3}([-*_])(\s*\1){2,}\s*$/;
const HEADING = /^ {0,3}(#{1,6})\s+(.*)$/;
const QUOTE = /^ {0,3}>\s?/;
const DASHES = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/;

/** Lists and quotes inside one another past this are shown as plain words. */
const DEEPEST = 8;

/** Text → blocks, each with the source it came from. */
export function parse(text, depth = 0) {
  if (depth > DEEPEST) return [{ type: "paragraph", text, source: text }];
  const lines = text.replace(/\r\n?/g, "\n").split("\n");
  const blocks = [];
  let at = 0;
  const add = (from, block) => blocks.push({ ...block, source: lines.slice(from, at).join("\n") });

  while (at < lines.length) {
    const from = at;
    const line = lines[at];
    if (!line.trim()) {
      at += 1;
      continue;
    }

    const fence = line.match(FENCE);
    if (fence) {
      const close = new RegExp(`^ {0,3}${fence[1][0]}{${fence[1].length},}\\s*$`);
      at += 1;
      while (at < lines.length && !close.test(lines[at])) at += 1;
      const code = lines.slice(from + 1, at).join("\n");
      at += 1;
      add(from, { type: "code", text: code, language: fence[2].trim().split(/\s/)[0] });
      continue;
    }

    const heading = line.match(HEADING);
    if (heading) {
      at += 1;
      add(from, { type: "heading", level: heading[1].length, text: heading[2].trimEnd().replace(/(^|\s)#+$/, "").trimEnd() });
      continue;
    }

    if (RULE.test(line)) {
      at += 1;
      add(from, { type: "rule" });
      continue;
    }

    if (QUOTE.test(line)) {
      while (at < lines.length && QUOTE.test(lines[at])) at += 1;
      const inner = lines.slice(from, at).map((each) => each.replace(QUOTE, "")).join("\n");
      add(from, { type: "quote", blocks: parse(inner, depth + 1) });
      continue;
    }

    if (ITEM.test(line)) {
      while (at < lines.length) {
        if (lines[at].trim()) {
          if (at > from && !ITEM.test(lines[at]) && !/^\s{2,}/.test(lines[at]) && !lines[at - 1].trim()) break;
        } else if (!lines[at + 1]?.trim() || !(ITEM.test(lines[at + 1]) || /^\s{2,}/.test(lines[at + 1]))) {
          break;
        }
        at += 1;
      }
      add(from, list(lines.slice(from, at), depth));
      continue;
    }

    if (line.includes("|") && DASHES.test(lines[at + 1] ?? "") && lines[at + 1].includes("-")) {
      at += 2;
      while (at < lines.length && lines[at].includes("|") && lines[at].trim()) at += 1;
      add(from, { type: "table", head: cells(line), rows: lines.slice(from + 2, at).map(cells) });
      continue;
    }

    at += 1;
    while (at < lines.length && lines[at].trim() && ![FENCE, HEADING, RULE, QUOTE, ITEM].some((start) => start.test(lines[at]))) at += 1;
    add(from, { type: "paragraph", text: lines.slice(from, at).map((each) => each.trim()).join("\n") });
  }
  return blocks;
}

function list(lines, depth) {
  const first = lines[0].match(ITEM);
  const base = first[1].length;
  const ordered = /\d/.test(first[2]);
  const items = [];
  for (const line of lines) {
    const item = line.match(ITEM);
    if (item && item[1].length <= base + 1) items.push([item[3]]);
    else items.at(-1).push(line);
  }
  return {
    type: "list",
    ordered,
    start: ordered ? parseInt(first[2], 10) : 1,
    items: items.map(([head, ...rest]) => {
      const inset = Math.min(...rest.filter((line) => line.trim()).map((line) => line.match(/^\s*/)[0].length));
      return parse([head, ...rest.map((line) => line.slice(Number.isFinite(inset) ? inset : 0))].join("\n"), depth + 1);
    }),
  };
}

function cells(line) {
  return line.trim().replace(/^\||\|$/g, "").split(/(?<!\\)\|/).map((cell) => cell.trim().replace(/\\\|/g, "|"));
}

/** The address when it is a web page's, else null. */
export function webLink(address) {
  const url = URL.parse(address);
  return url && (url.protocol === "https:" || url.protocol === "http:") ? url.href : null;
}

// Every stretch is bounded: an answer is redrawn many times a second, and text
// made of one mark repeated must not hold up the window.
const INLINE = [
  { type: "escape", find: /\\([\\`*_{}[\]()#+\-.!~|>])/g },
  { type: "code", find: /(?<!`)(`{1,3})(?!`)([\s\S]{0,1000}?[^`])\1(?!`)/g },
  { type: "link", find: /!?\[([^[\]\n]{0,500})\]\(\s{0,9}<?([^\s()<>]{1,2000}(?:\([^\s()<>]{0,500}\)[^\s()<>]{0,500}){0,5})>?(?:\s{1,9}["'][^"'\n]{0,500}["'])?\s{0,9}\)/g },
  { type: "address", find: /\bhttps?:\/\/[^\s<>"'`]{0,2000}[^\s<>"'`.,;:!?)\]*_]/g },
  { type: "strong", find: /\*\*(?=\S)([\s\S]{0,1000}?\S)\*\*|(?<!\w)__(?=\S)([\s\S]{0,1000}?\S)__(?!\w)/g },
  { type: "em", find: /(?<!\*)\*(?=[^\s*])([\s\S]{0,1000}?[^\s*])\*(?!\*)|(?<!\w)_(?=[^\s_])([\s\S]{0,1000}?[^\s_])_(?!\w)/g },
  { type: "del", find: /~~(?=\S)([\s\S]{0,1000}?\S)~~/g },
];

/** A block's text → pieces: { type: "text", text } and those above. */
export function inline(text) {
  const pieces = [];
  let at = 0;
  // Each kind's next match, looked for again only once it has been passed.
  const coming = INLINE.map(() => undefined);
  while (at < text.length) {
    let best = -1;
    INLINE.forEach(({ find }, kind) => {
      if (coming[kind] === undefined || coming[kind]?.index < at) {
        find.lastIndex = at;
        coming[kind] = find.exec(text);
      }
      if (coming[kind] && (best < 0 || coming[kind].index < coming[best].index)) best = kind;
    });
    if (best < 0) break;
    const { type } = INLINE[best];
    const match = coming[best];
    if (match.index > at) pieces.push({ type: "text", text: text.slice(at, match.index) });
    at = match.index + match[0].length;
    if (type === "escape") pieces.push({ type: "text", text: match[1] });
    else if (type === "code") pieces.push({ type, text: match[2].trim() });
    else if (type === "address") pieces.push({ type: "link", url: webLink(match[0]), pieces: [{ type: "text", text: match[0] }] });
    else if (type === "link") pieces.push({ type, url: webLink(match[2]), pieces: linkWords(match[1] || match[2]) });
    else pieces.push({ type, pieces: inline(match[1] ?? match[2]) });
  }
  if (at < text.length) pieces.push({ type: "text", text: text.slice(at) });
  return pieces;
}

// A link's words may be bold or code, but hold no link of their own.
function linkWords(text) {
  return inline(text).map((piece) => (piece.type === "link" ? { type: "text", text: piece.pieces.map((each) => each.text ?? "").join("") } : piece));
}

const FADE = 450;

/**
 * Draws Markdown into `root`. Blocks that haven't changed since the last call
 * keep their elements, so an answer being written redraws only its end.
 */
export class MarkdownView {
  #root;
  #openLink;
  #drawn = [];
  /** Text that came lately, to fade in: where it begins, and when it came. */
  #fresh = null;
  #length = 0;

  /** @param {boolean} [options.fade] New words fade in. */
  constructor(root, openLink, { fade = false } = {}) {
    this.#root = root;
    this.#openLink = openLink;
    if (fade) this.#fresh = [];
  }

  show(text) {
    const blocks = parse(text);
    let same = 0;
    while (same < blocks.length && same < this.#drawn.length && blocks[same].source === this.#drawn[same].source) same += 1;
    for (const { element } of this.#drawn.splice(same)) element.remove();
    for (const block of blocks.slice(same)) {
      const element = this.#block(block);
      this.#root.append(element);
      this.#drawn.push({ source: block.source, element });
    }
    if (this.#fresh) this.#fade(this.#drawn.slice(same).map(({ element }) => element));
  }

  // The end of an answer is drawn anew with every word, so each piece of it
  // goes on fading from where it was.
  #fade(elements) {
    const now = Date.now();
    const { length } = this.#root.textContent;
    if (length > this.#length) this.#fresh.push({ from: this.#length, at: now });
    this.#length = length;
    this.#fresh = this.#fresh.filter(({ at }) => now - at < FADE);
    if (!this.#fresh.length || !elements.length) return;
    const document = this.#root.ownerDocument;
    let end = length;
    for (const element of elements.reverse()) {
      const walker = document.createTreeWalker(element, 4); // text only
      const nodes = [];
      while (walker.nextNode()) nodes.push(walker.currentNode);
      for (const node of nodes.reverse()) {
        const start = end - node.data.length;
        for (let at = this.#fresh.length - 1; at >= 0; at -= 1) {
          const { from, at: came } = this.#fresh[at];
          const cut = Math.max(0, from - start);
          if (cut >= node.data.length) continue;
          const piece = this.#make("span", "za-fresh", node.data.slice(cut));
          piece.style.animationDelay = `${came - now}ms`;
          node.data = node.data.slice(0, cut);
          node.after(piece);
          if (!cut) break;
        }
        end = start;
        if (this.#fresh[0].from >= end) return;
      }
    }
  }

  #make(tag, className, ...children) {
    const element = this.#root.ownerDocument.createElement(tag);
    if (className) element.className = className;
    element.append(...children);
    return element;
  }

  #block(block) {
    switch (block.type) {
      case "code": {
        const pre = this.#make("pre", "za-code", this.#make("code", "", block.text));
        if (block.language) pre.setAttribute("data-language", block.language);
        return pre;
      }
      case "heading":
        return this.#make(`h${block.level}`, "", ...this.#inline(inline(block.text)));
      case "rule":
        return this.#make("hr");
      case "quote":
        return this.#make("blockquote", "", ...block.blocks.map((each) => this.#block(each)));
      case "list": {
        const items = block.items.map((blocks) => this.#make("li", "", ...blocks.map((each) => this.#block(each))));
        const element = this.#make(block.ordered ? "ol" : "ul", "", ...items);
        if (block.ordered && block.start !== 1) element.setAttribute("start", block.start);
        return element;
      }
      case "table": {
        const row = (tag, texts) => this.#make("tr", "", ...texts.map((text) => this.#make(tag, "", ...this.#inline(inline(text)))));
        const table = this.#make(
          "table", "",
          this.#make("thead", "", row("th", block.head)),
          this.#make("tbody", "", ...block.rows.map((cellsOf) => row("td", cellsOf))),
        );
        return this.#make("div", "za-table", table);
      }
      default:
        return this.#make("p", "", ...this.#inline(inline(block.text)));
    }
  }

  #inline(pieces) {
    return pieces.map((piece) => {
      if (piece.type === "text") return this.#root.ownerDocument.createTextNode(piece.text);
      if (piece.type === "code") return this.#make("code", "", piece.text);
      if (piece.type === "link") return this.#link(piece);
      return this.#make(piece.type, "", ...this.#inline(piece.pieces));
    });
  }

  #link({ url, pieces }) {
    const children = this.#inline(pieces);
    if (!url) return this.#make("span", "", ...children);
    const link = this.#make("span", "za-link", ...children);
    link.setAttribute("role", "link");
    link.setAttribute("tabindex", "0");
    // Where it really goes, whatever its words say.
    link.title = url;
    link.addEventListener("click", () => this.#openLink(url));
    link.addEventListener("keydown", (event) => {
      if (event.key === "Enter") this.#openLink(url);
    });
    return link;
  }
}
