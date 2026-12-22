import { Assets, Texture } from "pixi.js";
import { CHARACTERS, ITEM_FILES, POSES } from "./sprites";

/**
 * The asset package ships individual PNGs, not XML atlases, so there is nothing to
 * unpack: each sprite is its own texture (20 small ones; Pixi batches them).
 */
export async function loadTextures(): Promise<Map<string, Texture>> {
  const names: string[] = [];
  for (const who of CHARACTERS)
    for (const pose of POSES) names.push(`${who}_${pose}`);
  for (const id of ITEM_FILES) names.push(`genericItem_color_${id}`);
  const loaded = await Assets.load<Texture>(
    names.map((n) => `/sprites/${n}.png`),
  );
  const out = new Map<string, Texture>();
  for (const n of names) {
    const t = loaded[`/sprites/${n}.png`];
    if (!t) throw new Error(`sprite ${n} did not load`);
    out.set(n, t);
  }
  return out;
}
