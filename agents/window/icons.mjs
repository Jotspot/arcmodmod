// The mod's icons: 16 by 16, drawn with lines in the colour of the text.

const SHAPES = {
  chats: ["M3.300 5.400A5.400 5.400 0 1 1 2.600 8", "M2.900 2.800v2.800h2.800", "M8 5v3.200l2.200 1.300"],
  chat: ["M3.500 3h9A1.500 1.500 0 0 1 14 4.500v7a1.500 1.500 0 0 1-1.500 1.500h-9A1.500 1.500 0 0 1 2 11.500v-7A1.500 1.500 0 0 1 3.500 3z", "M9.500 3v10", "M11.300 5.500h1", "M11.300 7.500h1"],
  dots: ["M3.500 8h.01", "M8 8h.01", "M12.500 8h.01"],
  next: ["M6.500 4.500L10 8l-3.500 3.500"],
  bubble: ["M4.500 3h7A1.500 1.500 0 0 1 13 4.500v5a1.500 1.500 0 0 1-1.500 1.500H7.500L5 13.300V11h-.5A1.500 1.500 0 0 1 3 9.500v-5A1.500 1.500 0 0 1 4.500 3z"],
  compose: ["M8.5 3H4a1.5 1.5 0 0 0-1.5 1.5V12A1.5 1.5 0 0 0 4 13.5h7.5A1.5 1.5 0 0 0 13 12V7.5", "M12.2 2.3a1.1 1.1 0 0 1 1.5 1.5L8.5 9l-2 .5.5-2z"],
  pin: ["M6 2.5h4l-.5 4.2 2 2.1v1.2h-7V8.800l2-2.100z", "M8 10v3.800"],
  reload: ["M13 8a5 5 0 1 1-1.500-3.600", "M13 2.500V5.200h-2.700"],
  close: ["M4 4l8 8", "M12 4l-8 8"],
  copy: ["M6.500 5.500h6a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-6a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1z", "M3.500 10.500h-.5a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v.5"],
  check: ["M3 8.500l3.300 3.300L13 5"],
  trash: ["M2.800 4.500h10.400", "M6 4.500V3a.8.8 0 0 1 .8-.8h2.400a.8.8 0 0 1 .8.8v1.500", "M4 4.500l.6 8.300a1 1 0 0 0 1 .9h4.800a1 1 0 0 0 1-.9l.6-8.300"],
  task: ["M3.200 2.800l9.600 4.100-4.100 1.600-1.700 4.200z", "M9.300 9.300l3.500 3.500"],
  folder: ["M2 11.800V4.300A1.300 1.300 0 0 1 3.300 3h2.500l1.500 1.700h4.300A1.300 1.300 0 0 1 12.900 6v.9", "M2.100 12.300l1.700-4.500A1.300 1.300 0 0 1 5 6.900h8.700a.9.9 0 0 1 .85 1.200l-1.600 4.300a1.300 1.300 0 0 1-1.200.9H2.800a.75.75 0 0 1-.7-1z", "M7 9.300v1.500", "M10.300 9.300v1.500"],
  more: ["M4 6.500l4 4 4-4"],
  plus: ["M8 3.500v9", "M3.500 8h9"],
  gear: ["M8 5.800a2.200 2.200 0 1 0 0 4.400a2.200 2.200 0 0 0 0-4.400z", "M8 2v1.800M8 12.200V14M2 8h1.800M12.200 8H14M3.800 3.800l1.200 1.200M11 11l1.200 1.200M12.200 3.800L11 5M5 11l-1.200 1.200"],
  send: ["M8 13V3.500", "M4 7.300L8 3.300l4 4"],
  stop: ["M5 4.500h6a.5.5 0 0 1 .5.5v6a.5.5 0 0 1-.5.5H5a.5.5 0 0 1-.5-.5V5a.5.5 0 0 1 .5-.5z"],
};
const SVG = "http://www.w3.org/2000/svg";

export function icon(document, name) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("class", `za-icon za-icon-${name}`);
  svg.setAttribute("aria-hidden", "true");
  for (const d of SHAPES[name]) {
    const path = document.createElementNS(SVG, "path");
    path.setAttribute("d", d);
    svg.append(path);
  }
  return svg;
}

/** A button that shows only an icon; `label` is its tooltip and its name. */
export function iconButton(document, name, label, run) {
  const button = document.createElement("button");
  button.className = "za-quiet za-icon-button";
  setIcon(button, name, label);
  if (run) button.addEventListener("click", run);
  return button;
}

export function setIcon(button, name, label) {
  button.replaceChildren(icon(button.ownerDocument, name));
  button.title = label;
  button.setAttribute("aria-label", label);
}

/** The address of a site's icon, which ArcMod has from the page itself. */
export const iconOf = (url) => `/icon?of=${encodeURIComponent(url)}`;
