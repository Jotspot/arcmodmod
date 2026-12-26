// Claude Code as a provider: its flags, its stream, and nothing else. The rest
// of the mod sees only the events below, never this CLI's own output.
//
//   text              { text }                       the next piece of the answer
//   thought           { text }                       the next piece of its thinking, as the CLI sums it up
//   tool_call         { id, name, input }
//   tool_result       { id, text, failed }
//   needs_permission  never: our tools ask for themselves (host/tools.mjs)
//   done              { text, session, usage, stopped }
//   error             { code, message, session, resetsAt }
//   usage             { windows }                    of the plan: { session, week }, each { used: 0 to 1, resetsAt }
//
// error codes: auth, limit, session-gone, not-allowed, exited, failed
//
// Tested with Claude Code 2.1.337 and 2.1.353. `claude --help` doesn't mention the
// control requests (initialize, interrupt, get_usage); they are checked by
// running them.

const SERVER = "arcmod";
const NO_SERVERS = JSON.stringify({ mcpServers: {} });

// --safe-mode would be simpler, but it turns off our own MCP server as well.
const ENV = {
  CLAUDE_CODE_DISABLE_CLAUDE_MDS: "1",
  CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1",
  // Otherwise it can hold tools back and offer a search for them instead.
  ENABLE_TOOL_SEARCH: "false",
  // A tool may wait for the user for as long as they like.
  MCP_TOOL_TIMEOUT: "86400000",
  // It is updated from the terminal, never by a chat.
  DISABLE_AUTOUPDATER: "1",
};

// Joins the CLI's stdin and stdout to a socket of ArcMod's (arc/listener.mjs),
// which begins with the token. macOS has both programs. The token isn't among
// the arguments, which other programs can see.
const RELAY = '{ printf "%s\\n" "$ARCMOD_TOKEN"; exec /bin/cat; } | /usr/bin/nc 127.0.0.1 "$ARCMOD_PORT"';

/** The MCP config file's contents. */
export function mcpConfig({ port, token }) {
  return { mcpServers: { [SERVER]: { command: "/bin/sh", args: ["-c", RELAY], env: { ARCMOD_PORT: String(port), ARCMOD_TOKEN: token } } } };
}

const fullName = (tool) => `mcp__${SERVER}__${tool}`;

export function claudeArgs({ model, effort, session, instructions, tools = [], config }) {
  const args = [
    "-p",
    "--input-format", "stream-json",
    "--output-format", "stream-json",
    "--verbose",
    "--include-partial-messages",
    // None of its own tools (shell, files, web), no server but ours, and none
    // of the user's settings, plugins or hooks.
    "--tools", "",
    "--strict-mcp-config", "--mcp-config", tools.length ? config : NO_SERVERS,
    "--setting-sources", "",
    "--settings", JSON.stringify({ disableAllHooks: true, showThinkingSummaries: true }),
    "--disable-slash-commands",
    "--permission-prompts", "none",
    "--system-prompt", tools.length ? `${instructions}\n\nThe full name of each of your tools begins with ${fullName("")}, as in ${fullName(tools[0])}. Call them by that name, also where they are named without it here.` : instructions,
    // Otherwise a resumed chat keeps the instructions it began with, however
    // much the mod has learned since.
    "--system-prompt-snapshot", "off",
  ];
  if (tools.length) args.push("--allowedTools", tools.map(fullName).join(","));
  if (model) args.push("--model", model);
  if (effort) args.push("--effort", effort);
  if (session) args.push("--resume", session);
  return args;
}

export class ClaudeAdapter {
  #options;
  #process = null;
  #turn = null;
  #allowed = new Set();
  /** Calls of tools that don't exist, until they are answered: id → name. */
  #misnamed = new Map();
  #limit = null;
  #session = null;
  #requests = 0;

  /**
   * @param {object} options
   * @param {string} options.command Full path of the CLI.
   * @param {string} options.cwd An empty folder of the mod's own.
   * @param {object} options.env Its whole environment.
   * @param {Function} options.spawn Starts a process (process.mjs).
   * @param {Function} options.emit Hears every event.
   */
  constructor(options) {
    this.#options = options;
  }

  get running() {
    return this.#process !== null;
  }

  get busy() {
    return this.#turn !== null;
  }

