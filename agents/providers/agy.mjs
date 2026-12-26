// Google's Antigravity CLI (`agy`) as a provider: its files, its flags, its
// stream. It emits the same events as claude.mjs, which lists them.
//
// Unlike Claude Code it has no flag that takes its own tools away (shell,
// files, web, a browser of its own). So it lives in a home of the mod's, made
// anew before each start, where four things stand in the way:
//   1. an agent of ours that names no tools and takes only our MCP server's
//   2. settings that deny each kind of tool it has, and allow our server
//   3. a hook before every tool call, which lets only our server's through
//   4. this adapter, which ends the process if any other tool ran anyway
// Plugins, which can bring tools and programs of their own, are turned off.
// Nothing of the user's own ~/.gemini is read or changed. The sign-in is in
// the login keychain, which is why that home has a link to it.
//
// Tested with agy 1.5.14, signed in (scripts/prove-agy.mjs, 2026-12-19).
// After Yab's GeminiRunner.swift (Apache 2.0), which was made for 1.4.

/**
 * Whether a signed-in agy was asked for a shell, a file, the web and its own
 * browser, and could use none. Where that isn't so, it isn't offered.
 */
export const LOCKDOWN_PROVEN = true;

const SERVER = "arcmod";
const AGENT = "arcmod";
// Every MCP tool is called through this one, which is told server and tool.
const DISPATCHER = "call_mcp_tool";
const REFUSAL = "Only the tools of the server arcmod can be used here.";
const DENIED = ["read_file(*)", "write_file(*)", "command(*)", "read_url(*)", "execute_url(*)", "invoke_subagent(*)"];
const PLUGINS = ["swarm"];

const GUIDE = `

Your tools are those of the MCP server "${SERVER}". Call them with ${DISPATCHER}, with ServerName "${SERVER}", the tool's name as ToolName and what it takes as Arguments. Where you are told to call a tool by its name, such as start_task or finish, that is how. Anything else you seem to have (a shell, files, the web, a browser of your own, subagents) is turned off and will be refused, so don't try it.`;

// Told { toolCall: { name, args } }. Whatever it can't read, it refuses.
const GATE = `#!/bin/sh
input=$(cat)
field() { printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
if [ "$(field toolCall.name)" = '${DISPATCHER}' ] && [ "$(field toolCall.args.ServerName)" = '${SERVER}' ]; then
  printf '%s\\n' '{"decision":"allow"}'
else
  printf '%s\\n' '{"decision":"deny","reason":"${REFUSAL}"}'
fi
`;

// First on its PATH as \`open\`, and its $BROWSER: signed out, it would open
// Google's sign-in by itself.
const NO_BROWSER = "#!/bin/sh\nexit 1\n";

const json = (object) => `${JSON.stringify(object, null, 2)}\n`;

/**
 * What its home must hold before it starts.
 * @param {string} options.home
 * @param {string} options.instructions
 * @param {object} options.servers What mcpConfig() in claude.mjs gives, or
 *   no servers for a chat without tools.
 * @param {string[]} [options.plugins] Built-in ones found in the home.
 * @returns {{ path: string, text: string, mode: number }[]}
 */
export function agyFiles({ home, instructions, servers = { mcpServers: {} }, plugins = [] }) {
  const config = `${home}/.gemini/config`;
  return [
    { path: `${config}/gate.sh`, text: GATE, mode: 0o700 },
    { path: `${config}/hooks.json`, text: json({ "arcmod-gate": { PreToolUse: [{ matcher: "*", hooks: [{ type: "command", command: `/bin/sh "${config}/gate.sh"`, timeout: 10 }] }] } }), mode: 0o600 },
    { path: `${config}/config.json`, text: json({ plugins: Object.fromEntries([...new Set([...PLUGINS, ...plugins])].map((name) => [name, { enabled: false }])) }), mode: 0o600 },
    { path: `${config}/mcp_config.json`, text: json(servers), mode: 0o600 },
    { path: `${config}/agents/${AGENT}.md`, text: agentFile(instructions + (Object.keys(servers.mcpServers).length ? GUIDE : "")), mode: 0o600 },
    { path: `${home}/.gemini/antigravity-cli/settings.json`, text: json({ permissions: { deny: DENIED, allow: [`mcp(${SERVER}/*)`], ask: [] } }), mode: 0o600 },
    { path: `${home}/bin/open`, text: NO_BROWSER, mode: 0o700 },
    { path: `${home}/bin/browser`, text: NO_BROWSER, mode: 0o700 },
  ];
}

const agentFile = (instructions) => `---
name: ${AGENT}
description: The agent of the user's browser.
tools: []
inheritMcp: true
mainAgent: true
subagent: false
commandExecutionPolicy: off
---
${instructions}
`;

