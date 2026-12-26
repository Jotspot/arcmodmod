// Google Docs, Sheets and Slides draw their text as a picture, so there is
// little on the page to read. Google's own plain-text export of the file has
// all of it: the same thing File → Download gives, with the tab's own sign-in.

const KINDS = {
  document: { path: "/export", format: "txt", what: "the whole document" },
  spreadsheets: { path: "/export", format: "csv", what: "the sheet that is open, as CSV; other sheets of the file aren't included" },
  presentation: { path: "/export/txt", what: "the text of all slides" },
};
const ADDRESS = /^\/((?:a\/[\w.-]+\/)?(document|spreadsheets|presentation)\/(?:u\/\d+\/)?d\/([\w-]{20,}))(?:\/|$)/;

/** Where the text of the file at `address` is: { url, what }, or null. */
export function exportOf(address) {
  const at = URL.parse(address);
  const match = at?.protocol === "https:" && at.hostname === "docs.google.com" ? at.pathname.match(ADDRESS) : null;
  if (!match) return null;
  const { path, format, what } = KINDS[match[2]];
  const url = new URL(`https://docs.google.com/${match[1]}${path}`);
  if (format) url.searchParams.set("format", format);
  if (match[2] === "spreadsheets") {
    const sheet = (at.hash.match(/gid=(\d+)/) ?? at.search.match(/gid=(\d+)/))?.[1];
    if (sheet) url.searchParams.set("gid", sheet);
  }
  const key = at.searchParams.get("resourcekey");
  if (key) url.searchParams.set("resourcekey", key);
  return { url: url.href, what };
}
