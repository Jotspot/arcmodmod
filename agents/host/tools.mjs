// The browser tools an agent can be given, in two kits: a chat reads the page
// the user shared, a task works in that tab and in tabs of its own. What is asked for is
// checked here, whatever the CLI or the model says.

const CHUNK = 30000;
const KEYS = ["Enter", "Escape", "Tab", "Shift+Tab", "Backspace", "Delete", "Space", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "PageUp", "PageDown", "Home", "End"];

const words = (text) => [{ type: "text", text }];

function part({ title, url, text }, start, again) {
  if (start > 0 && start >= text.length) throw new Error(`The text has only ${text.length} characters, so start must be less than that.`);
  let end = Math.min(start + CHUNK, text.length);
  if (end < text.length) {
    const line = text.lastIndexOf("\n", end);
    if (line > start + CHUNK / 2) end = line;
  }
  const which = end < text.length || start ? `Characters ${start} to ${end} of ${text.length}.${end < text.length ? ` For the next part, call ${again} ${end}.` : ""}\n` : "";
  return `Title: ${title}\nAddress: ${url}\n${which}\n${text.slice(start, end) || "(No text on this page.)"}`;
}

const START = { type: "integer", minimum: 0, description: "Where in the text to begin. Leave it out for the beginning." };
const TAB = { type: "string", required: true, description: "The tab's id: user for the user's page that came with the message, or one from tab_open or tabs_list, such as t1." };
const REF = { type: "string", required: true, pattern: /^(f\d+)?e\d+$/, like: "a ref from the latest snapshot, such as e12", description: "The ref of the element in the latest snapshot, such as e12." };

const WHICH = { type: "string", description: "Which page, when the message came with more than one: its tab in <page>, such as user2. Leave it out for the first." };

// One of the pages that came with the message.
function pageOf(pages, tab = [...pages.keys()][0]) {
  const page = pages.get(tab);
  if (!page) throw new Error(`there is no page "${tab}" with this message. There is: ${[...pages.keys()].join(", ")}.`);
  return page;
}

const CHAT = {
  snapshot: {
    description:
      "Reads a page the user shared: its title, address and all its visible text, including what is below the fold. " +
      "Long pages come in parts. If the text you need isn't there (a drawing, a chart, a map), use screenshot.",
    properties: { tab: WHICH, start: START },
    async run({ tab, start = 0 }, { pages }) {
      return words(part(await pageOf(pages, tab).read(), start, "snapshot with start"));
    },
  },
  screenshot: {
    description: "Takes a picture of the part of the shared page that is on screen now. For how it looks, or what snapshot can't read.",
    properties: { tab: WHICH },
    async run({ tab }, { pages }) {
      return [{ type: "image", data: await pageOf(pages, tab).screenshot(), mimeType: "image/jpeg" }];
    },
  },
  start_task: {
    description:
      "Hands the user's message to an agent that can open, click and type in their browser. Call it when they ask for something to be done, or when the answer isn't on the shared page but may be elsewhere on its site or on the web. " +
      "Not for what you can answer yourself or from the shared page.",
    properties: {},
    async run(_, { startTask }) {
      startTask();
      return words("The agent has taken over. Write nothing more.");
    },
  },
};

