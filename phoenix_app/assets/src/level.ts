import { Container, Graphics } from "pixi.js";
import type { Iso } from "./iso";
import type { MapInfo } from "./types";

/** An axis-aligned box: centre, base height, size, colour (0xRRGGBB). */
interface Box {
  cx: number;
  cy: number;
  z0: number;
  sx: number;
  sy: number;
  sz: number;
  c: number;
}

const TABLE_TOP = 0.96;

/** Scale the brightness of an 0xRRGGBB colour. */
const shade = (hex: number, k: number): number => {
  const ch = (v: number) => Math.max(0, Math.min(255, Math.round(v * k)));
  return (
    (ch((hex >> 16) & 255) << 16) | (ch((hex >> 8) & 255) << 8) | ch(hex & 255)
  );
};

const FLOOR_A = 0xd8c9ad;
const FLOOR_B = 0xcdbd9f;
const OUTSIDE = 0x6f7d6c;
const WALL = 0x8195b3;

/** The static level: a flat floor layer plus depth-sorted boxes (walls and stations). */
export class Level {
  /** Flat tiles, always below everything else. */
  readonly floor = new Graphics();
  private flat: { x: number; y: number; c: number }[] = [];
  private builtPitch = NaN;
  private nodes: { g: Graphics; cx: number; cy: number; boxes: Box[] }[] = [];
  private built = NaN;

  /** `layer` is the z-sorted container the cells share with the characters. */
  constructor(map: MapInfo, layer: Container) {
    map.rows.forEach((row, y) => {
      [...row].forEach((ch, x) => {
        const cx = x + 0.5;
        const cy = y + 0.5;
        const inside = map.inside[y]?.[x] === true;
        const checker = (x + y) % 2 === 0 ? FLOOR_A : FLOOR_B;
        const boxes: Box[] = [];
        const bx = (
          px: number,
          py: number,
          z0: number,
          sx: number,
          sy: number,
          sz: number,
          c: number,
        ) => boxes.push({ cx: px, cy: py, z0, sx, sy, sz, c });
        switch (ch) {
          case "D":
            bx(cx, cy, 0, 1, 1, 0.75, WALL);
            break;
          case "_":
            if (inside) this.flat.push({ x, y, c: checker });
            break;
          case "C":
            // the counter stands outside the walls, so it brings its own ground
            this.flat.push({ x, y, c: OUTSIDE });
            bx(cx, cy, 0, 0.9, 0.9, TABLE_TOP, 0x2a9d8f);
            bx(cx, cy, TABLE_TOP, 1, 1, 0.06, 0xe4f4f1);
            break;
          default:
            this.flat.push({ x, y, c: checker });
            station(bx, ch, cx, cy);
        }
        if (boxes.length > 0) {
          const g = new Graphics();
          layer.addChild(g);
          this.nodes.push({ g, cx, cy, boxes });
        }
      });
    });
  }

  /** Redraw for the current yaw (positions of absolute world points change with it). */
  update(iso: Iso): void {
    if (
      Math.abs(iso.theta - this.built) < 1e-4 &&
      Math.abs(iso.squash - this.builtPitch) < 1e-4
    )
      return;
    this.built = iso.theta;
    this.builtPitch = iso.squash;
    this.floor.clear();
    for (const t of this.flat) {
      const p = [
        iso.proj(t.x, t.y, 0),
        iso.proj(t.x + 1, t.y, 0),
        iso.proj(t.x + 1, t.y + 1, 0),
        iso.proj(t.x, t.y + 1, 0),
      ];
      this.floor.poly(p.flat()).fill(t.c);
    }
    for (const n of this.nodes) {
      n.g.clear();
      n.g.zIndex = iso.depth(n.cx, n.cy);
      for (const b of n.boxes) drawBox(n.g, iso, b);
    }
  }
}

