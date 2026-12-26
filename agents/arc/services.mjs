// The settings, under the name the modules from Zen Agents know them by. They
// are kept by ArcMod and read once at the start.

import { tell } from "./native.mjs";

// In older versions of the system's WebKit.
URL.parse ??= (address, base) => {
  try {
    return new URL(address, base);
  } catch {
    return null;
  }
};
Promise.withResolvers ??= () => {
  const all = {};
  all.promise = new Promise((resolve, reject) => Object.assign(all, { resolve, reject }));
  return all;
};

let kept = {};
const watchers = new Set();

export function loadSettings(saved) {
  kept = { ...saved };
}

/** Another of ArcMod's windows changed one; it is kept already. */
export function changeSetting(name, value) {
  if (kept[name] === value) return;
  kept[name] = value;
  for (const { prefix, run } of [...watchers]) if (name.startsWith(prefix)) run();
}

const read = (type) => (name, usual) => (typeof kept[name] === type ? kept[name] : usual);
function write(name, value) {
  if (kept[name] === value) return;
  tell("setting", { name, value });
  changeSetting(name, value);
}

globalThis.Services = {
  prefs: {
    getStringPref: read("string"),
    getBoolPref: read("boolean"),
    getIntPref: read("number"),
    setStringPref: write,
    setBoolPref: write,
    setIntPref: write,
    addObserver: (prefix, run) => watchers.add({ prefix, run }),
    removeObserver(prefix, run) {
      for (const each of watchers) if (each.prefix === prefix && each.run === run) watchers.delete(each);
    },
  },
};