const TASK = {
  tabs_list: {
    description: "Lists your tabs, with their ids, titles and addresses, with the user's page if one came with their message.",
    properties: {},
    async run(_, { desk }) {
      return words(desk.list());
    },
  },
  tab_open: {
    description: "Opens a web page in a new tab of yours, behind the user's, and reads it: you get its id and a snapshot. For another page in a tab you have, use navigate.",
    properties: {
      url: { type: "string", required: true, description: "The full address, such as https://en.wikipedia.org/wiki/Paris." },
    },
    async run({ url }, { desk }) {
      const tab = await desk.open(url);
      return words(`Opened tab ${tab}.\n\n${await see(desk, tab)}`);
    },
  },
  navigate: {
    description: "Goes to another address in one of your tabs and reads the page.",
    properties: { tab: TAB, url: { type: "string", required: true, description: "The full address." } },
    async run({ tab, url }, { desk }) {
      await desk.navigate(tab, url);
      return words(await see(desk, tab));
    },
  },
  snapshot: {
    description:
      "Reads a page: its title, address and all its visible text, including what is below the fold. What you can use is in brackets with its ref, " +
      "like [e12 link: History] or [e13 field: Search = (empty)]. Long pages come in parts.",
    properties: { tab: TAB, start: START },
    async run({ tab, start = 0 }, { desk }) {
      return words(await see(desk, tab, start));
    },
  },
  click: {
    description: "Clicks something on a page. If that leads to another page, you get its snapshot; if not, take one to see what changed.",
    properties: { tab: TAB, ref: REF },
    async run({ tab, ref }, { desk, permit }) {
      const seen = await desk.look(tab, { ref, how: "click" });
      const asked = await allow(seen, permit);
      return words(await after(desk, tab, `Clicked “${seen.label}”.`, await desk.click(tab, ref, { label: seen.label, expect: asked ? seen.label : undefined })));
    },
  },
  type: {
    description: "Puts text in a field in place of what is there, or chooses from a list by its words. With submit, presses Enter afterwards.",
    properties: {
      tab: TAB,
      ref: REF,
      text: { type: "string", required: true, empty: true, description: "What to type. An empty text clears the field." },
      submit: { type: "boolean", description: "Press Enter afterwards, to search or send." },
    },
    async run({ tab, ref, text, submit = false }, { desk, permit }) {
      const value = await desk.type(tab, ref, text);
      const typed = `${ref} now holds: ${value || "(nothing)"}.`;
      if (!submit) return words(typed);
      await allow(await desk.look(tab, { how: "enter" }), permit);
      return words(await after(desk, tab, `${typed} Enter was pressed.`, await desk.press(tab, "Enter")));
    },
  },
  press_key: {
    description: `Presses a key where you last clicked or typed in the tab. Keys: ${KEYS.join(", ")}. To write text, use type.`,
    properties: { tab: TAB, key: { type: "string", required: true, enum: KEYS, description: "The key's name." } },
    async run({ tab, key }, { desk, permit }) {
      if (key === "Enter" || key === "Space") {
        const seen = await desk.look(tab, { how: key === "Enter" ? "enter" : "space" });
        await allow(seen, permit);
      }
      return words(await after(desk, tab, `Pressed ${key}.`, await desk.press(tab, key)));
    },
  },
  scroll: {
    description: "Scrolls a page by most of a screen. Only needed for pages that load more as you scroll, and before a screenshot: snapshot reads the whole page.",
    properties: {
      tab: TAB,
      direction: { type: "string", required: true, enum: ["down", "up"], description: "Which way." },
      ref: { ...REF, required: false, description: "Something inside the list or panel to scroll, instead of the page." },
    },
    async run({ tab, direction, ref }, { desk }) {
      return words(`Scrolled ${direction}. It is now at ${await desk.scroll(tab, direction, ref)}% of its length.`);
    },
  },
  screenshot: {
    description: "Takes a picture of the part of a page that is on screen. For how something looks, or what snapshot can't read: a chart, a map, a drawing.",
    properties: { tab: TAB },
    async run({ tab }, { desk }) {
      return [{ type: "image", data: await desk.screenshot(tab), mimeType: "image/jpeg" }];
    },
  },
  wait_for: {
    description: "Waits until some text is on a page, or with gone, until it no longer is.",
    properties: {
      tab: TAB,
      text: { type: "string", required: true, description: "The text to look for." },
      gone: { type: "boolean", description: "Wait until it has gone instead." },
      seconds: { type: "integer", minimum: 1, maximum: 60, description: "The longest to wait, up to 60. 10 if left out." },
    },
    async run({ tab, text, gone = false, seconds = 10 }, { desk, stopped }) {
      const came = await desk.waitFor(tab, { text, gone, seconds, stopped });
      return words(came ? `“${text}” ${gone ? "has gone" : "is there"}.` : `After ${seconds} seconds “${text}” ${gone ? "is still there" : "still isn't there"}. Take a snapshot to see what is.`);
    },
  },
  ask_user: {
    description: "Asks the user a question in the chat and waits for the answer. For a choice that is theirs, something only they know, or a step you can't do, such as signing in or typing a password in the tab.",
    properties: { question: { type: "string", required: true, description: "The question, in the language they write in." } },
    async run({ question }, { askUser }) {
      return words(`The user answered: ${await askUser(question)}`);
    },
  },
  finish: {
    description: "Ends the task. Call it once, when it is done or can't be done.",
    properties: { summary: { type: "string", required: true, description: "What the user reads: the answer or what was done, and what wasn't. Markdown is fine." } },
    async run({ summary }, { finish }) {
      finish(summary);
      return words("The user has your summary. Write nothing more.");
    },
  },
};

