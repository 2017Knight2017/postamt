/**
 * Digits drawn as strokes on a 1 x 2 lattice (two stacked squares with a "/" diagonal each),
 * the way the sticker index is shown and typed. Points are (x, y) with y down.
 */
const STROKES: Record<string, [number, number][][]> = {
  "0": [
    [
      [0, 0],
      [1, 0],
      [1, 2],
      [0, 2],
      [0, 0],
    ],
  ],
  "1": [
    [
      [0, 1],
      [1, 0],
      [1, 2],
    ],
  ],
  "2": [
    [
      [0, 0],
      [1, 0],
      [1, 1],
      [0, 2],
      [1, 2],
    ],
  ],
  "3": [
    [
      [0, 0],
      [1, 0],
      [0, 1],
      [1, 1],
      [0, 2],
    ],
  ],
  "4": [
    [
      [0, 0],
      [0, 1],
      [1, 1],
    ],
    [
      [1, 0],
      [1, 2],
    ],
  ],
  "5": [
    [
      [1, 0],
      [0, 0],
      [0, 1],
      [1, 1],
      [1, 2],
      [0, 2],
    ],
  ],
  "6": [
    [
      [1, 0],
      [0, 1],
      [0, 2],
      [1, 2],
      [1, 1],
      [0, 1],
    ],
  ],
  "7": [
    [
      [0, 0],
      [1, 0],
      [0, 1],
      [0, 2],
    ],
  ],
  "8": [
    [
      [0, 0],
      [1, 0],
      [1, 2],
      [0, 2],
      [0, 0],
    ],
    [
      [0, 1],
      [1, 1],
    ],
  ],
  // not in the reference picture: the 6 turned upside down
  "9": [
    [
      [0, 2],
      [1, 1],
      [1, 0],
      [0, 0],
      [0, 1],
      [1, 1],
    ],
  ],
};

const NS = "http://www.w3.org/2000/svg";

/** One digit as an SVG element; `height` in px (width is half of it). Colour follows `currentColor`. */
export function digitGlyph(d: string, height = 28): SVGSVGElement {
  const svg = document.createElementNS(NS, "svg");
  svg.setAttribute("viewBox", "-0.14 -0.14 1.28 2.28");
  svg.setAttribute("height", String(height));
  svg.setAttribute("width", String(Math.round((height * 1.28) / 2.28)));
  svg.setAttribute("class", "digit");
  for (const line of STROKES[d] ?? []) {
    const pl = document.createElementNS(NS, "polyline");
    pl.setAttribute("points", line.map(([x, y]) => `${x},${y}`).join(" "));
    pl.setAttribute("fill", "none");
    pl.setAttribute("stroke", "currentColor");
    pl.setAttribute("stroke-width", "0.13");
    pl.setAttribute("stroke-linejoin", "miter");
    pl.setAttribute("stroke-linecap", "square");
    svg.append(pl);
  }
  return svg;
}

/** A row of digits; empty positions (when `slots` is larger than the text) show a dim dot. */
export function digitRow(text: string, height = 28, slots = 0): HTMLElement {
  const row = document.createElement("span");
  row.className = "digits";
  row.title = text;
  for (const ch of text) row.append(digitGlyph(ch, height));
  for (let i = text.length; i < slots; i++) {
    const dot = document.createElement("span");
    dot.className = "digit-empty";
    dot.style.height = `${height}px`;
    dot.style.width = `${Math.round((height * 1.28) / 2.28)}px`;
    row.append(dot);
  }
  return row;
}