function drawBox(g: Graphics, iso: Iso, b: Box): void {
  const x0 = b.cx - b.sx / 2;
  const x1 = b.cx + b.sx / 2;
  const y0 = b.cy - b.sy / 2;
  const y1 = b.cy + b.sy / 2;
  const z0 = b.z0;
  const z1 = b.z0 + b.sz;
  const [fx, fy] = iso.forward;
  const [rx, ry] = iso.right;
  // side faces: outward normal, bottom edge. Visible when the normal faces the camera.
  const faces: [number, number, number, number, number, number][] = [
    [1, 0, x1, y0, x1, y1],
    [-1, 0, x0, y0, x0, y1],
    [0, 1, x0, y1, x1, y1],
    [0, -1, x0, y0, x1, y0],
  ];
  for (const [nx, ny, ax, ay, bx, by] of faces) {
    if (nx * fx + ny * fy >= 0) continue;
    // faces turned to the screen-left are lit, to the right darker
    const k = 0.74 - 0.14 * (nx * rx + ny * ry);
    const quad = [
      iso.proj(ax, ay, z0),
      iso.proj(bx, by, z0),
      iso.proj(bx, by, z1),
      iso.proj(ax, ay, z1),
    ];
    g.poly(quad.flat()).fill(shade(b.c, k));
  }
  const top = [
    iso.proj(x0, y0, z1),
    iso.proj(x1, y0, z1),
    iso.proj(x1, y1, z1),
    iso.proj(x0, y1, z1),
  ];
  g.poly(top.flat()).fill(b.c);
}

type BoxFn = (
  cx: number,
  cy: number,
  z0: number,
  sx: number,
  sy: number,
  sz: number,
  c: number,
) => void;

function station(bx: BoxFn, kind: string, cx: number, cy: number): void {
  switch (kind) {
    case "B": // shelf with stacked boxes (brown, cardboard)
      bx(cx, cy, 0, 0.92, 0.92, TABLE_TOP, 0x8b5e3c);
      bx(cx - 0.2, cy, TABLE_TOP, 0.4, 0.5, 0.35, 0xe0b36a);
      bx(cx + 0.22, cy - 0.1, TABLE_TOP, 0.35, 0.4, 0.25, 0xc48a3f);
      bx(cx - 0.2, cy, TABLE_TOP + 0.35, 0.3, 0.35, 0.22, 0xefcf93);
      break;
    case "P": // packing table (light wood, red tape dispenser)
      bx(cx, cy, 0, 0.92, 0.92, TABLE_TOP, 0xb58863);
      bx(cx, cy, TABLE_TOP, 0.98, 0.98, 0.07, 0xf1dfc4);
      bx(cx, cy - 0.38, TABLE_TOP + 0.07, 0.8, 0.1, 0.18, 0xd64545);
      break;
    case "W": // scale (green)
      bx(cx, cy, 0, 0.92, 0.92, TABLE_TOP, 0x3d8b5f);
      bx(cx, cy, TABLE_TOP, 0.7, 0.7, 0.07, 0xe6eee9);
      bx(cx, cy + 0.36, TABLE_TOP + 0.07, 0.3, 0.12, 0.35, 0x24372e);
      break;
    case "L": // labelling (blue, yellow stickers)
      bx(cx, cy, 0, 0.92, 0.92, TABLE_TOP, 0x3b6fb6);
      bx(cx, cy, TABLE_TOP, 0.98, 0.98, 0.06, 0xdbe6f5);
      bx(cx + 0.28, cy, TABLE_TOP + 0.06, 0.28, 0.5, 0.3, 0x23304a);
      bx(cx - 0.25, cy, TABLE_TOP + 0.06, 0.2, 0.2, 0.12, 0xffd166);
      break;
    case "S": // scanner arch (purple)
      bx(cx, cy, 0, 0.92, 0.92, 0.6, 0x6a4c93);
      bx(cx - 0.4, cy, 0.6, 0.12, 0.7, 1.1, 0xb9a6dc);
      bx(cx + 0.4, cy, 0.6, 0.12, 0.7, 1.1, 0xb9a6dc);
      bx(cx, cy, 1.7, 0.92, 0.7, 0.14, 0x3b2a59);
      break;
    case "O": // outlet conveyor (orange)
      bx(cx, cy, 0, 0.92, 0.92, 0.7, 0xe07a2e);
      bx(cx, cy, 0.7, 0.98, 0.98, 0.05, 0x3a3a3a);
      bx(cx, cy - 0.3, 0.75, 0.9, 0.12, 0.25, 0xffd9b0);
      break;
    case "M": // trash chute (dark red bin)
      bx(cx, cy, 0, 0.86, 0.86, 0.85, 0x8c3b3b);
      bx(cx, cy, 0.85, 0.92, 0.92, 0.08, 0xb35a5a);
      bx(cx, cy, 0.93, 0.5, 0.5, 0.03, 0x1a0e0e);
      break;
    default:
      bx(cx, cy, 0, 0.92, 0.92, TABLE_TOP, 0x8a8a8a);
  }
}
