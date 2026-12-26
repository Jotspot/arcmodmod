// The agent's face: two eyes in a circle, which show what it is doing, and
// turn into a raised hand when it needs you. How each pose moves is in
// styles/agent.css. The drawing and its motion follow Yab's (Apache 2.0,
// Sources/Fast/AgentFace.swift and FaceLayer.swift), on the same 24-point grid.

const SVG = "http://www.w3.org/2000/svg";
const POINTS = 120;
// Our own: Yab's hand is an icon that its license doesn't cover.
const HAND =
  "M10.75 2.4A1.15 1.15 0 0 0 9.6 3.55V10.6A.35.35 0 0 1 8.9 10.6V5.15A1.15 1.15 0 0 0 6.6 5.15V13.4L4.9 11.5A1.3 1.3 0 0 0 2.9 13.2L6.3 18.6C7.6 20.7 9.5 21.8 12 21.8C15.6 21.8 17.9 19.3 17.9 15.8" +
  "V6.9A1.15 1.15 0 0 0 15.6 6.9V10.6A.35.35 0 0 1 14.9 10.6V4.55A1.15 1.15 0 0 0 12.6 4.55V10.6A.35.35 0 0 1 11.9 10.6V3.55A1.15 1.15 0 0 0 10.75 2.4Z";

// WebKit takes no shape from CSS ("d: path(…)"), so they are drawn and moved here.
const line = (points, open = false) => `M${points.map(([x, y]) => `${x.toFixed(2)} ${y.toFixed(2)}`).join("L")}${open ? "" : "Z"}`;
const EYES = {
  usual: [[[9.5, 9.75], [9.5, 12.25]], [[14.5, 12.25], [14.5, 9.75]]],
  drive: [[[8.4, 11.4], [10.6, 11.4]], [[15.6, 11.4], [13.4, 11.4]]],
  done: [[[7.5, 12.3], [10.7, 15.5]], [[10.7, 15.5], [16.8, 9]]],
};
const calm = matchMedia("(prefers-reduced-motion: reduce)");

/** A line that goes from one shape to another with as many points. */
class Shape {
  #path;
  #open;
  #now;
  #frame = 0;

  constructor(path, points, open = false) {
    this.#path = path;
    this.#open = open;
    this.#draw(points);
  }

  #draw(points) {
    this.#now = points;
    this.#path.setAttribute("d", line(points, this.#open));
  }

  to(points, time) {
    cancelAnimationFrame(this.#frame);
    if (points === this.#now) return;
    if (document.hidden || calm.matches || !this.#path.isConnected) return this.#draw(points);
    const from = this.#now;
    const began = performance.now();
    const step = () => {
      const part = Math.min(1, (performance.now() - began) / time);
      if (part === 1) return this.#draw(points);
      const eased = 1 - (1 - part) ** 3;
      this.#draw(points.map(([x, y], i) => [from[i][0] + (x - from[i][0]) * eased, from[i][1] + (y - from[i][1]) * eased]));
      this.#frame = requestAnimationFrame(step);
    };
    this.#frame = requestAnimationFrame(step);
  }
}

// Both start at the top and go left, so each point of the circle has a point
// of the hand to go to.
const CIRCLE = Array.from({ length: POINTS }, (_, i) => {
  const angle = -Math.PI / 2 - (i / POINTS) * 2 * Math.PI;
  return [12 + 9 * Math.cos(angle), 12 + 9 * Math.sin(angle)];
});
let hand = null;

function handOutline(document) {
  if (hand) return hand;
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("d", HAND);
  const length = path.getTotalLength();
  hand = Array.from({ length: POINTS }, (_, i) => {
    const { x, y } = path.getPointAtLength((length * i) / POINTS);
    return [x, y];
  });
  return hand;
}

const POSES = { snapshot: "read", screenshot: "read", scroll: "read", tabs_list: "read", click: "click", type: "type", press_key: "type", tab_open: "load", navigate: "load", wait_for: "load" };

/** The pose for what AgentHost.live gives. */
export const poseOf = ({ state, tool }) => ({ asking: "hand", driving: "drive", queued: "watch", writing: "type" })[state] ?? POSES[tool] ?? "think";

/**
 * Poses: watch, read, click, type, load, think, hand, drive, done, stuck.
 */
export class Face {
  #pose = null;
  #outline;
  #eyes;

  constructor(document) {
    const make = (name, className, parent, d) => {
      const element = document.createElementNS(SVG, name);
      element.setAttribute("class", className);
      if (d) element.setAttribute("d", d);
      parent?.append(element);
      return element;
    };
    this.element = make("svg", "za-face");
    this.element.setAttribute("viewBox", "0 0 24 24");
    this.element.setAttribute("aria-hidden", "true");
    const tilt = make("g", "za-face-tilt", this.element);
    const press = make("g", "za-face-press", tilt);
    this.#outline = new Shape(make("path", "za-face-outline", press), CIRCLE);
    const lids = make("g", "za-face-lids", make("g", "za-face-gaze", press));
    this.#eyes = ["left", "right"].map((side, i) => new Shape(make("path", `za-face-${side}`, lids), EYES.usual[i], true));
    make("path", "za-face-zee", tilt, "M16.6 2.6H20.6L16.6 6.6H20.6");
  }

  get pose() {
    return this.#pose;
  }

  /** The same pose again plays a click once more. */
  show(pose, again = false) {
    if (pose === this.#pose && !again) return;
    if (pose === this.#pose) {
      this.element.removeAttribute("data-pose");
      this.element.getBoundingClientRect();
    }
    this.#pose = pose;
    this.element.dataset.pose = pose;
    this.#outline.to(pose === "hand" ? handOutline(this.element.ownerDocument) : CIRCLE, 450);
    for (const [i, eye] of this.#eyes.entries()) eye.to((EYES[pose] ?? EYES.usual)[i], 280);
  }
}
