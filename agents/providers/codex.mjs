// OpenAI's Codex CLI as a provider, through its app-server: JSON-RPC, one
// message a line. It emits the same events as claude.mjs, which lists them.
//
// It uses the user's own ~/.codex for the sign-in, and changes nothing there.
// What stands between a page and this Mac:
//   1. each kind of tool it has is switched off for this process (codexArgs)
//   2. the user's own MCP servers are switched off for the conversation, and
//      ours added, in what goes to its stdin: the token isn't among arguments
//   3. its sandbox is read-only without a network, and nothing can be approved
//   4. this adapter, which ends the process if any other tool ran anyway
// Its models call tools from a small JavaScript runner ("code mode") that has
// no files, network or modules of its own.
//
// Its conversations are kept with the user's other Codex ones, until the chat
// is deleted.
//
// Tested with codex-cli 0.164.0, signed in (agents/tests/prove-codex.mjs).

const SERVER = "arcmod";
const OFF = [
  "shell_tool", "unified_exec", "view_image", "image_generation", "apps", "plugins", "remote_plugin", "hooks", "memories", "goals",
  "multi_agent", "browser_use", "browser_use_external", "in_app_browser", "computer_use", "skill_search", "tool_suggest",
  "skill_mcp_dependency_install", "workspace_dependencies", "sleep_tool",
];
/** Things in an answer that aren't a tool, or that do nothing outside it. */
const HARMLESS = ["userMessage", "agentMessage", "reasoning", "plan", "contextCompaction", "sleep"];

/** A name it doesn't know is ignored, so this also does for other versions. */
export function codexArgs() {
  const settings = [
    ...OFF.map((name) => `features.${name}=false`),
    "features.multi_agent_v2={enabled=false,disable_native_tools=true}", "agents.enabled=false",
    'web_search="disabled"', "project_doc_max_bytes=0", "analytics.enabled=false",
  ];
  return ["app-server", ...settings.flatMap((each) => ["-c", each])];
}

/** Deletes its copy of a conversation. */
export const codexForgetArgs = (session) => (/^[0-9a-f-]{36}$/i.test(session) ? ["delete", "--force", session] : null);

/** The models that `model/list` gives, for the menu: [{ id, name }]. */
export const codexModels = (listed) => (listed ?? []).filter(({ hidden, id }) => id && !hidden).map(({ id, displayName }) => ({ id, name: displayName || id }));

const fullName = (tool) => `mcp__${SERVER}__${tool}`;

/** What one conversation runs with. `theirs`: names of the user's own servers. */
export function codexThread({ cwd, model, instructions, tools = [], servers, theirs = [], passing = false }) {
  const ours = tools.length ? servers?.mcpServers?.[SERVER] : null;
  const all = Object.fromEntries(theirs.map((name) => [name, { enabled: false }]));
  // A tool may wait for the user for as long as they like.
  if (ours) all[SERVER] = { ...ours, enabled: true, default_tools_approval_mode: "approve", tool_timeout_sec: 86400 };
  return {
    cwd,
    ...(passing ? { ephemeral: true } : {}),
    ...(model ? { model } : {}),
    sandbox: "read-only",
    approvalPolicy: "never",
    baseInstructions: tools.length ? `${instructions}\n\nThe full name of each of your tools begins with ${fullName("")}, as in ${fullName(tools[0])}. Where you are told to call a tool by its name, that is the one. You have no shell, files or web of your own, so don't try them.` : instructions,
    config: { mcp_servers: all, "skills.include_instructions": false },
  };
}

export class CodexAdapter {
  #options;
  #process = null;
  #turn = null;
  #session = null;
  #model = null;
  #effort = null;
  #ready = false;
  /** Why it can't answer, when nobody had asked yet. */
  #failed = null;
  #requests = 0;
  /** Request id → what hears the answer. */
  #waiting = new Map();
  #resetsAt = null;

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

