// Move a browser that Arc's own "Import from Another Browser" doesn't know into the everyday ArcMod: Yab's spaces, folders,
// pinned and open tabs, and the bookmarks of Dia, Helium and Zen, each as new spaces after ArcMod's own, plus their history.
//   bun tools/import-arc-data.ts --from yab|dia|helium|zen [--check] [--wait | --quit-arcmod] [--json]
//   bun tools/import-arc-data.ts --list --json     the ones on this Mac
// Passwords and cookies stay behind: each browser locks them with a Keychain key of its own, and this doesn't ask for those.
// The other browser is only read, from copies, and can stay open. ArcMod has to be closed. Nothing of ArcMod's is replaced: spaces
// and pages it already has are skipped, so importing twice adds nothing twice.
import { Database } from "bun:sqlite";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

export interface Node { readonly title: string; readonly url?: string; readonly children?: readonly Node[] }
export interface Space { readonly id: string; readonly title: string; readonly pinned: readonly Node[]; readonly open: readonly Node[] }
export interface Page { readonly url: string; readonly title: string; readonly visits: number; readonly last: number } // microseconds since 1601, as Chromium counts
export interface Found { readonly spaces: readonly Space[]; readonly pages: readonly Page[] }
export interface Browser { readonly id: string; readonly name: string; readonly exists: (support: string) => boolean; readonly read: (support: string) => Found }

type Json = { readonly [key: string]: unknown };
const isRecord = (value: unknown): value is Json => typeof value === "object" && value !== null && !Array.isArray(value);
const list = (value: unknown): readonly unknown[] => (Array.isArray(value) ? value : []);
const text = (value: unknown): string => (typeof value === "string" ? value : "");
const isWeb = (url: string): boolean => /^https?:\/\/./i.test(url);
const EPOCH_1601 = 11_644_473_600; // seconds before 1970