export const KITS = { chat: CHAT, task: TASK };

async function see(desk, tab, start = 0) {
  return part(await desk.read(tab), start, `snapshot with tab ${tab} and start`);
}

// What has to wait for the user's OK. Resolves to whether they were asked.
async function allow({ label, risk, details, site }, permit) {
  if (!risk) return false;
  const what = risk === "submit" ? `Submit${label ? ` “${label}”` : ""} on ${site}?` : `Press “${label}” on ${site}?`;
  if (await permit({ text: what, details })) return true;
  throw new Error("The user said no to this. Don't try it another way. Ask them with ask_user what they want instead, or finish.");
}

async function after(desk, tab, did, { moved, closed, notes }) {
  const lines = [did, ...notes];
  if (closed) return [...lines, "The tab closed itself."].join("\n");
  if (!moved) return [...lines, "The address is the same. Take a snapshot to see what changed."].join("\n");
  return `${lines.join("\n")}\n\n${await see(desk, tab)}`;
}

export const toolNames = (kit) => Object.keys(KITS[kit]);

/** MCP definitions of a kit's tools. */
export function definitions(kit) {
  return Object.entries(KITS[kit]).map(([name, { description, properties }]) => ({
    name,
    description,
    inputSchema: {
      type: "object",
      properties: Object.fromEntries(Object.entries(properties).map(([key, { required, pattern, like, empty, ...rule }]) => [key, rule])),
      required: Object.keys(properties).filter((key) => properties[key].required),
      additionalProperties: false,
    },
  }));
}

/** Why the arguments won't do, naming the right ones, or null. */
export function wrongArgs(kit, name, args) {
  const { properties } = KITS[kit][name];
  const right = Object.entries(properties).map(([key, { type, required }]) => `${key} (${type}${required ? "" : ", optional"})`).join(", ");
  const takes = right ? `${name} takes only: ${right}.` : `${name} takes no arguments.`;
  if (typeof args !== "object" || args === null || Array.isArray(args)) return `Arguments must be an object. ${takes}`;
  for (const key of Object.keys(args)) if (!Object.hasOwn(properties, key)) return `There is no argument "${key}". ${takes}`;
  for (const [key, rule] of Object.entries(properties)) {
    const value = args[key];
    if (value === undefined) {
      if (rule.required) return `${key} is missing. ${takes}`;
    } else if (rule.type === "integer") {
      const { minimum, maximum = Infinity } = rule;
      if (!Number.isInteger(value) || value < minimum || value > maximum) return `${key} must be a whole number, ${maximum < Infinity ? `${minimum} to ${maximum}` : `${minimum} or more`}. ${takes}`;
    } else if (typeof value !== rule.type) {
      return `${key} must be a ${rule.type}. ${takes}`;
    } else if (rule.enum && !rule.enum.includes(value)) {
      return `${key} must be one of: ${rule.enum.join(", ")}.`;
    } else if (rule.pattern && !rule.pattern.test(value)) {
      return `${key} must be ${rule.like}. ${takes}`;
    } else if (rule.type === "string" && rule.required && !rule.empty && !value.trim()) {
      return `${key} is empty. ${takes}`;
    }
  }
  return null;
}

/**
 * Runs a call. Always resolves to an MCP tool result.
 * @param {"chat"|"task"|null} call.kit
 * @param {object|null} call.at What the tools work on: { pages, startTask } for a chat,
 *   pages being a Map by their names; { desk, permit, askUser, finish, stopped } for a task. null: nothing now.
 */
export async function runTool({ kit, name, args, at }) {
  const fail = (text) => ({ content: words(text), isError: true });
  if (!Object.hasOwn(KITS[kit], name)) return fail(`There is no tool "${name}". You have: ${toolNames(kit).join(", ")}.`);
  const wrong = wrongArgs(kit, name, args);
  if (wrong) return fail(wrong);
  if (!at) return fail("The user stopped this. Do nothing more.");
  if (kit === "chat" && name !== "start_task" && !at.pages.size) return fail("The user shared no page with this message. Tell them to open a web page, or to press “+ This page” above the message box.");
  try {
    return { content: await KITS[kit][name].run(args, at) };
  } catch (err) {
    return fail(kit === "chat" && name !== "start_task" ? `The page couldn't be read: ${err.message}` : err.message);
  }
}
