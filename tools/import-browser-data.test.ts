import { Database } from "bun:sqlite";
import { afterAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { addSpaces } from "./arc-sidebar";
import { browsers, readBrowser, stableId } from "./import-browser-data";

// A whole made-up home folder, so the real importer runs and never sees yours.
const home = mkdtempSync(join(tmpdir(), "arcmod-browsers-"));
afterAll(() => rmSync(home, { recursive: true, force: true }));
const support = join(home, "Library/Application Support");
const put = (path: string, value: unknown): void => {
  mkdirSync(dirname(join(support, path)), { recursive: true });
  writeFileSync(join(support, path), typeof value === "string" ? value : JSON.stringify(value));
};
const history = (path: string, ...rows: readonly (readonly [string, string, number, number])[]): void => {
  mkdirSync(dirname(join(support, path)), { recursive: true });
  const database = new Database(join(support, path));
  database.run("CREATE TABLE urls(id INTEGER PRIMARY KEY AUTOINCREMENT,url LONGVARCHAR,title LONGVARCHAR,visit_count INTEGER DEFAULT 0 NOT NULL,typed_count INTEGER DEFAULT 0 NOT NULL,last_visit_time INTEGER NOT NULL,hidden INTEGER DEFAULT 0 NOT NULL)");
  database.run("CREATE TABLE visits(id INTEGER PRIMARY KEY AUTOINCREMENT,url INTEGER NOT NULL,visit_time INTEGER NOT NULL,from_visit INTEGER,transition INTEGER DEFAULT 0 NOT NULL,segment_id INTEGER,visit_duration INTEGER DEFAULT 0 NOT NULL)");
  for (const row of rows) database.run("INSERT INTO urls (url, title, visit_count, last_visit_time) VALUES (?, ?, ?, ?)", [...row]);
  database.close();
};
const container = (id: string, childrenIds: readonly string[]) => ({ id, parentID: null, childrenIds, originatingDevice: "mac", data: { itemContainer: { containerType: { spaceItems: { _0: "own" } } } } });
const own = {
  version: 1, sidebarSyncState: "local",
  sidebar: { containers: [{ global: {} }, {
    spaces: ["own", { id: "own", title: "Mine", customInfo: { iconType: { icon: "star" } }, profile: { default: true }, containerIDs: ["pinned", "p", "unpinned", "u"] }],
    items: ["p", container("p", ["t"]), "t", { id: "t", childrenIds: [], data: { tab: {} } }, "u", container("u", [])],
    topAppsContainerIDs: [],
  }] },
};

put("ArcMod/StorableSidebar.json", own);
history("ArcMod/User Data/Default/History", ["https://known.com/", "Known", 4, 5]);
put("Yab/spaces.json", [{ id: "S1", name: "Work" }, { id: "S2", name: "Empty" }]);
put("Yab/session-S1.json", { tabs: [
  { url: "https://a.com/now", home: "https://a.com/", homeTitle: "A", title: "Now", pin: "A" },
  { url: "https://b.com/", title: "B", kept: true, folder: "f", folderName: "Reading" }, { url: "https://c.com/", title: "C", name: "See", folder: "f", folderName: "Reading" },
  { url: "https://d.com/", title: "D" }, { url: "yab://settings", title: "Settings", kept: true },
] });
put("Yab/history.json", [{ url: "https://a.com/", title: "A", count: 3, last: 800000000 }, { url: "https://known.com/", title: "Other", count: 1, last: 800000000 }, { url: "file:///x", title: "x", count: 1, last: 800000000 }]);
put("Yab/history-AB-12.json", [{ url: "https://a.com/", title: "A later", count: 2, last: 800000001 }]);
put("Dia/User Data/Default/Preferences", {});
put("Dia/User Data/Default/Bookmarks", { roots: { bookmark_bar: { children: [{ type: "url", name: "One", url: "https://one.com/" }, { type: "folder", name: "Deep", children: [{ type: "folder", name: "Deeper", children: [{ type: "url", name: "Two", url: "https://two.com/" }] }] }] } } });
history("Dia/User Data/Default/History", ["https://one.com/", "One", 2, 13_300_000_000_000_000]);
mkdirSync(join(support, "zen/Profiles/x.Default"), { recursive: true });
const places = new Database(join(support, "zen/Profiles/x.Default/places.sqlite"));
places.run("CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url, title, visit_count, hidden, last_visit_date)");
places.run("CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type, fk, parent, position, title, guid)");
places.run("INSERT INTO moz_places VALUES (1, 'https://zen.com/', 'Zen page', 2, 0, 1700000000000000), (2, 'https://never.com/', 'Never', 0, 0, NULL)");
places.run("INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 'root________'), (2, 2, NULL, 1, 0, 'toolbar', 'toolbar_____'), (3, 2, NULL, 2, 1, 'Folder', 'a'), (4, 1, 2, 3, 0, NULL, 'b'), (5, 1, 1, 2, 0, 'Named', 'c')");
places.close();

// Whoever runs this may have ArcMod open, which the importer rightly refuses to work under.
mkdirSync(join(home, "bin"));
writeFileSync(join(home, "bin/pgrep"), "#!/bin/sh\nexit ${ARCMOD_TEST_OPEN:-1}\n", { mode: 0o755 });

const read = (id: string) => readBrowser(browsers.find((browser) => browser.id === id)!, support);
const importer = (...args: readonly string[]) => importerWith({}, ...args);
const importerWith = (environment: Readonly<Record<string, string>>, ...args: readonly string[]) => {
  const result = Bun.spawnSync([process.execPath, join(import.meta.dir, "import-arc-data.ts"), ...args, "--json"], { env: { ...process.env, HOME: home, PATH: `${join(home, "bin")}:${process.env["PATH"] ?? ""}`, ...environment }, stdout: "pipe", stderr: "pipe" });
  return result.stdout.toString().trim().split("\n").map((line) => JSON.parse(line) as Record<string, unknown>);
};
const main = (document: unknown) => (document as typeof own).sidebar.containers[1] as unknown as { spaces: unknown[]; items: unknown[] };

describe("reading other browsers", () => {
  test("Yab: pins, folders and open tabs of each space that has any", () => {
    const { spaces, pages } = read("yab");
    expect(spaces).toHaveLength(1);
    expect(spaces[0]).toMatchObject({ title: "Work",
      pinned: [{ title: "A", url: "https://a.com/" }, { title: "Reading", children: [{ title: "B" }, { title: "See", url: "https://c.com/" }] }],
      open: [{ title: "D", url: "https://d.com/" }] });
    expect(pages).toHaveLength(2);
    expect(pages[0]).toEqual({ url: "https://a.com/", title: "A later", visits: 5, last: (800000001 + 978307200 + 11644473600) * 1e6 });
  });
  test("Dia: bookmarks in folders in folders, and history", () => {
    expect(read("dia")).toMatchObject({ spaces: [{ title: "Dia", pinned: [{ title: "One" }, { title: "Deep", children: [{ title: "Deeper", children: [{ url: "https://two.com/" }] }] }] }], pages: [{ url: "https://one.com/", visits: 2 }] });
  });
  test("Zen: bookmarks in their order, and only pages that were visited", () => {
    const { spaces, pages } = read("zen");
    expect(spaces[0]?.pinned).toEqual([{ title: "Named", url: "https://zen.com/" }, { title: "Folder", children: [{ title: "Never", url: "https://never.com/" }] }]);
    expect(pages).toEqual([{ url: "https://zen.com/", title: "Zen page", visits: 2, last: (1700000000 + 11644473600) * 1e6 }]);
  });
});

test("new spaces come after ArcMod's own, and every item is where its parent says", () => {
  const result = addSpaces(own, read("yab").spaces, 1, stableId);
  const { spaces, items } = main(result.document);
  expect(result).toMatchObject({ spaces: 1, folders: 1, tabs: 4 });
  expect(spaces.slice(0, 2)).toEqual(main(own).spaces);
  expect(spaces[3]).toMatchObject({ title: "Work", customInfo: { iconType: { icon: "star" } } });
  const byId = new Map(Array.from({ length: items.length / 2 }, (_, i) => [items[i * 2] as string, items[i * 2 + 1] as { id: string; parentID?: string | null; childrenIds: string[] }]));
  expect(byId.size).toBe(items.length / 2);
  for (const [id, item] of byId) {
    expect(item.id).toBe(id);
    for (const child of item.childrenIds) if (id !== "p") expect(byId.get(child)?.parentID).toBe(id);
  }
  expect(addSpaces(result.document, read("yab").spaces, 1, stableId)).toMatchObject({ spaces: 0, tabs: 0 });
});

test("the importer adds to ArcMod, keeps a copy, and adds nothing the second time", () => {
  expect(importer("--list")[0]).toMatchObject({ browsers: [{ id: "yab" }, { id: "dia" }, { id: "zen" }] });
  expect(importer("--from", "yab", "--check")).toEqual([{ event: "found", spaces: 1, folders: 1, tabs: 4, archived: 0, pages: 2 }]);
  expect(JSON.parse(readFileSync(join(support, "ArcMod/StorableSidebar.json"), "utf8"))).toEqual(own);
  expect(importerWith({ ARCMOD_TEST_OPEN: "0" }, "--from", "yab").at(-1)).toEqual({ event: "failed", message: "quit ArcMod first" });
  const done = importer("--from", "yab").at(-1)!;
  expect(done["event"]).toBe("done");
  expect(JSON.parse(readFileSync(join(String(done["backup"]), "StorableSidebar.json"), "utf8"))).toEqual(own);
  const saved = () => JSON.parse(readFileSync(join(support, "ArcMod/StorableSidebar.json"), "utf8")) as unknown;
  expect(main(saved()).spaces).toHaveLength(4);
  const rows = () => { const database = new Database(join(support, "ArcMod/User Data/Default/History")); const all = database.query("SELECT u.url, u.title, v.visit_time FROM urls u LEFT JOIN visits v ON v.url = u.id ORDER BY u.id").all(); database.close(); return all; };
  expect(rows()).toEqual([{ url: "https://known.com/", title: "Known", visit_time: null }, { url: "https://a.com/", title: "A later", visit_time: (800000001 + 978307200 + 11644473600) * 1e6 }]);
  const before = saved();
  expect(importer("--from", "yab").at(-1)).toMatchObject({ event: "done" });
  expect(saved()).toEqual(before);
  expect(rows()).toHaveLength(2);
  expect(importer("--from", "nope")[0]).toMatchObject({ event: "failed" });
});