// The same thing gets the same ID every time, which is how a second import knows it.
export const stableId = (...parts: readonly string[]): string => {
  const hex = createHash("sha256").update(["arcmod-import", ...parts].join("\0")).digest("hex").toUpperCase();
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-A${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
};

const readJson = (path: string): unknown => {
  try { return JSON.parse(readFileSync(path, "utf8")); } catch { return undefined; }
};

// A browser that's open keeps its databases locked, and opening one can tidy up files beside it. So: a copy.
const query = (path: string, sql: string): readonly Json[] => {
  if (!existsSync(path)) return [];
  const scratch = mkdtempSync(join(tmpdir(), "arcmod-read-"));
  try {
    const copy = join(scratch, "copy");
    for (const suffix of ["", "-wal", "-journal"]) if (existsSync(path + suffix)) copyFileSync(path + suffix, copy + suffix);
    const database = new Database(copy);
    try {
      return database.query(sql).all().filter(isRecord);
    } finally {
      database.close();
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
};

// The same page from several profiles counts once.
const joined = (pages: readonly Page[]): readonly Page[] => {
  const known = new Map<string, Page>();
  for (const page of pages) {
    if (!isWeb(page.url) || !(page.last > 0)) continue;
    const other = known.get(page.url);
    const latest = other === undefined || page.last > other.last ? page : other;
    known.set(page.url, { ...latest, visits: page.visits + (other?.visits ?? 0) });
  }
  return [...known.values()];
};

const hasTabs = (nodes: readonly Node[]): boolean => nodes.some((node) => node.url !== undefined || hasTabs(node.children ?? []));

// Yab: spaces.json, and a session-<space>.json with that space's tabs. A tab that's kept or has a pin stays in the sidebar.
const readYab = (support: string): Found => {
  const folder = join(support, "Yab");
  const spaces = list(readJson(join(folder, "spaces.json"))).filter(isRecord).map((space): Space => {
    const id = text(space["id"]);
    const session = readJson(join(folder, `session-${id}.json`));
    const pinned: Node[] = [];
    const open: Node[] = [];
    const folders = new Map<string, Node[]>();
    for (const tab of list(isRecord(session) ? session["tabs"] : undefined).filter(isRecord)) {
      const inFolder = text(tab["folder"]);
      const stays = tab["kept"] === true || text(tab["pin"]) !== "" || inFolder !== "";
      const url = (stays && text(tab["home"])) || text(tab["url"]);
      if (!isWeb(url)) continue;
      const node: Node = { title: text(tab["name"]) || (stays && text(tab["homeTitle"])) || text(tab["title"]) || url, url };
      if (inFolder === "") (stays ? pinned : open).push(node);
      else {
        const known = folders.get(inFolder);
        if (known) known.push(node);
        else {
          const children = [node];
          folders.set(inFolder, children);
          pinned.push({ title: text(tab["folderName"]) || "Folder", children });
        }
      }
    }
    return { id: stableId("yab", id), title: text(space["name"]) || "Yab", pinned, open };
  });
  const pages = readdirSync(folder).filter((name) => /^history(-[0-9A-F-]+)?\.json$/.test(name)).flatMap((name) => list(readJson(join(folder, name)))).filter(isRecord).map((page): Page => {
    // Swift counts seconds from 2001 unless it's told otherwise.
    const last = Number(page["last"]);
    const seconds = last > 1_200_000_000 ? last : last + 978_307_200;
    return { url: text(page["url"]), title: text(page["title"]), visits: Math.max(1, Number(page["count"]) || 1), last: last > 0 ? Math.round((seconds + EPOCH_1601) * 1e6) : 0 };
  });
  return { spaces, pages };
};

const chromiumNodes = (value: unknown): readonly Node[] => list(value).filter(isRecord).flatMap((node): readonly Node[] => {
  if (node["type"] === "folder") return [{ title: text(node["name"]) || "Folder", children: chromiumNodes(node["children"]) }];
  const url = text(node["url"]);
  return isWeb(url) ? [{ title: text(node["name"]) || url, url }] : [];
});

const chromium = (id: string, name: string, path: string): Browser => ({
  id, name,
  exists: (support) => existsSync(join(support, path, "Default/Preferences")),
  read: (support) => {
    const data = join(support, path);
    const profiles = readdirSync(data).filter((entry) => /^(Default|Profile \d+)$/.test(entry));
    const pinned = profiles.flatMap((profile) => {
      const bookmarks = readJson(join(data, profile, "Bookmarks"));
      const roots = isRecord(bookmarks) && isRecord(bookmarks["roots"]) ? bookmarks["roots"] : {};
      return ["bookmark_bar", "other", "synced"].flatMap((root) => { const node = roots[root]; return isRecord(node) ? chromiumNodes(node["children"]) : []; });
    });
    const pages = profiles.flatMap((profile) => query(join(data, profile, "History"), "SELECT url, title, visit_count AS visits, last_visit_time AS last FROM urls WHERE hidden = 0"))
      .map((row): Page => ({ url: text(row["url"]), title: text(row["title"]), visits: Math.max(1, Number(row["visits"])), last: Number(row["last"]) }));
    return { spaces: [{ id: stableId(id, "bookmarks"), title: name, pinned, open: [] }], pages };
  },
});

// Zen is Firefox underneath: bookmarks and history are in places.sqlite, of the profile that was used last.
const zenPlaces = (support: string): string | undefined => {
  const profiles = join(support, "zen/Profiles");
  if (!existsSync(profiles)) return undefined;
  return readdirSync(profiles).map((name) => join(profiles, name, "places.sqlite")).filter((path) => existsSync(path))
    .toSorted((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0];
};
const readZen = (support: string): Found => {
  const places = zenPlaces(support);
  if (places === undefined) return { spaces: [], pages: [] };
  const rows = query(places, "SELECT b.id, b.type, b.parent, b.title, b.guid, p.url, p.title AS page FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id = b.fk ORDER BY b.position");
  const under = (parent: unknown): readonly Node[] => rows.filter((row) => row["parent"] === parent && row["id"] !== parent).flatMap((row): readonly Node[] => {
    if (row["type"] === 2) return [{ title: text(row["title"]) || "Folder", children: under(row["id"]) }];
    const url = text(row["url"]);
    return isWeb(url) ? [{ title: text(row["title"]) || text(row["page"]) || url, url }] : [];
  });
  const pinned = ["toolbar_____", "menu________", "unfiled_____", "mobile______"].flatMap((guid) => rows.filter((row) => row["guid"] === guid).flatMap((row) => under(row["id"])));
  const pages = query(places, "SELECT url, title, visit_count AS visits, last_visit_date AS last FROM moz_places WHERE hidden = 0 AND last_visit_date IS NOT NULL")
    .map((row): Page => ({ url: text(row["url"]), title: text(row["title"]), visits: Math.max(1, Number(row["visits"])), last: Number(row["last"]) + EPOCH_1601 * 1e6 }));
  return { spaces: [{ id: stableId("zen", "bookmarks"), title: "Zen", pinned, open: [] }], pages };
};

export const browsers: readonly Browser[] = [
  { id: "yab", name: "Yab", exists: (support) => existsSync(join(support, "Yab/spaces.json")), read: readYab },
  chromium("dia", "Dia", "Dia/User Data"),
  chromium("helium", "Helium", "net.imput.helium"),
  { id: "zen", name: "Zen", exists: (support) => zenPlaces(support) !== undefined, read: readZen },
];

export const readBrowser = (browser: Browser, support: string): Found => {
  const { spaces, pages } = browser.read(support);
  return { spaces: spaces.filter(({ pinned, open }) => hasTabs(pinned) || hasTabs(open)), pages: joined(pages) };
};

// Adds the pages a history database doesn't have, each with the time it was last open.
export const addPages = (path: string, pages: readonly Page[]): number => {
  const database = new Database(path, { readwrite: true });
  try {
    const known = database.query("SELECT 1 FROM urls WHERE url = ?");
    const page = database.query("INSERT INTO urls (url, title, visit_count, typed_count, last_visit_time, hidden) VALUES (?, ?, ?, 0, ?, 0)");
    // 0x30000000: a link that is the whole of its redirect chain, or history leaves the visit out.
    const visit = database.query("INSERT INTO visits (url, visit_time, from_visit, transition, segment_id, visit_duration) VALUES (?, ?, 0, 805306368, 0, 0)");
    return database.transaction((): number => {
      const added = pages.filter(({ url }) => known.get(url) === null);
      for (const { url, title, visits, last } of added) visit.run(page.run(url, title, visits, last).lastInsertRowid, last);
      return added.length;
    })();
  } finally {
    database.close();
  }
};

// Puts a changed copy of ArcMod's history in the staging folder, and returns the files to swap in.
export const stageHistory = (target: string, staging: string, pages: readonly Page[]): { readonly entries: readonly string[]; readonly added: number } => {
  const suffixes = ["", "-journal", "-wal", "-shm"].filter((suffix) => existsSync(target + suffix));
  if (!suffixes.includes("") || pages.length === 0) return { entries: [], added: 0 };
  for (const suffix of suffixes) copyFileSync(target + suffix, staging + suffix);
  const added = addPages(staging, pages);
  // What ArcMod had beside its database belongs to the old one.
  for (const suffix of suffixes) if (!existsSync(staging + suffix)) writeFileSync(staging + suffix, "", { mode: 0o600 });
  return { entries: suffixes, added };
};
