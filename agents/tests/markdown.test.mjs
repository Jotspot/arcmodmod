import assert from "node:assert/strict";
import { test } from "node:test";
import { MarkdownView, inline, parse, webLink } from "../window/markdown.mjs";

// Just enough of a document to see what would be drawn.
class Node {
  constructor(tag, document) { Object.assign(this, { tag, ownerDocument: document, children: [], attributes: {}, listeners: {} }); }
  append(...nodes) { for (const node of nodes) { const child = typeof node === "string" ? { text: node } : node; child.parent = this; this.children.push(child); } }
  remove() { this.parent.children.splice(this.parent.children.indexOf(this), 1); }
  setAttribute(name, value) { this.attributes[name] = value; }
  addEventListener(name, run) { this.listeners[name] = run; }
  set innerHTML(_) { throw new Error("never"); }
}
const page = { createElement: (tag) => new Node(tag, page), createTextNode: (text) => ({ text }) };
const write = (node) => (node.text !== undefined ? node.text : `<${node.tag}>${node.children.map(write).join("")}</${node.tag}>`);
function draw(text, opened = []) {
  const root = new Node("div", page);
  new MarkdownView(root, (url) => opened.push(url)).show(text);
  return root;
}
const html = (text) => draw(text).children.map(write).join("");

test("the everyday parts", () => {
  assert.equal(html("# Hi\n\nSome **bold**, *thin*, `a*b*` and ~~old~~."), "<h1>Hi</h1><p>Some <strong>bold</strong>, <em>thin</em>, <code>a*b*</code> and <del>old</del>.</p>");
  assert.equal(html("- a\n- b\n  1. c\n  2. d\n\nafter"), "<ul><li><p>a</p></li><li><p>b</p><ol><li><p>c</p></li><li><p>d</p></li></ol></li></ul><p>after</p>");
  assert.equal(html("```js\nlet a = '<b>';\n\n# no\n```\nend"), "<pre><code>let a = '<b>';\n\n# no</code></pre><p>end</p>");
  assert.equal(html("> one\n> two\n\n---"), "<blockquote><p>one\ntwo</p></blockquote><hr></hr>");
  assert.equal(html("| a | b |\n|---|:-:|\n| 1 | x\\|y |"), "<div><table><thead><tr><th>a</th><th>b</th></tr></thead><tbody><tr><td>1</td><td>x|y</td></tr></tbody></table></div>");
  assert.equal(html("snake_case_name and 2 * 3 * 4"), "<p>snake_case_name and 2 * 3 * 4</p>");
});

test("HTML stays words", () => {
  const text = '<img src=x onerror="alert(1)"><script>alert(1)</script>';
  assert.equal(html(text), `<p>${text}</p>`);
});

test("only web links open, and images never load", () => {
  for (const bad of ["javascript:alert(1)", "file:///etc/passwd", "chrome://browser/content/", "data:text/html,x", "about:config", "JaVaScRiPt:x"]) {
    assert.equal(webLink(bad), null);
    const [link] = draw(`[x](${bad})`).children[0].children;
    assert.equal(link.listeners.click, undefined, bad);
  }
  const opened = [];
  const [link] = draw("[safe words](https://example.com/a_(b))", opened).children[0].children;
  assert.equal(link.title, "https://example.com/a_(b)");
  assert.equal(link.attributes.href, undefined);
  link.listeners.click();
  assert.deepEqual(opened, ["https://example.com/a_(b)"]);
  assert.equal(inline("see https://a.com/x.")[1].url, "https://a.com/x");
  assert.equal(html("![pic](https://evil.com/?q=secret)").includes("<img"), false);
});

test("an answer being written keeps what is already drawn", () => {
  const root = new Node("div", page);
  const view = new MarkdownView(root, () => {});
  view.show("First\n\nSec");
  const [first] = root.children;
  view.show("First\n\nSecond **wo");
  assert.equal(root.children[0], first);
  assert.equal(root.children.length, 2);
  view.show("First\n\nSecond **word**\n\n```\nopen");
  assert.equal(root.children.map(write).join(""), "<p>First</p><p>Second <strong>word</strong></p><pre><code>open</code></pre>");
});

test("long hostile text is read quickly", () => {
  const began = performance.now();
  for (const piece of ["*", "_", "`", "[", "**a", "- ", "> ", "| ", "~~", "[a]("]) {
    for (const block of parse(piece.repeat(4000))) if (block.text) inline(block.text);
  }
  assert.ok(performance.now() - began < 4000, `${performance.now() - began} ms`);
});
