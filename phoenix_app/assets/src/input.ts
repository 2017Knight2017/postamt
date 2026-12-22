/** Keyboard state. Hotkeys are ignored while a form field has focus. */
export class Input {
  private down = new Set<string>();
  dashQueued = false;
  onAction: ((e: "e_down" | "e_up" | "escape") => void) | null = null;
  /** camera: rotate (+1 / -1 in 45° steps) and tilt (+1 up arrow: farther, steeper; -1 down arrow: closer, flatter) */
  onCamera: ((kind: "rotate" | "tilt", dir: number) => void) | null = null;

  /** H toggles the how-to-play window */
  onHelp: (() => void) | null = null;

  constructor() {
    window.addEventListener("keydown", (e) => this.key(e, true));
    window.addEventListener("keyup", (e) => this.key(e, false));
    window.addEventListener("blur", () => this.down.clear());
  }

  private typing(): boolean {
    const el = document.activeElement;
    return (
      el instanceof HTMLInputElement ||
      el instanceof HTMLSelectElement ||
      el instanceof HTMLTextAreaElement
    );
  }

  private key(e: KeyboardEvent, isDown: boolean): void {
    if (this.typing() && e.code !== "Escape") return;
    const c = e.code;
    const handled = [
      "KeyW",
      "KeyA",
      "KeyS",
      "KeyD",
      "Space",
      "KeyE",
      "KeyH",
      "ArrowUp",
      "ArrowDown",
      "ArrowLeft",
      "ArrowRight",
      "Escape",
    ].includes(c);
    if (handled) e.preventDefault();
    if (isDown) {
      if (e.repeat) return;
      this.down.add(c);
      if (c === "Space") this.dashQueued = true;
      if (c === "KeyE") this.onAction?.("e_down");
      if (c === "Escape") this.onAction?.("escape");
      if (c === "ArrowLeft") this.onCamera?.("rotate", -1);
      if (c === "ArrowRight") this.onCamera?.("rotate", 1);
      if (c === "ArrowUp") this.onCamera?.("tilt", 1);
      if (c === "ArrowDown") this.onCamera?.("tilt", -1);
      if (c === "KeyH") this.onHelp?.();
    } else {
      this.down.delete(c);
      if (c === "KeyE") this.onAction?.("e_up");
    }
  }

  /** Screen-relative axes: x right, y up (W). */
  axes(): { right: number; up: number } {
    const d = (k: string) => (this.down.has(k) ? 1 : 0);
    return { right: d("KeyD") - d("KeyA"), up: d("KeyW") - d("KeyS") };
  }

  takeDash(): boolean {
    const v = this.dashQueued;
    this.dashQueued = false;
    return v;
  }
}
