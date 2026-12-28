import { expect, test } from "bun:test";
import { patches } from "./patch-local-mode";

// Upstream's patches and ours share the empty end of __TEXT, and either side can take a place the other has already.
test("no two patches change the same bytes", () => {
  const places = patches.map(({ address, replacement }) => ({ start: address, end: address + BigInt(replacement.length) })).toSorted((a, b) => (a.start < b.start ? -1 : 1));
  const clashes = places.slice(1).filter(({ start }, i) => start < places[i]!.end).map(({ start }) => start.toString(16));
  expect(clashes).toEqual([]);
});