  /**
   * @param {object} how.servers What mcpConfig() in claude.mjs gives.
   * @param {boolean} how.passing It keeps no copy of the conversation.
   */
  async start(task, { model, effort, session, instructions, tools = [], servers, passing = false } = {}) {
    const { command, cwd, env, spawn } = this.#options;
    this.#session = session ?? null;
    this.#model = model;
    this.#effort = effort;
    const process = await spawn({
      command,
      cwd,
      env,
      args: codexArgs(),
      onLine: (line) => this.#process === process && this.#line(line),
      onExit: (exit) => this.#process === process && this.#exited(exit),
    });
    this.#process = process;
    process.begin();
    this.#prepare(process, { cwd, model, instructions, tools, servers, passing }).catch((err) => {
      if (this.#process === process) this.#fail(err.info ?? { message: err.message });
    });
    if (task) this.send(task);
  }

  async #prepare(process, how) {
    await this.#ask("initialize", { clientInfo: { name: "arcmod", title: "Arc Mod Mod", version: "1" } });
    this.#write({ method: "initialized" });
    // No server starts before a conversation does.
    const { config } = await this.#ask("config/read", { includeLayers: false });
    const thread = codexThread({ ...how, theirs: Object.keys(config?.mcp_servers ?? {}) });
    let begun;
    try {
      begun = await this.#ask(this.#session ? "thread/resume" : "thread/start", this.#session ? { threadId: this.#session, excludeTurns: true, ...thread } : thread);
    } catch (err) {
      if (this.#session && isSessionGone(err.message)) return this.#sessionGone();
      throw err;
    }
    if (this.#process !== process) return;
    this.#session = begun.thread.id;
    this.#ready = true;
    if (this.#turn) this.#begin();
    const { data } = await this.#ask("model/list", {}).catch(() => ({}));
    if (this.#process === process && data) this.#emit("models", { models: codexModels(data) });
  }

  send(message) {
    if (!this.#process) throw new Error("Codex isn't running");
    if (this.#turn) throw new Error("Codex is still answering");
    this.#turn = { message, id: null, text: "", parted: false, canceled: false };
    if (this.#failed) this.#fail(this.#failed);
    else if (this.#ready) this.#begin();
  }

  #begin() {
    const turn = this.#turn;
    this.#ask("turn/start", { threadId: this.#session, input: [{ type: "text", text: turn.message }], summary: "auto", ...(this.#model ? { model: this.#model } : {}), ...(this.#effort ? { effort: this.#effort } : {}) }).then(
      ({ turn: { id } }) => {
        if (this.#turn !== turn) return;
        turn.id = id;
        if (turn.canceled) this.#interrupt();
      },
      (err) => {
        if (this.#turn === turn) this.#fail(err.info ?? { message: err.message });
      },
    );
  }

  /** Ends the answer, not the process. `done` follows, with stopped: true. */
  cancel() {
    const turn = this.#turn;
    if (!turn || turn.canceled) return;
    turn.canceled = true;
    if (turn.id) this.#interrupt();
    // It hasn't been asked yet, and won't be.
    else if (!this.#ready) this.#done(true);
  }

  #interrupt() {
    this.#ask("turn/interrupt", { threadId: this.#session, turnId: this.#turn.id }).catch(() => {});
  }

  /** Ends the process. Nothing is emitted after this. */
  async stop() {
    const process = this.#process;
    this.#process = null;
    this.#turn = null;
    this.#ready = false;
    this.#waiting.clear();
    await process?.kill();
  }

  #ask(method, params) {
    const id = ++this.#requests;
    const { promise, resolve, reject } = Promise.withResolvers();
    this.#waiting.set(id, { resolve, reject });
    this.#write({ id, method, params });
    return promise;
  }

  #write(message) {
    this.#process?.write(`${JSON.stringify(message)}\n`);
  }

  #line(line) {
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      return; // not one of its messages
    }
    const { id, method, params = {}, result, error } = message;
    if (method === undefined) {
      const asked = this.#waiting.get(id);
      this.#waiting.delete(id);
      if (error) asked?.reject(Object.assign(new Error(error.message ?? "Codex couldn't answer."), { info: { message: error.message, codexErrorInfo: error.data?.codexErrorInfo } }));
      else asked?.resolve(result ?? {});
      return;
    }
    if (id !== undefined) return this.#asked(id, method);
    if (params.threadId && this.#session && params.threadId !== this.#session) {
      // Another conversation in this process could only be a subagent's.
      return this.#refuse("a subagent");
    }
    switch (method) {
      case "mcpServer/startupStatus/updated":
        if (params.name !== SERVER) this.#refuse(`the server ${params.name}`);
        else if (params.status === "failed") this.#fail({ message: "ArcMod's tools didn't reach Codex." });
        break;
      case "account/rateLimits/updated":
        this.#limits(params.rateLimits);
        break;
      case "item/agentMessage/delta":
        if (this.#turn && params.delta) this.#say(params.delta);
        break;
      case "item/reasoning/summaryPartAdded":
        if (this.#turn) this.#emit("thought", { text: "\n\n" });
        break;
      case "item/reasoning/summaryTextDelta":
        if (this.#turn && params.delta) this.#emit("thought", { text: params.delta });
        break;
      case "item/started":
        this.#item(params.item ?? {}, false);
        break;
      case "item/completed":
        this.#item(params.item ?? {}, true);
        break;
      case "turn/completed":
        this.#completed(params.turn ?? {});
        break;
    }
  }

  // It asks for something. Nothing here can say yes to a command or a file.
  #asked(id, method) {
    if (method === "mcpServer/elicitation/request") return this.#write({ id, result: { action: "decline", content: null, _meta: null } });
    this.#write({ id, error: { code: -32601, message: "That isn't possible here." } });
    if (/approval/i.test(method)) this.#refuse(method);
  }

  #item(item, over) {
    const { type, id, status } = item;
    if (type === "agentMessage" && !over && this.#turn) this.#turn.parted = !!this.#turn.text;
    if (HARMLESS.includes(type)) return;
    if (type === "mcpToolCall" && item.server === SERVER) {
      if (!this.#turn) return;
      if (!over) return this.#emit("tool_call", { id, name: item.tool, input: item.arguments ?? {} });
      const text = item.error?.message ?? (item.result?.content ?? []).map((piece) => piece.text ?? "").join("\n");
      return this.#emit("tool_result", { id, text, failed: status === "failed" || !!item.error });
    }
    // The sandbox refuses a change to a file; it goes on with ours.
    if (type === "fileChange" && (!over || status === "failed" || status === "declined")) return;
    this.#refuse(item.tool ? `${item.server ?? "a tool"}: ${item.tool}` : (type ?? "a tool without a name"));
  }

  #refuse(what) {
    const turn = this.#turn;
    this.stop();
    if (turn) this.#emit("error", { code: "not-allowed", message: `Codex used something it wasn't given (${what}), so it was stopped.`, text: turn.text });
  }

  #say(text) {
    const turn = this.#turn;
    // Words after a tool call are a paragraph of their own.
    if (turn.parted) this.#add("\n\n");
    turn.parted = false;
    this.#add(text);
  }

  #add(text) {
    this.#turn.text += text;
    this.#emit("text", { text });
  }

  #limits(said) {
    const full = [said?.primary, said?.secondary].filter((each) => each?.usedPercent >= 100 && each.resetsAt).map(({ resetsAt }) => resetsAt * 1000);
    this.#resetsAt = full.length ? Math.max(...full) : null;
  }

  #completed({ status, error }) {
    const turn = this.#turn;
    if (!turn) return;
    if (status === "failed" && !turn.canceled) this.#fail(error ?? {});
    else this.#done(turn.canceled || status === "interrupted");
  }

  #done(stopped) {
    const { text } = this.#turn;
    this.#turn = null;
    this.#emit("done", { text, session: this.#session, usage: null, stopped });
  }

  #fail(info) {
    const turn = this.#turn;
    this.#turn = null;
    if (!this.#ready) this.#failed = info;
    if (turn) this.#emit("error", { ...this.#failure(info), text: turn.text });
    // One that couldn't begin is of no use to the next message.
    if (turn && !this.#ready) this.stop();
  }

  #exited({ code, stderr = "" }) {
    this.#process = null;
    this.#ready = false;
    this.#waiting.clear();
    const turn = this.#turn;
    this.#turn = null;
    if (!turn) return;
    if (turn.canceled) return this.#emit("done", { text: turn.text, session: this.#session, usage: null, stopped: true });
    const failure = this.#failure({ message: stderr });
    if (failure.code === "failed") Object.assign(failure, { code: "exited", message: `Codex stopped before it finished (exit code ${code}).${stderr ? `\n${stderr.trim()}` : ""}` });
    this.#emit("error", { ...failure, text: turn.text });
  }

  // Said even between answers: the chat has to begin a new session.
  #sessionGone() {
    this.stop();
    this.#session = null;
    this.#emit("error", { code: "session-gone", message: "Codex no longer has this conversation.", text: "" });
  }

  #failure({ message = "", codexErrorInfo: kind }) {
    const said = message ?? "";
    if (kind === "unauthorized" || /not logged in|codex login|401 unauthorized|refresh token/i.test(said)) return { code: "auth", message: "Codex isn't signed in." };
    if (kind === "usageLimitExceeded" || kind === "rateLimitExceeded" || /usage limit/i.test(said)) return { code: "limit", message: "You've reached your Codex limit.", resetsAt: this.#resetsAt };
    return { code: "failed", message: said.trim() || "Codex couldn't answer." };
  }

  #emit(type, detail) {
    this.#options.emit({ type, ...detail });
  }
}

const isSessionGone = (text) => /no rollout found|thread not found|not found|no such/i.test(text ?? "");
