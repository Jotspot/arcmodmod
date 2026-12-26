// How much of the user's Claude plan is used, in words. It comes from the
// adapter's `usage` event and is kept as text: { session, week }, each
// { used: 0 to 1, resetsAt }.

const NAMES = { session: "5-hour limit", week: "Weekly limit" };
/** From here on it is shown without being asked for. */
const NEAR = 0.8;
const DAY = 24 * 60 * 60 * 1000;

// What is past its reset says nothing any more.
function read(text, now) {
  let windows;
  try {
    windows = JSON.parse(text);
  } catch {
    return [];
  }
  return Object.entries(NAMES).map(([key, name]) => ({ name, ...windows?.[key] })).filter(({ used, resetsAt }) => Number.isFinite(used) && resetsAt > now);
}

// Rounded down, so that 100% means it.
const percent = (used) => `${Math.floor(used * 100 + 1e-6)}%`;

/** ["5-hour limit: 13% used, resets at 4:30 PM", …] */
export function limitWords(text, now = Date.now()) {
  return read(text, now).map(({ name, used, resetsAt }) => {
    const time = new Date(resetsAt).toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" });
    const day = resetsAt - now < DAY ? "" : `${new Date(resetsAt).toLocaleDateString(undefined, { weekday: "long" })} `;
    return `${name}: ${percent(used)} used, resets ${day}at ${time}`;
  });
}

/** The fullest one's share once it is nearly used up, or "". */
export function mostUsed(text, now = Date.now()) {
  const most = Math.max(0, ...read(text, now).map(({ used }) => used));
  return most >= NEAR ? percent(most) : "";
}
