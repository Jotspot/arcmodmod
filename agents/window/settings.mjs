// The mod's switches (preferences.json), read each time so a change counts at once.

const ALL = "agents.";

export function isOn(name, usual = true) {
  return Services.prefs.getBoolPref(ALL + name, usual);
}

/** Runs when a setting whose name begins so changes. Returns what ends it. */
export function onSetting(name, run) {
  const changed = () => run();
  Services.prefs.addObserver(ALL + name, changed);
  return () => Services.prefs.removeObserver(ALL + name, changed);
}
