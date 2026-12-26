// The agents: chats about the page in front and tasks in tabs of their own.
// Brought over from Zen Agents. All of it runs in one web view of ArcMod's,
// which can load nothing from the web.

import "./arc/services.mjs";
import { changeSetting, loadSettings } from "./arc/services.mjs";
import { begin, call, log, on, tell } from "./arc/native.mjs";
import { AgentHost } from "./host/agent-host.mjs";
import { Desk } from "./window/desk.mjs";
import { Mail } from "./window/mail.mjs";
import { Pages, handleOf, setPageScript } from "./window/pages.mjs";
import { Quick } from "./window/quick.mjs";
import { isOn, onSetting } from "./window/settings.mjs";
import { settingsView } from "./window/settings-view.mjs";
import { Sidebar } from "./window/sidebar.mjs";
import { Stage } from "./window/stage.mjs";
import { tabs } from "./window/tabs.mjs";
import { ArcUI } from "./window/ui.mjs";

async function start() {
  const { settings, pageScript, pages: now, accent } = await begin();
  loadSettings(settings);
  // Changed in the settings' own window (settings.mjs).
  on("setting", ({ name, value }) => changeSetting(name, value));
  setPageScript(pageScript);
  tabs.take(now);

  const host = new AgentHost();
  await host.start();
  const ui = new ArcUI();
  globalThis.arcmodEvent("theme", { accent });
  const pages = new Pages();
  let quick = null;
  let mailLook = () => {};
  const showChat = (id) => (sidebar.isOpen ? sidebar.take(id) : quick.open(id));
  const stage = new Stage({
    host, ui, showChat,
    isChatShown: (id) => sidebar.isShowing(id),
    isCardShown: (id) => !!quick?.isShowing(id),
    onFinished: (id) => {
      if (sidebar.isShowing(id)) sidebar.toggle();
      if (quick.isShowing(id)) quick.close();
    },
  });
  // Its tabs show the task's own chat beside them.
  const desk = (id) => new Desk({ onTab: (tab) => ui.setChatOf(tab, id), show: stage.troupe(id) });
  const sidebar = new Sidebar({ host, ui, pages, desk, tabsOf: (id) => stage.tabsOf(id) });
  quick = new Quick({
    host, ui, pages, desk,
    onShown: () => {
      stage.redraw();
      mailLook();
    },
    toChat: (id, draft) => sidebar.take(id, draft),
  });

  ui.openSettings = () => tell("settings");

  const failed = (err) => log.error("a task didn't begin", err);
  const mail = new Mail({
    host,
    ui,
    isBusy: (tab) => stage.isOver(tab) || quick.isOpen,
    start: async (tab, { text, task }, provider) => {
      const page = handleOf(tab);
      if (!page) return;
      const id = await host.send(null, text, { page, task, provider, desk, careful: true }).catch(failed);
      if (!id) return;
      ui.setChatOf(tab, id);
      if (ui.tab === tab) sidebar.take(id);
      mail.look();
    },
  });
  mailLook = () => mail.look();

  // ⌘J: once for the box, again for the chat, and a third time to close it.
  on("ask", () => {
    if (quick.isOpen) quick.expand();
    else if (sidebar.isOpen) sidebar.toggle();
    else quick.open();
  });
  on("chat", () => (quick.isOpen ? quick.expand() : sidebar.toggle()));
  // ⌘↩ in the Command Bar: what is typed is done as a task, in tabs of its own, with its chat beside the page.
  on("assign", async ({ text }) => {
    const id = await host.send(null, text, { task: true, desk }).catch(failed);
    if (id) sidebar.take(id);
  });
  const escape = () => tell("keys", { escape: isOn("shift-escape"), assign: isOn("assign") });
  onSetting("shift-escape", escape);
  onSetting("assign", escape);
  escape();
  tell("ready");
}

// The settings' window has the same page, and nothing of the rest in it.
async function showSettings() {
  loadSettings(await call("settings.begin"));
  const show = () => document.body.replaceChildren(settingsView(document));
  on("setting", ({ name, value }) => {
    changeSetting(name, value);
    show();
  });
  show();
}

(location.pathname === "/settings" ? showSettings() : start()).catch((err) => {
  log.error("the agents didn't start", err);
  tell("failed", { text: err.message });
});
