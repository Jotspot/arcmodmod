// Saved chats: one file each, and an index for the list.
//
//   chats/index.json  [{ id, title, created, updated, task, page, site }]
//   chats/<id>.json   { id, title, created, updated, session, messages }
//   a message         { role: "user" | "assistant" | "error", text, at, stopped?, cut? }
//
// A chat being answered is saved as `busy`. One that still is when ArcMod starts
// was cut off by a crash: nothing had the time to say so.

const TITLE = 60;

/** What ends an answer that a restart cut off, with what there was of it. */
export const CUT = { role: "assistant", text: "", stopped: true, cut: true };

export function titleOf(text) {
  const line = text.trim().split("\n")[0].replace(/\s+/g, " ").trim();
  return line.length > TITLE ? `${line.slice(0, TITLE - 1).trimEnd()}…` : line;
}

export class ChatStore {
  #io;
  #folder;
  #index = [];
  #chats = new Map();
  #writing = Promise.resolve();

  /**
   * @param {object} io read(path) → object, write(path, object), remove(path),
   *   list(folder) → paths, makeFolder(path). read rejects when it can't.
   */
  constructor({ io, folder }) {
    this.#io = io;
    this.#folder = folder;
  }

  async open() {
    await this.#io.makeFolder(this.#folder);
    const index = await this.#io.read(this.#path("index")).catch(() => null);
    this.#index = Array.isArray(index) && index.every((row) => "site" in row) ? index : await this.#rebuild();
    for (const { id, updated } of this.#index.filter((row) => row.busy)) {
      const chat = await this.get(id);
      if (!chat) continue;
      delete chat.busy;
      await this.add(chat, CUT, updated).catch(() => {}); // it can be tried again at the next start
    }
  }

  /** Newest first. */
  list() {
    return this.#index.toSorted((a, b) => b.updated - a.updated);
  }

  has(id) {
    return this.#index.some((row) => row.id === id);
  }

  async get(id) {
    if (!this.has(id)) return null;
    if (!this.#chats.has(id)) {
      const chat = await this.#io.read(this.#path(id)).catch(() => null);
      if (!Array.isArray(chat?.messages)) return null;
      // Two who asked at once must hold the same chat.
      if (!this.#chats.has(id)) this.#chats.set(id, chat);
    }
    return this.#chats.get(id);
  }

  create(id, text, now = Date.now()) {
    const chat = { id, title: titleOf(text), created: now, updated: now, session: null, messages: [] };
    this.#chats.set(id, chat);
    this.#index.push(this.#row(chat));
    return chat;
  }

  add(chat, message, now = Date.now()) {
    chat.messages.push({ ...message, at: now });
    chat.updated = now;
    return this.save(chat);
  }

  save(chat) {
    const at = this.#index.findIndex((row) => row.id === chat.id);
    // Deleted while its answer was still coming: it stays deleted.
    if (at < 0) return this.#writing;
    this.#index[at] = this.#row(chat);
    const copy = structuredClone(chat);
    return this.#write(async () => {
      if (!this.has(chat.id)) return;
      await this.#io.write(this.#path(chat.id), copy);
      await this.#io.write(this.#path("index"), this.#index);
    });
  }

  remove(id) {
    this.#index = this.#index.filter((row) => row.id !== id);
    this.#chats.delete(id);
    return this.#write(async () => {
      await this.#io.remove(this.#path(id));
      await this.#io.write(this.#path("index"), this.#index);
    });
  }

  /** Resolves once everything so far is on disk. */
  flush() {
    return this.#writing.catch(() => {});
  }

  #write(step) {
    const run = this.#writing.catch(() => {}).then(step);
    this.#writing = run;
    return run;
  }

  // `page` is the address the chat began at, for its icon in the list.
  #row({ id, title, created, updated, task = false, busy = false, messages = [] }) {
    const page = messages.find((message) => message.page)?.page.url ?? "";
    return { id, title, created, updated, task, ...(busy ? { busy } : {}), ...(messages.at(-1)?.cut ? { cut: true } : {}), page, site: (URL.parse(page)?.hostname ?? "").replace(/^www\./, "") };
  }

  #path(name) {
    return `${this.#folder}/${name}.json`;
  }

  // The index lost, broken or from before it had all this: the chats themselves say what it held.
  async #rebuild() {
    const rows = [];
    for (const path of await this.#io.list(this.#folder)) {
      if (!path.endsWith(".json") || path.endsWith("/index.json")) continue;
      const chat = await this.#io.read(path).catch(() => null);
      if (chat && Array.isArray(chat.messages) && path.endsWith(`/${chat.id}.json`)) rows.push(this.#row(chat));
    }
    return rows;
  }
}
