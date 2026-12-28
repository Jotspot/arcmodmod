// What each provider's chats run on until something else is chosen (`usual`),
// and what can be chosen before its CLI has said what it has.
export const MODELS = {
  claude: { usual: "sonnet", models: [{ id: "sonnet", name: "Sonnet" }, { id: "haiku", name: "Haiku" }, { id: "opus", name: "Opus" }] },
  codex: { usual: "gpt-6.1-terra", models: [{ id: "gpt-6.1-terra", name: "GPT-6.1 Terra" }, { id: "gpt-6-luna", name: "GPT-6 Luna" }, { id: "gpt-6.1-sol", name: "GPT-6.1 Sol" }] },
  agy: { usual: "gemini-helium-low", models: [{ id: "gemini-helium-low", name: "Gemini Helium Low" }] },
};

const kept = (name) => Services.prefs.getStringPref(`agents.${name}`, "").trim();

/** Whether a provider is on in Settings → Max. Agents.m keeps `provider.off`. */
export const isOffered = (provider) => !kept("provider.off").split(",").includes(provider);

/** The one chosen here, or "" while Settings → Max's order decides. One that's off there doesn't count. */
export function chosenProvider() {
  const chosen = kept("provider");
  return Object.hasOwn(MODELS, chosen) && isOffered(chosen) ? chosen : "";
}

/** Who answers: the one chosen, or the first in Max's order that's on and on this Mac. */
export const answering = () => chosenProvider() || kept("provider.usual") || "claude";
