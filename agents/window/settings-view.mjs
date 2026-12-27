// The agents' settings, in a window of their own (arcmod-agents://app/settings).

const ALL = "agents.";
const SETTINGS = [
  ["Looks", [
    { name: "look", words: "The chat is", usual: "auto", options: [["auto", "Light or dark, as the Mac is"], ["light", "Always light"], ["dark", "Always dark"]] },
  ]],
  ["Who answers", [
    { name: "provider", words: "New messages go to", usual: "claude", options: [["claude", "Claude"], ["codex", "Codex"], ["agy", "Gemini (Antigravity)"]] },
    { name: "effort", words: "How hard Claude thinks", usual: "default", options: [["default", "Default"], ["low", "Low: fastest"], ["medium", "Medium"], ["high", "High"], ["xhigh", "Extra high"], ["max", "Max"]] },
    { name: "codex.effort", words: "How hard Codex thinks", usual: "low", options: [["low", "Low: fastest"], ["medium", "Medium"], ["high", "High"], ["xhigh", "Extra high"]] },
    { name: "usage", words: "Show how much of your Claude limit is used" },
  ]],
  ["Chats and tasks", [
    { name: "mode", words: "Before a task submits, sends, buys or deletes", usual: "auto", options: [["auto", "Just do it"], ["ask", "Ask me first"]] },
    { name: "tasks.auto", words: "Chats start a task by themselves when you ask for something to be done" },
    { name: "page-along", words: "The page in front goes along with each message" },
    { name: "tab-picker", words: "Typing @ in a message lists your tabs, to add some" },
    { name: "names", words: "A small model names chats (your first message and the page’s title go to Claude, or to Codex if you chose it)" },
    { name: "steps.open", words: "Steps in the chat begin opened", usual: false },
    { name: "done", words: "When a task is done, offer to close its tabs and the chat (⌘↩)" },
    { name: "notify", words: "Tell me when a task is done or needs me while ArcMod isn’t in front" },
  ]],
  ["While an agent works", [
    { name: "show.faces", words: "Its face is on the tabs it works in, in the sidebar" },
    { name: "show.folders", words: "The tabs a task opens are in a folder of their own, among your Today tabs" },
    { name: "show.pointer", words: "Its face glides to what it clicks" },
    { name: "show.bar", words: "A bar at the foot of the page says what it does (it still comes when it needs you)" },
  ]],
  ["Around Arc", [
    { name: "gmail-button", words: "“Handle with Claude” beside Reply in Gmail", usual: false },
    { name: "assign", words: "⌘↩ in the Command Bar starts a task, with its chat beside the page" },
    { name: "shift-escape", words: "⇧Esc opens and closes the chat" },
  ]],
];

export function settingsView(document) {
  const make = (tag, className, text) => {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  };
  const view = make("div", "za-root za-settings");
  const body = make("div", "za-settings-body");
  for (const [title, rows] of SETTINGS) {
    body.append(make("h2", "", title));
    for (const { name, words, usual = true, options } of rows) {
      const row = make("label", "za-setting");
      let control;
      if (options) {
        control = make("select");
        control.append(...options.map(([value, said]) => Object.assign(make("option", "", said), { value })));
        control.value = Services.prefs.getStringPref(ALL + name, usual);
        control.addEventListener("change", () => Services.prefs.setStringPref(ALL + name, control.value));
      } else {
        control = make("input");
        control.type = "checkbox";
        control.checked = Services.prefs.getBoolPref(ALL + name, usual);
        control.addEventListener("change", () => Services.prefs.setBoolPref(ALL + name, control.checked));
      }
      row.append(make("span", "", words), control);
      body.append(row);
    }
  }
  view.append(body);
  return view;
}