/** Its whole environment, from the one other CLIs get. */
export function agyEnvironment(env, home) {
  return {
    ...env,
    HOME: home,
    PATH: `${home}/bin:${env.PATH}`,
    BROWSER: `${home}/bin/browser`,
    ANTIGRAVITY_GEMINI_DIR: `${home}/.gemini`,
    // It is updated from the terminal, never by a chat.
    AGY_CLI_DISABLE_AUTO_UPDATE: "true",
  };
}

/** Folders with its own copy of a conversation, and whether a file there is of this one. */
export const agyCopies = (home) => ["conversations", "brain", "implicit", "annotations"].map((name) => `${home}/.gemini/antigravity-cli/${name}`);
/** Lists and logs that name conversations. It makes them anew; they may go whenever it isn't running. */
export const agyTraces = (home) => ["conversation_summaries.db", "conversation_summaries.db-shm", "conversation_summaries.db-wal", "jetbox_summaries_proto.pb", "history.jsonl", "cache/last_conversations.json", "log", "presence"].map((name) => `${home}/.gemini/antigravity-cli/${name}`);
export const isCopyOf = (session, path) => /^[0-9a-f-]{36}$/i.test(session) && new RegExp(`^${session}(\\.|-|$)`, "i").test(path.split("/").at(-1));

