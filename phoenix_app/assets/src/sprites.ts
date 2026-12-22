import type { PublicItem, Size, Character } from "./types";

/** Sprites shipped with the game (2D assets from the design package). */
export const CHARACTERS = ["jack", "mike", "zombie", "emma"] as const;
export const POSES = [
  "front_idle",
  "front_run",
  "back_idle",
  "back_run",
] as const;
export const ITEM_FILES = [
  "037",
  "072",
  "050",
  "054",
  "120",
  "125",
  "124",
  "143",
  "144",
  "141",
  "156",
  "117",
];

export function characterSprite(
  appearance: Character,
  front: boolean,
  running: boolean,
): string {
  return `${appearance}_${front ? "front" : "back"}_${running ? "run" : "idle"}`;
}

/** The sprite for an item as it appears in the world (hidden parameters are not drawn). */
export function itemSprite(it: PublicItem): {
  tex: string;
  h: number;
  shade: number;
} {
  const n = (id: string) => `genericItem_color_${id}`;
  switch (it.kind) {
    case "film":
      return { tex: n("117"), h: 0.35, shade: 1 };
    case "content": {
      const fragile = it.type === "fragile";
      const bySize: Record<Size, [string, string, number]> = {
        envelope: ["037", "037", 0.45],
        s: ["072", "120", 0.42],
        m: ["050", "125", 0.5],
        l: ["054", "124", 0.7],
      };
      const [normal, frag, h] = bySize[it.size ?? "s"];
      return { tex: n(fragile ? frag : normal), h, shade: 1 };
    }
    default: {
      const bySize: Record<Size, [string, number]> = {
        envelope: ["156", 0.42],
        s: ["143", 0.5],
        m: ["144", 0.6],
        l: ["141", 0.75],
      };
      const [id, h] = bySize[it.size ?? "s"];
      // a sealed parcel is drawn darker so it reads as "closed"
      return { tex: n(id), h, shade: it.sealed ? 0.72 : 1 };
    }
  }
}
