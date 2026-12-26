// What ArcMod itself does for the agents (mods/local/Agents.m): processes,
// files, tabs, pages and the panel. Everything the rest needs from it goes
// through here.

const listeners = new Map();
let info = null;

/** Asks ArcMod for something. Rejects with its words when it can't. */
export async function call(name, data = {}) {
  const { value, error } = await globalThis.webkit.messageHandlers.arcmod.postMessage({ name, data });
  if (error !== undefined && error !== null) throw new Error(error);
  return value ?? null;
}

/** The same, where nobody waits for it. */
export function tell(name, data) {
  call(name, data).catch((err) => log.warn(`${name} failed`, err));
}

/** Hears one kind of ArcMod's events. Returns what ends it. */
export function on(name, run) {
  if (!listeners.has(name)) listeners.set(name, new Set());
  listeners.get(name).add(run);
  return () => listeners.get(name).delete(run);
}

globalThis.arcmodEvent = (name, data) => {
  for (const run of [...(listeners.get(name) ?? [])]) {
    try {
      run(data);
    } catch (err) {
      log.error(`an event (${name}) wasn't handled`, err);
    }
  }
};

export async function begin() {
  info = await call("begin");
  return info;
}
export const folder = () => info.folder;
/** Not slowed down while the panel is hidden, as the page's own timers are. */
export const nap = (ms) => call("nap", { ms });

// Never put chat or page text in it. An error's own words can hold some, so
// only its kind is written.
const say = (words, err) => call("log", { text: err ? `${words} (${err.code ?? err.name})` : words }).catch(() => {});
export const log = { info: (words) => say(words), warn: say, error: say };

/** Files in the agents' own folder; ArcMod refuses any other. */
export const files = {
  async read(path) {
    return JSON.parse(await call("file.read", { path }));
  },
  write: (path, object) => call("file.write", { path, text: JSON.stringify(object), mode: 0o600 }),
  text: (path, text, mode) => call("file.write", { path, text, mode }),
  remove: (path) => call("file.remove", { path }),
  list: (path) => call("file.list", { path }),
  makeFolder: (path) => call("file.folder", { path }),
};

/**
 * Starts a CLI, which speaks in lines. Nothing is heard before begin(), so the
 * caller can keep what this returns before the first line reaches it.
 */
export async function spawn({ command, args, env, cwd, onLine, onExit }) {
  let early = [];
  let id = null;
  const hear = (event) => (event.line !== undefined ? onLine(event.line) : (off(), onExit({ code: event.code, stderr: event.stderr })));
  const off = on("process", (event) => {
    if (id !== null && event.id !== id) return;
    early ? early.push(event) : hear(event);
  });
  try {
    id = await call("spawn", { command, args, env, cwd });
  } catch (err) {
    off();
    throw err;
  }
  return {
    begin() {
      const waiting = early.filter((event) => event.id === id);
      early = null;
      waiting.forEach(hear);
    },
    // A process that has just ended refuses it; onExit says so.
    write: (text) => void call("process.write", { id, text }).catch(() => {}),
    end: () => void call("process.end", { id }).catch(() => {}),
    kill: () => call("process.kill", { id }),
  };
}