  /**
   * @param {string[]} how.tools Names of our tools it gets.
   * @param {string} how.config Path of the file mcpConfig() was written to.
   */
  async start(task, { model, effort, session, instructions, tools = [], config } = {}) {
    const { command, cwd, env, spawn } = this.#options;
    this.#allowed = new Set(tools.map(fullName));
    this.#session = session ?? null;
    const process = await spawn({
      command,
      cwd,
      env: { ...env, ...ENV },
      args: claudeArgs({ model, effort, session, instructions, tools, config }),
      onLine: (line) => this.#process === process && this.#line(line),
      onExit: (exit) => this.#process === process && this.#exited(exit),
    });
    this.#process = process;
    process.begin();
    // Answered once it is ready. It makes the CLI do its slow start now.
    this.#control({ subtype: "initialize" });
    if (task) this.send(task);
  }

  send(message) {
    if (!this.#process) throw new Error("Claude isn't running");
    if (this.#turn) throw new Error("Claude is still answering");
    this.#turn = { text: "", blocks: 0, failure: null, canceled: false };
    this.#write({ type: "user", message: { role: "user", content: [{ type: "text", text: message }] } });
  }

  /** Asks how much of the plan is used, which uses none of it. `usage` follows. */
  askUsage() {
    if (this.#process) this.#control({ subtype: "get_usage" });
  }

  /** Ends the answer, not the process. `done` follows, with stopped: true. */
  cancel() {
    if (!this.#turn || this.#turn.canceled) return;
    this.#turn.canceled = true;
    this.#control({ subtype: "interrupt" });
  }

  /** Ends the process. Nothing is emitted after this. */
  async stop() {
    const process = this.#process;
    this.#process = null;
    this.#turn = null;
    await process?.kill();
  }

  #control(request) {
    this.#requests += 1;
    this.#write({ type: "control_request", request_id: `arcmod-${this.#requests}`, request });
  }

  #write(message) {
    this.#process.write(`${JSON.stringify(message)}\n`);
  }

  #line(line) {
    let event;
    try {
      event = JSON.parse(line);
    } catch {
      return; // not one of its events
    }
    if (event.session_id) this.#session = event.session_id;

    switch (event.type) {
      case "system":
        if (event.subtype === "init") this.#checkTools(event);
        break;
      case "stream_event":
        if (!event.parent_tool_use_id) this.#partial(event.event);
        break;
      case "assistant":
        this.#assistant(event);
        break;
      case "user":
        this.#toolResults(event);
        break;
      case "control_request":
        // It asks to use something. What it was given never asks.
        if (event.request?.subtype === "can_use_tool") this.#refuse(event.request.tool_name);
        break;
      case "rate_limit_event":
        // Said once by each process, and when something changes.
        this.#limit = event.rate_limit_info ?? null;
        this.#usage(this.#limit?.unifiedWindows, ({ utilization, resetsAt }) => ({ used: utilization, resetsAt: resetsAt * 1000 }));
        break;
      case "control_response":
        this.#usage(event.response?.response?.rate_limits, ({ utilization, resets_at: at }) => ({ used: utilization / 100, resetsAt: Date.parse(at) }));
        break;
      case "result":
        this.#result(event);
        break;
    }
  }

  // It says what it has been given with its first answer. Anything we didn't
  // give it means a flag no longer does what we rely on: stop at once.
  #checkTools({ tools = [], mcp_servers: servers = [] }) {
    const extra = tools.find((name) => !this.#allowed.has(name)) ?? servers.find(({ name }) => name !== SERVER || !this.#allowed.size)?.name;
    if (extra) this.#refuse(extra);
  }

  #refuse(name) {
    const turn = this.#turn;
    this.stop();
    if (turn) {
      this.#emit("error", {
        code: "not-allowed",
        message: `Claude Code had a tool it wasn't given (${name}), so it was stopped.`,
        text: turn.text,
      });
    }
  }

  #partial(event) {
    const turn = this.#turn;
    if (!turn) return;
    if (event?.type === "content_block_start" && event.content_block?.type === "text") {
      turn.blocks += 1;
      if (turn.blocks > 1 && turn.text) this.#say("\n\n");
    } else if (event?.type === "content_block_start" && event.content_block?.type === "thinking") {
      this.#emit("thought", { text: "\n\n" });
    } else if (event?.type === "content_block_delta" && event.delta?.type === "thinking_delta") {
      if (event.delta.thinking) this.#emit("thought", { text: event.delta.thinking });
    } else if (event?.type === "content_block_delta" && event.delta?.type === "text_delta") {
      this.#say(event.delta.text);
    }
  }

  #say(text) {
    if (!text) return;
    this.#turn.text += text;
    this.#emit("text", { text });
  }

  #assistant(event) {
    if (event.error && this.#turn) this.#turn.failure = event.error;
    for (const part of event.message?.content ?? []) {
      if (part.type !== "tool_use") continue;
      // What it has was checked when it began, so this is a name it got wrong,
      // such as "click" without what goes before it. What comes back tells.
      if (!this.#allowed.has(part.name)) {
        this.#misnamed.set(part.id, part.name);
        continue;
      }
      this.#emit("tool_call", { id: part.id, name: part.name.slice(fullName("").length), input: part.input });
    }
  }

  #toolResults(event) {
    const content = event.message?.content;
    if (!Array.isArray(content)) return;
    for (const part of content) {
      if (part.type !== "tool_result") continue;
      const text = Array.isArray(part.content) ? part.content.map((piece) => piece.text ?? "").join("\n") : (part.content ?? "");
      const misnamed = this.#misnamed.get(part.tool_use_id);
      if (misnamed !== undefined) {
        this.#misnamed.delete(part.tool_use_id);
        // Told there is no such tool, it tries again. Anything else means one ran.
        if (part.is_error === true && text.includes("No such tool available")) continue;
        return this.#refuse(misnamed);
      }
      this.#emit("tool_result", { id: part.tool_use_id, text, failed: part.is_error === true });
    }
  }

  #usage(said, read) {
    const windows = {};
    for (const [name, its] of [["session", said?.five_hour], ["week", said?.seven_day]]) {
      const { used, resetsAt } = its ? read(its) : {};
      if (Number.isFinite(used) && Number.isFinite(resetsAt)) windows[name] = { used, resetsAt };
    }
    if (Object.keys(windows).length) this.#emit("usage", { windows });
  }

  #result(event) {
    const said = [event.result, ...(event.errors ?? [])].filter(Boolean).join("\n");
    if (isSessionGone(said)) return this.#sessionGone();
    const turn = this.#turn;
    if (!turn) return;
    this.#turn = null;
    const stopped = turn.canceled || String(event.terminal_reason ?? "").startsWith("aborted");
    if (event.is_error && !stopped) {
      this.#emit("error", { ...this.#failure(turn.failure, said), text: turn.text });
      return;
    }
    this.#emit("done", {
      text: turn.text || (stopped ? "" : (event.result ?? "")),
      session: this.#session,
      usage: event.usage ?? null,
      stopped,
    });
  }

  #exited({ code, stderr }) {
    this.#process = null;
    if (isSessionGone(stderr)) return this.#sessionGone();
    const turn = this.#turn;
    this.#turn = null;
    if (!turn) return;
    if (turn.canceled) {
      this.#emit("done", { text: turn.text, session: this.#session, usage: null, stopped: true });
      return;
    }
    const failure = this.#failure(turn.failure, stderr);
    if (failure.code === "failed") {
      failure.code = "exited";
      failure.message = `Claude Code stopped before it finished (exit code ${code}).${stderr ? `\n${stderr.trim()}` : ""}`;
    }
    this.#emit("error", { ...failure, text: turn.text });
  }

  // Said even between answers: the chat has to begin a new session.
  #sessionGone() {
    this.stop();
    this.#session = null;
    this.#emit("error", { code: "session-gone", message: "Claude Code no longer has this conversation.", text: "" });
  }

  #failure(kind, said) {
    if (kind === "authentication_failed" || /not logged in|please run \/login|invalid api key|oauth token/i.test(said)) {
      return { code: "auth", message: "Claude Code isn't signed in." };
    }
    if (kind === "rate_limit" || this.#limit?.status === "rejected") {
      const resetsAt = this.#limit?.resetsAt ? this.#limit.resetsAt * 1000 : null;
      return { code: "limit", message: "You've reached your Claude limit.", resetsAt };
    }
    return { code: "failed", message: said.trim() || "Claude Code couldn't answer." };
  }

  #emit(type, detail) {
    this.#options.emit({ type, ...detail });
  }
}

function isSessionGone(text) {
  return /No conversation found with session ID/i.test(text ?? "");
}
