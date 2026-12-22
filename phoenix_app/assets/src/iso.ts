/**
 * Isometric projection with free rotation about the vertical axis.
 *
 * World: x east, y south, z up (cells are 1x1). The camera looks along the ground vector
 * f = (-sin t, -cos t); `u` is the screen-right coordinate and `v` the distance away from
 * the camera. The pitch (angle of the view below the horizon) is adjustable: 45 degrees
 * by default, 30..60 with the up/down arrows. Camera-relative movement uses the yaw only.
 */
export const S = 40; // pixels per world unit at zoom 1

export class Iso {
  theta = Math.PI / 4;
  private sinP = Math.SQRT1_2; // sin(pitch): ground squash
  private cosP = Math.SQRT1_2; // cos(pitch): height scale
  private sin = Math.sin(this.theta);
  private cos = Math.cos(this.theta);

  setTheta(rad: number): void {
    this.theta = rad;
    this.sin = Math.sin(rad);
    this.cos = Math.cos(rad);
  }

  setPitch(deg: number): void {
    this.sinP = Math.sin((deg * Math.PI) / 180);
    this.cosP = Math.cos((deg * Math.PI) / 180);
  }

  /** Ground squash factor of the current pitch (vertical size of a unit ground circle). */
  get squash(): number {
    return this.sinP;
  }

  /** Ground vector from the camera towards the scene. */
  get forward(): [number, number] {
    return [-this.sin, -this.cos];
  }

  /** Ground vector from the scene towards the camera. */
  get toCam(): [number, number] {
    return [this.sin, this.cos];
  }

  /** Screen-right ground vector. */
  get right(): [number, number] {
    return [this.cos, -this.sin];
  }

  /** Distance away from the camera (bigger = farther = drawn first). */
  v(x: number, y: number): number {
    return -x * this.sin - y * this.cos;
  }

  /** World -> screen pixels relative to the world origin (zoom 1, no camera offset). */
  proj(x: number, y: number, z: number): [number, number] {
    const u = x * this.cos - y * this.sin;
    return [u * S, -this.v(x, y) * S * this.sinP - z * S * this.cosP];
  }

  /** Screen pixels (relative to the world origin, zoom 1) -> the ground point under them at height z. */
  unproj(px: number, py: number, z: number): [number, number] {
    const v = -(py + z * S * this.cosP) / (S * this.sinP);
    const u = px / S;
    return [u * this.cos - v * this.sin, -u * this.sin - v * this.cos];
  }

  /** Pixel height of a vertical extent of `h` world units. */
  height(h: number): number {
    return h * S * this.cosP;
  }

  /** Sort key: farther things get smaller z-index. */
  depth(x: number, y: number): number {
    return -this.v(x, y);
  }
}