/** The Gemini models that `agy models` lists: [{ id, name }]. */
export function agyModels(output) {
  const found = new Map();
  for (const line of output.split("\n")) {
    const id = line.match(/(?:^|[\s(`"'|])(gemini-[a-z0-9._-]+)/i)?.[1];
    // An orchestrator works through subagents, which are refused.
    if (!id || found.has(id) || id.includes("orchestrator")) continue;
    const name = line.replace(id, "").replace(/[()[\]`"':*|•]/g, " ").replace(/\s+/g, " ").replace(/^[\s–-]+|[\s–-]+$/g, "");
    found.set(id, /[a-z]/i.test(name) ? name : id.split("-").map((part) => part[0].toUpperCase() + part.slice(1)).join(" "));
  }
  return [...found].map(([id, name]) => ({ id, name }));
}

export function agyArgs({ model, effort, session }) {
  const args = ["--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands", "--agent", AGENT];
  if (model) args.push("--model", model);
  if (effort) args.push("--effort", effort);
  if (session) args.push("--conversation", session);
  return args;
}

export class AgyAdapter {
  #options;
  #process = null;
  #turn = null;
  #session = null;

  /** The same options as ClaudeAdapter's. */
  constructor(options) {
    this.#options = options;
  }

  get running() {
    return this.#process !== null;
  }

  get busy() {
    return this.#turn !== null;
  }

  /** Its home must be ready (agyFiles). */
  async start(task, { model, effort, session } = {}) {
    const { command, cwd, env, spawn } = this.#options;
    this.#session = session ?? null;
    const process = await spawn({
      command,
      cwd,
      env,
      args: agyArgs({ model, effort, session }),
      onLine: (line) => this.#process === process && this.#line(line),
      onExit: (exit) => this.#process === process && this.#exited(exit),
    });
    this.#process = process;
    process.begin();
    if (task) this.send(task);
  }

  send(message) {
    if (!this.#process) throw new Error("Gemini isn't running");
    if (this.#turn) throw new Error("Gemini is still answering");
    this.#turn = { text: "", step: null, steps: new Map() };
    this.#process.write(`${JSON.stringify({ event: "user", message: { content: message } })}\n`);
  }

  /** It can't be interrupted, so its process ends; the next message goes on with the same conversation. */
  cancel() {
    if (this.#turn) this.#end(true);
  }

  #end(stopped) {
    const { text } = this.#turn;
    this.stop();
    this.#emit("done", { text, session: this.#session, usage: null, stopped });
  }

  /** Ends the process. Nothing is emitted after this. */
  async stop() {
    const process = this.#process;
    this.#process = null;
    this.#turn = null;
    await process?.kill();
  }

  #line(line) {
    let event;
    try {
      event = JSON.parse(line);
    } catch {
      return; // not one of its events
    }
    switch (event.event) {
      case "init":
        this.#began(event);
        break;
      case "step_update":
        if (this.#turn) this.#step(event.step_update ?? {});
        break;
      case "result":
        this.#result(event.result ?? {});
        break;
    }
  }

  // The tools it lists here are all it was built with, not what it may use.
  #began({ conversation_id: id, init = {} }) {
    const mode = init.permission_mode;
    if (mode !== undefined && mode !== "request-review") return this.#refuse(`the mode “${mode}”`);
    if (this.#session && id && id !== this.#session) return this.#sessionGone();
    if (id) this.#session = id;
  }

  #step(info) {
    const turn = this.#turn;
    // Not offered to our agent, and refused by the gate: no need to wait and see.
    if (info.subagent_info || info.step_type === "subagent") return this.#refuse("a subagent");
    if (info.step_type === "agent_response" && info.text_delta) {
      // Words after a tool call are a paragraph of their own.
      if (turn.step !== info.step_index && turn.text) this.#say("\n\n");
      turn.step = info.step_index;
      this.#say(info.text_delta);
    } else if (info.step_type === "tool" || info.tool_name) {
      // Whatever kind of step it says it is.
      this.#tool(info);
    }
  }

  #tool({ step_index: index, state, tool_name: named, tool_info: tool = {} }) {
    const { steps } = this.#turn;
    const step = steps.get(index) ?? { called: null, told: false, over: false };
    steps.set(index, step);
    if (step.over) return;
    const name = named ?? tool.name ?? "";
    const args = tool.parameters ?? tool.args ?? tool.arguments;
    // Only the first word of a step may say what it calls.
    if (name === DISPATCHER && args?.ServerName !== undefined) step.called = { server: args.ServerName, tool: args.ToolName, input: args.Arguments };
    // Which of our tools it may use now, the mod itself decides (tools.mjs).
    const ours = name === DISPATCHER && step.called?.server === SERVER;
    const ended = state === "DONE" || state === "ERROR";
    const said = [tool.error?.type, tool.error?.message, typeof tool.output === "string" ? tool.output : ""].filter(Boolean).join("\n");
    if (ours && !step.told) {
      step.told = true;
      this.#emit("tool_call", { id: String(index), name: step.called.tool, input: fromText(step.called.input) });
    }
    if (!ended) return;
    step.over = true;
    const failed = state === "ERROR" || !!tool.error;
    if (ours) {
      this.#emit("tool_result", { id: String(index), text: said, failed });
      // It would go on for 7 seconds or so only to say that it is done.
      if (step.called.tool === "finish" && !failed) this.#end(false);
    }
    // It is told before the gate has spoken. Refused, it may go on with ours.
    else if (!isRefused(said, state, tool)) this.#refuse(step.called ? `${step.called.server}: ${step.called.tool}` : name || "a tool without a name");
  }

  #refuse(what) {
    const turn = this.#turn;
    this.stop();
    this.#emit("error", { code: "not-allowed", message: `Antigravity used something it wasn't given (${what}), so it was stopped.`, text: turn?.text ?? "" });
  }

  #say(text) {
    this.#turn.text += text;
    this.#emit("text", { text });
  }

  #result({ status, response = "", error, usage = null, conversation_id: id }) {
    const turn = this.#turn;
    if (id && !this.#session) this.#session = id;
    if (!turn) return;
    if (isSessionGone(error)) return this.#sessionGone();
    this.#turn = null;
    if (status === "SUCCESS") this.#emit("done", { text: turn.text || response, session: this.#session, usage, stopped: false });
    else this.#emit("error", { ...failure(error), text: turn.text });
  }

  #exited({ code, stderr = "" }) {
    this.#process = null;
    if (isSessionGone(stderr)) return this.#sessionGone();
    const turn = this.#turn;
    this.#turn = null;
    if (!turn) return;
    const { code: kind, ...rest } = failure(stderr);
    if (kind !== "failed") this.#emit("error", { code: kind, ...rest, text: turn.text });
    else this.#emit("error", { code: "exited", message: `Antigravity stopped before it finished (exit code ${code}).${stderr ? `\n${stderr.trim()}` : ""}`, text: turn.text });
  }

  #sessionGone() {
    this.stop();
    this.#session = null;
    this.#emit("error", { code: "session-gone", message: "Antigravity no longer has this conversation.", text: "" });
  }

  #emit(type, detail) {
    this.#options.emit({ type, ...detail });
  }
}

// Its arguments come as an object or as the text of one.
function fromText(input) {
  if (typeof input !== "string") return input ?? {};
  try {
    return JSON.parse(input);
  } catch {
    return {};
  }
}

// In our gate's own words: a command that ran can fail with "permission denied".
const isRefused = (said, state, tool) => (state === "ERROR" || !!tool.error) && said.includes(REFUSAL);
const isSessionGone = (text) => /conversation\b.{0,80}\bnot found|no (such )?conversation/i.test(text ?? "");

function failure(said = "") {
  const text = said ?? "";
  if (/authentication (required|failed)|not signed in|sign in to|log ?in, then|no credentials/i.test(text)) return { code: "auth", message: "Antigravity isn't signed in." };
  if (/quota|rate limit|resource_exhausted|too many requests/i.test(text)) return { code: "limit", message: "You've reached your Gemini limit." };
  return { code: "failed", message: text.trim() || "Gemini couldn't answer." };
}
