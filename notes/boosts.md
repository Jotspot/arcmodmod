# Boosts

Arc keeps Boosts on its makers' servers, under an account. ArcMod keeps them on this Mac: `~/Library/Application Support/ArcMod/ArcMod Boosts/Boosts.json`.

- `boosts-v2-enabled` turns them on (`Launch.m`). The + menu then has a place for Boost beside the one for Note (0x1003b380c).
- Arc has two stores: `BoostsStorageFirebaseImpl` and `BoostsStorageMemoryImpl`, which forgets everything on quitting. The patches in
  `tools/boosts-bridge.ts` pick the second, fill it from the file when it's made, and save it after each change (`mods/local/Boosts.m`).
- `mods/local/BoostStore.swift` reads and writes the store's own dictionaries, which only Swift can. It knows where they are in the object, for
  Arc 1.168.0. It's the only Swift in the dylib (`tools/swift-object.ts`).
- `BoostsClientImpl` lists nothing until it has a user's ID. It gets the word `arcmod-local`, in that client alone. No session, account or token is made,
  and Arc's getters for them still say there's none.
- A damaged file is put aside as `Boosts (damaged, <date>).json`, the user is told, and a new one is started. One that can't be opened, or that a later
  ArcMod wrote, is left as it is: nothing is saved over it, and the user is told that too, as when a save fails (`Tell` in `Boosts.m`).
- Sharing a Boost and the Boost Gallery still need the servers, and stay off.

Test: `bun test ./tools/boosts-bridge.test.ts`.
