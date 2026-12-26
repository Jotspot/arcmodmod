// Our MCP server. A CLI starts a relay (providers/claude.mjs, RELAY) that joins
// it to a socket of ArcMod's on 127.0.0.1. ArcMod itself closes a connection
// that doesn't begin with a live token, so what is heard here is one message a
// line from a CLI of ours.

import { call, on } from "./native.mjs";

const VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];

export class Listener {
  /** token → { tools, call } */
  #open = new Map();

  constructor(log) {
    on("relay", ({ token, connection, line }) => {
      const entry = this.#open.get(token);
      if (!entry) return;
      this.#hear(entry, connection, line).catch((err) => log.warn("a relay's message wasn't answered", err));
    });
  }

  /**
   * Lets one relay in. `call(name, args)` resolves to an MCP tool result.
   * @returns {Promise<{ port: number, token: string, close: Function }>}
   */
  async open(entry) {
    const { port, token } = await call("relay.open");
    this.#open.set(token, entry);
    return {
      port,
      token,
      close: () => {
        this.#open.delete(token);
        call("relay.close", { token }).catch(() => {});
      },
    };
  }

  close() {
    for (const token of this.#open.keys()) call("relay.close", { token }).catch(() => {});
    this.#open.clear();
  }

  async #hear({ tools, call: run }, connection, line) {
    let message;
    try {
      message = JSON.parse(line);
    } catch {
      return;
    }
    const { id, method, params = {} } = message;
    if (id === undefined || id === null) return; // a notification
    const answer = (body) => call("relay.send", { connection, line: JSON.stringify({ jsonrpc: "2.0", id, ...body }) });
    switch (method) {
      case "initialize":
        return answer({ result: { protocolVersion: VERSIONS.includes(params.protocolVersion) ? params.protocolVersion : VERSIONS[0], capabilities: { tools: {} }, serverInfo: { name: "arcmod", version: "1.0.0" } } });
      case "ping":
        return answer({ result: {} });
      case "tools/list":
        return answer({ result: { tools } });
      case "tools/call":
        return answer({ result: await run(String(params.name), params.arguments ?? {}) });
      default:
        return answer({ error: { code: -32601, message: `There is no method ${String(method).slice(0, 60)}.` } });
    }
  }
}
