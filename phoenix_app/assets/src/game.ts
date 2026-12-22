import type { Channel } from "phoenix";
import {
  Application,
  Container,
  Graphics,
  Sprite,
  type Texture,
} from "pixi.js";
import { Input } from "./input";
import { characterSprite, itemSprite } from "./sprites";
import type {
  Character,
  GameEvent,
  InspectPayload,
  JoinInfo,
  LobbyPayload,
  MapInfo,
  MatchState,
  NetPlayer,
  PublicItem,
  RankRow,
} from "./types";
import { Iso, S } from "./iso";
import { Level } from "./level";
import { STATION_HEIGHT } from "./stations";
import type { PredictorApi, PredictorModule } from "./predictor";

const TICK_MS = 50;
/** Everybody (including you) is drawn this far in the past, so there are always two snapshots to blend. */
const INTERP_DELAY_MS = 100;
const TABLE_TOP = 0.96;
const BASE_YAW_DEG = 45; // yaw index 0 = the classic diamond view
const BASE_PITCH_DEG = 45; // default camera angle below the horizon
const PITCH_STEP_DEG = 5;
const MAX_TILT = 3; // 3 steps of 5 degrees: 30..60
const ZOOM_PER_STEP = 1.15; // the lower the camera, the closer it gets

/** Everything the DOM side has to react to (same contract as the first client). */
export interface GameUi {
  onLobby(p: LobbyPayload): void;
  onCountdown(ms: number | null): void;
  onMatchStarted(): void;
  onState(s: MatchState | null): void;
  onEvents(events: GameEvent[]): void;
  onPrivateEvent(ev: GameEvent): void;
  onInspect(p: InspectPayload | null): void;
  onMatchOver(rows: RankRow[]): void;
  labels(items: Label[]): void;
  /** mouse over a station (kind + client coordinates); null kind = none */
  hover(kind: string | null, x: number, y: number): void;
  openStation(kind: string, pos: [number, number]): void;
  closeStation(): void;
  setReach(ok: boolean): void;
  toggleHelp(): void;
}

export interface Label {
  key: string;
  text: string;
  cls: string;
  x: number;
  y: number;
  /** CSS colour accent (station labels) */
  color?: string;
}

interface Snap {
  at: number;
  players: Map<string, NetPlayer>;
}

interface Drawable {
  tex: string;
  x: number;
  y: number;
  z: number;
  h: number;
  flip: boolean;
  shade: number;
  shadow: boolean;
}

type LobbyRaw = Record<string, number | string>;

export class Game {
  readonly you: string;
  private input = new Input();
  private iso = new Iso();
  private level: Level;
  private world = new Container();
  private entities = new Container();
  private pool: Sprite[] = [];
  private shadows: Graphics[] = [];
  private map: MapInfo;
  private stationCells = new Set<string>();
  private kindByCell = new Map<string, string>();
  private state: MatchState | null = null;
  private snaps: Snap[] = [];
  private lobbyMeta = new Map<string, { nick: string; appearance: string }>();
  private phase: JoinInfo["phase"];
  private predictor: PredictorApi;
  private prev: [number, number] = [0, 0];
  private curr: [number, number] = [0, 0];
  private drawn: [number, number] = [0, 0];
  private speed = 0;
  private acc = 0;
  private last = 0;
  private yawIdx = 0;
  private yaw = BASE_YAW_DEG;
  /** camera tilt steps from the default: -3 (30 degrees, closer) .. +3 (60 degrees, farther) */
  private tiltIdx = 0;
  private pitch = BASE_PITCH_DEG;
  private zoom = 1;
  private openPos: [number, number] | null = null;
  private camView = { ox: 0, oy: 0, w: 1, h: 1 };
  private cam: [number, number] = [0, 0];
  private inspecting = false;
  private destroyed = false;
  private mePos: [number, number] = [0, 0];
  private meFacing: [number, number] = [0, 1];

  constructor(
    private ui: GameUi,
    private app: Application,
    private textures: Map<string, Texture>,
    private ch: Channel,
    join: JoinInfo,
    predictorModule: PredictorModule,
  ) {
    this.you = join.you;
    this.map = join.map;
    for (const [kind, list] of Object.entries(join.map.stations)) {
      for (const st of list) {
        this.stationCells.add(`${st.x},${st.y}`);
        this.kindByCell.set(`${st.x},${st.y}`, kind);
      }
    }
    this.phase = join.phase;
    for (const p of join.players)
      this.lobbyMeta.set(p.id, { nick: p.nick, appearance: p.appearance });

    const me = join.bodies.find((b) => b["player"] === this.you);
    this.mePos = [Number(me?.["x"] ?? 1.5), Number(me?.["y"] ?? 1.5)];
    this.cam = [...this.mePos];
    // your own movement is predicted with the very same step the server runs
    this.predictor = new predictorModule.Predictor(
      join.map.rows.join("\n") + "\n",
      1000 / TICK_MS,
      ...this.mePos,
    );
    this.prev = this.curr = this.drawn = [...this.mePos];

    this.entities.sortableChildren = true;
    // the level's boxes and the characters share one depth-sorted layer
    this.level = new Level(join.map, this.entities);
    this.world.addChild(this.level.floor, this.entities);
    app.stage.addChild(this.world);

    this.input.onAction = (a) => this.action(a);
    this.input.onCamera = (k, d) => {
      if (k === "rotate") this.yawIdx += d;
      else
        this.tiltIdx = Math.min(
          MAX_TILT,
          Math.max(-MAX_TILT, this.tiltIdx + d),
        );
    };
    this.input.onHelp = () => this.ui.toggleHelp();

    ch.on(
      "state",
      (
        s:
          | MatchState
          | { t: 0; players: LobbyRaw[]; acks: Record<string, number> },
      ) => this.onServerState(s),
    );
    ch.on("lobby", (p: LobbyPayload) => {
      for (const pl of p.players)
        this.lobbyMeta.set(pl.id, { nick: pl.nick, appearance: pl.appearance });
      this.ui.onLobby(p);
    });
    ch.on("countdown", (p: { ms: number }) => {
      this.phase = "countdown";
      this.ui.onCountdown(p.ms);
    });
    ch.on("countdown_cancelled", () => {
      this.phase = "lobby";
      this.ui.onCountdown(null);
    });
    ch.on("match_started", () => {
      this.phase = "playing";
      this.snaps = [];
      this.predictor.reset(this.curr[0], this.curr[1]);
      this.ui.onCountdown(null);
      this.ui.onMatchStarted();
    });
    ch.on("match_over", (p: { ranking: RankRow[] }) => {
      this.phase = "finished";
      this.ui.onMatchOver(p.ranking);
    });
    ch.on("events", (p: { events: GameEvent[] }) => this.ui.onEvents(p.events));
    ch.on("private_event", (ev: GameEvent) => {
      // E at a station opens that station's window too
      if (ev.kind === "choose_open" && Array.isArray(ev.pos)) {
        const pos: [number, number] = [Number(ev.pos[0]), Number(ev.pos[1])];
        const kind = this.kindByCell.get(`${pos[0]},${pos[1]}`);
        if (kind) this.open(kind, pos);
      }
      this.ui.onPrivateEvent(ev);
    });
    // the mouse is the main way to work: hover shows the name, a click opens the window
    const canvas = app.canvas;
    canvas.addEventListener("pointermove", (e) => {
      const st = this.stationAtPoint(e.clientX, e.clientY);
      this.ui.hover(st?.kind ?? null, e.clientX, e.clientY);
    });
    // the wheel tilts/zooms the camera like the arrows: forward = closer and flatter, back = farther
    let wheelAcc = 0;
    let wheelAt = 0;
    canvas.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault();
        wheelAcc += e.deltaY;
        const now = performance.now();
        if (Math.abs(wheelAcc) < 40 || now - wheelAt < 90) return;
        this.tiltIdx = Math.min(
          MAX_TILT,
          Math.max(-MAX_TILT, this.tiltIdx + (wheelAcc > 0 ? 1 : -1)),
        );
        wheelAcc = 0;
        wheelAt = now;
      },
      { passive: false },
    );
    canvas.addEventListener("pointerleave", () => this.ui.hover(null, 0, 0));
    canvas.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || this.phase !== "playing") return;
      const st = this.stationAtPoint(e.clientX, e.clientY);
      if (st) {
        this.open(st.kind, st.pos);
        return;
      }
      // an item on the floor: a click picks it up (the server checks distance and free hands)
      const item = this.floorItemAt(e.clientX, e.clientY);
      if (item) this.ch.push("pickup", { x: item[0], y: item[1] });
      else this.closeWindow();
    });
    ch.on("inspect", (p: InspectPayload) => {
      this.inspecting = true;
      this.ui.onInspect(p);
    });
  }

  start(): void {
    this.last = performance.now();
    this.app.ticker.add(() => {
      if (!this.destroyed) this.frame(performance.now());
    });
  }

  destroy(): void {
    this.destroyed = true;
    this.ch.leave();
    this.app.destroy(false, { children: true });
  }

  backToLobby(): void {
    this.state = null;
    this.ui.onState(null);
  }

  /** Client coordinates of a world point (for tests that click on the canvas). */
  project(x: number, y: number, z: number): [number, number] {
    const rect = this.app.canvas.getBoundingClientRect();
    const [px, py] = this.iso.proj(x, y, z);
    const { ox, oy, w, h } = this.camView;
    return [
      rect.left + w / 2 + (px - ox) * this.zoom,
      rect.top + h * 0.55 + (py - oy) * this.zoom,
    ];
  }

  /** Read-only snapshot for tests and diagnostics (exposed as `window.__postamt`). */
  debug(): object {
    return {
      you: this.you,
      phase: this.phase,
      pos: this.mePos,
      facing: this.meFacing,
      pitch: this.pitch,
      state: this.state,
      map: this.map,
      inspecting: this.inspecting,
      renderer: this.app.renderer.name,
      // newest server snapshot of you (not delayed by interpolation)
      server: (() => {
        const p = this.snaps[this.snaps.length - 1]?.players.get(this.you);
        return p ? { x: p.x, y: p.y, vx: p.vx, vy: p.vy } : null;
      })(),
    };
  }

  // ---- input ---------------------------------------------------------------

  private action(a: "e_down" | "e_up" | "escape"): void {
    if (a === "escape") {
      if (this.inspecting) this.closeInspect();
      else this.closeWindow();
      return;
    }
    if (a === "e_down" && this.inspecting) {
      this.closeInspect();
      return;
    }
    if (this.phase !== "playing") return;
    if (a === "e_down") this.ch.push("e_down", {});
    else this.ch.push("e_up", {});
  }

  private open(kind: string, pos: [number, number]): void {
    // a window only opens for a station the player stands next to, and closes when they walk off
    if (!this.inReach(pos, kind)) {
      this.closeWindow();
      return;
    }
    this.openPos = pos;
    this.ui.setReach(true);
    this.ui.openStation(kind, pos);
  }

  private closeWindow(): void {
    this.openPos = null;
    this.ui.closeStation();
  }

  /** Same rule as the server: 1.5 cells to the station, 2.5 to a counter behind its wall. */
  private inReach(pos: [number, number], kind: string, slack = 0): boolean {
    const r = (kind === "C" ? 2.5 : 1.5) + slack;
    return (
      Math.hypot(
        this.mePos[0] - (pos[0] + 0.5),
        this.mePos[1] - (pos[1] + 0.5),
      ) <= r
    );
  }

  /** A button in a station window. */
  stationAction(
    pos: [number, number],
    action: string,
    args: Record<string, unknown> = {},
  ): void {
    this.ch.push("station", { x: pos[0], y: pos[1], action, ...args });
  }

  inspectHand(): void {
    this.ch.push("inspect_hand", {});
  }

  putDown(): void {
    this.ch.push("put_down", {});
  }

  /** The cell of a floor item under a screen point (items lie low, so the floor plane is used). */
  private floorItemAt(
    clientX: number,
    clientY: number,
  ): [number, number] | null {
    if (!this.state) return null;
    const rect = this.app.canvas.getBoundingClientRect();
    const { ox, oy, w, h } = this.camView;
    const px = (clientX - rect.left - w / 2) / this.zoom + ox;
    const py = (clientY - rect.top - h * 0.55) / this.zoom + oy;
    for (const z of [0.5, 0.25, 0]) {
      const [x, y] = this.iso.unproj(px, py, z);
      const hit = this.state.items.find(
        (f) => f.pos[0] === Math.floor(x) && f.pos[1] === Math.floor(y),
      );
      if (hit) return [hit.pos[0], hit.pos[1]];
    }
    return null;
  }

  /** The station under a screen point: look through the heights a station can have. */
  private stationAtPoint(
    clientX: number,
    clientY: number,
  ): { kind: string; pos: [number, number] } | null {
    if (this.phase !== "playing") return null;
    const rect = this.app.canvas.getBoundingClientRect();
    const { ox, oy, w, h } = this.camView;
    const px = (clientX - rect.left - w / 2) / this.zoom + ox;
    const py = (clientY - rect.top - h * 0.55) / this.zoom + oy;
    // walk the view ray from the camera down to the floor: the first station tall enough wins
    for (let z = 2.2; z >= 0.2; z -= 0.2) {
      const [x, y] = this.iso.unproj(px, py, z);
      const cell: [number, number] = [Math.floor(x), Math.floor(y)];
      const kind = this.kindByCell.get(`${cell[0]},${cell[1]}`);
      if (kind && z <= (STATION_HEIGHT[kind] ?? 1)) return { kind, pos: cell };
    }
    return null;
  }

  closeInspect(): void {
    if (!this.inspecting) return;
    this.inspecting = false;
    this.ch.push("inspect_close", {});
    this.ui.onInspect(null);
  }

  // ---- network -------------------------------------------------------------

  private onServerState(
    s: MatchState | { t: 0; players: LobbyRaw[]; acks: Record<string, number> },
  ): void {
    const players = new Map<string, NetPlayer>();
    if ("orders" in s) {
      this.state = s;
      for (const p of s.players) players.set(p.id, p);
      this.ui.onState(s);
      if (
        this.inspecting &&
        !s.players.find((p) => p.id === this.you)?.inspecting
      ) {
        this.inspecting = false;
        this.ui.onInspect(null);
      }
    } else {
      this.state = null;
      for (const raw of s.players) {
        const id = String(raw["player"]);
        const meta = this.lobbyMeta.get(id);
        players.set(id, {
          id,
          nick: meta?.nick ?? String(raw["nick"] ?? "?"),
          appearance: meta?.appearance ?? String(raw["appearance"] ?? "jack"),
          x: Number(raw["x"]),
          y: Number(raw["y"]),
          vx: Number(raw["vx"]),
          vy: Number(raw["vy"]),
          fx: Number(raw["fx"]),
          fy: Number(raw["fy"]),
          hand: null,
          score: 0,
          streak: 0,
          dash_cd: Number(raw["dash_cd"]),
          dash_left: Number(raw["dash_left"] ?? 0),
          stun: Number(raw["stun"]),
          inspecting: false,
        });
      }
    }
    this.snaps.push({ at: performance.now(), players });
    if (this.snaps.length > 12) this.snaps.shift();

    const me = players.get(this.you);
    const ack = s.acks[this.you];
    if (me && ack !== undefined) {
      this.predictor.reconcile(
        me.x,
        me.y,
        me.vx,
        me.vy,
        me.fx,
        me.fy,
        me.dash_cd,
        me.dash_left,
        me.stun,
        ack,
      );
      const st = this.predictor.state();
      this.curr = [st[0] ?? me.x, st[1] ?? me.y];
    }
  }

  // ---- loop ----------------------------------------------------------------

  private frame(now: number): void {
    const dt = Math.min(now - this.last, 250);
    this.last = now;
    this.acc += dt;
    while (this.acc >= TICK_MS) {
      this.acc -= TICK_MS;
      this.fixedStep();
    }
    const alpha = this.acc / TICK_MS;
    const tx = this.prev[0] + (this.curr[0] - this.prev[0]) * alpha;
    const ty = this.prev[1] + (this.curr[1] - this.prev[1]) * alpha;
    // smooth out small server corrections; snap on large ones (spawn, shove)
    const err = Math.hypot(tx - this.drawn[0], ty - this.drawn[1]);
    const k = err > 2 ? 1 : 1 - Math.exp(-dt * 0.025);
    this.drawn = [
      this.drawn[0] + (tx - this.drawn[0]) * k,
      this.drawn[1] + (ty - this.drawn[1]) * k,
    ];
    this.draw(now, dt);
  }

  /** One input per fixed 20 Hz tick: applied locally at once, then sent with its sequence number. */
  private fixedStep(): void {
    const { right, up } = this.input.axes();
    const dash = this.input.takeDash();
    let dx = 0;
    let dy = 0;
    const movable = !this.inspecting && this.phase !== "finished";
    if (movable && (right !== 0 || up !== 0)) {
      const [fx, fy] = this.iso.forward;
      const [rx, ry] = this.iso.right;
      dx = fx * up + rx * right;
      dy = fy * up + ry * right;
      const l = Math.hypot(dx, dy);
      if (l > 1) {
        dx /= l;
        dy /= l;
      }
    }
    const d = movable && dash;
    const seq = this.predictor.apply(dx, dy, d);
    this.ch.push("input", { seq, dx, dy, dash: d });
    this.prev = this.curr;
    const st = this.predictor.state();
    this.curr = [st[0] ?? 0, st[1] ?? 0];
    this.speed = Math.hypot(st[2] ?? 0, st[3] ?? 0);
    this.meFacing = [st[4] ?? 0, st[5] ?? 1];
  }

  private interpolated(
    now: number,
  ): Map<string, NetPlayer & { ix: number; iy: number }> {
    const t = now - INTERP_DELAY_MS;
    const out = new Map<string, NetPlayer & { ix: number; iy: number }>();
    const s = this.snaps;
    if (s.length === 0) return out;
    let a = s[0] as Snap;
    let b = s[s.length - 1] as Snap;
    for (let i = 0; i < s.length - 1; i++) {
      const s0 = s[i] as Snap;
      const s1 = s[i + 1] as Snap;
      if (s0.at <= t && t <= s1.at) {
        a = s0;
        b = s1;
        break;
      }
    }
    const f = Math.min(1, Math.max(0, (t - a.at) / Math.max(b.at - a.at, 1)));
    for (const [id, pb] of b.players) {
      const pa = a.players.get(id) ?? pb;
      out.set(id, {
        ...pb,
        ix: pa.x + (pb.x - pa.x) * f,
        iy: pa.y + (pb.y - pa.y) * f,
      });
    }
    return out;
  }

  private draw(now: number, dtMs: number): void {
    const iso = this.iso;
    this.yaw +=
      (BASE_YAW_DEG + this.yawIdx * 45 - this.yaw) *
      (1 - Math.exp(-dtMs * 0.012));
    if (Math.abs(BASE_YAW_DEG + this.yawIdx * 45 - this.yaw) < 0.05)
      this.yaw = BASE_YAW_DEG + this.yawIdx * 45;
    iso.setTheta((this.yaw * Math.PI) / 180);
    const pitchTarget = BASE_PITCH_DEG + this.tiltIdx * PITCH_STEP_DEG;
    this.pitch += (pitchTarget - this.pitch) * (1 - Math.exp(-dtMs * 0.015));
    if (Math.abs(pitchTarget - this.pitch) < 0.02) this.pitch = pitchTarget;
    iso.setPitch(this.pitch);
    // pitch down = camera comes closer, pitch up = it moves away
    this.zoom =
      ZOOM_PER_STEP ** ((BASE_PITCH_DEG - this.pitch) / PITCH_STEP_DEG);
    this.level.update(iso);

    const people = this.interpolated(now);
    const me = people.get(this.you);
    if (me) {
      // you are drawn from the prediction, everyone else from the interpolated snapshots
      me.ix = this.drawn[0];
      me.iy = this.drawn[1];
      me.fx = this.meFacing[0];
      me.fy = this.meFacing[1];
      me.vx = this.speed;
      me.vy = 0;
    }
    this.mePos = [this.drawn[0], this.drawn[1]];
    this.cam = [
      this.cam[0] +
        (this.mePos[0] - this.cam[0]) * (1 - Math.exp(-dtMs * 0.008)),
      this.cam[1] +
        (this.mePos[1] - this.cam[1]) * (1 - Math.exp(-dtMs * 0.008)),
    ];

    // camera: the world container is shifted so that the followed point sits mid-screen
    const w = this.app.screen.width;
    const h = this.app.screen.height;
    const [ox, oy] = iso.proj(this.cam[0], this.cam[1], 0);
    this.camView = { ox, oy, w, h };
    this.world.scale.set(this.zoom);
    this.world.position.set(w / 2 - ox * this.zoom, h * 0.55 - oy * this.zoom);
    const screen = (x: number, y: number, z: number): [number, number] => {
      const [px, py] = iso.proj(x, y, z);
      return [w / 2 + (px - ox) * this.zoom, h * 0.55 + (py - oy) * this.zoom];
    };

    const items: Drawable[] = [];
    const labels: Label[] = [];
    const toCam = iso.toCam;
    const right = iso.right;
    const charSprite = (
      appearance: Character,
      fx: number,
      fy: number,
      speed: number,
    ) => {
      const front = fx * toCam[0] + fy * toCam[1] >= -0.05;
      const running = speed > 0.4 && Math.floor(now / 160) % 2 === 0;
      const flip = fx * right[0] + fy * right[1] > 0.1;
      return { tex: characterSprite(appearance, front, running), flip };
    };

    for (const [id, p] of people) {
      const sp = charSprite(
        p.appearance as Character,
        p.fx,
        p.fy,
        Math.hypot(p.vx, p.vy),
      );
      items.push({
        tex: sp.tex,
        x: p.ix,
        y: p.iy,
        z: 0,
        h: 1.15,
        flip: sp.flip,
        shade: 1,
        shadow: true,
      });
      this.hand(items, p.hand, [p.ix, p.iy], [p.fx, p.fy]);
      const [lx, ly] = screen(p.ix, p.iy, 1.45);
      const meta = this.lobbyMeta.get(id);
      labels.push({
        key: id,
        text: p.nick || meta?.nick || "",
        cls:
          id === this.you ? "me" : p.inspecting ? "other inspecting" : "other",
        x: lx,
        y: ly,
      });
    }

    if (this.state) {
      for (const f of this.state.items) {
        // older servers also listed items lying on a station here (they are drawn from the slot)
        if (this.stationCells.has(`${f.pos[0]},${f.pos[1]}`)) continue;
        const it = itemSprite(f.item);
        items.push({
          tex: it.tex,
          x: f.pos[0] + 0.5,
          y: f.pos[1] + 0.5,
          z: 0.02,
          h: it.h,
          flip: false,
          shade: it.shade,
          shadow: true,
        });
      }
      for (const st of this.state.stations) {
        const n = st.slot.length;
        st.slot.forEach((item, i) => {
          const it = itemSprite(item);
          const off = n > 1 ? (i - (n - 1) / 2) * 0.35 : 0;
          items.push({
            tex: it.tex,
            x: st.pos[0] + 0.5 + off * right[0],
            y: st.pos[1] + 0.5 + off * right[1],
            z: TABLE_TOP,
            h: it.h,
            flip: false,
            shade: it.shade,
            shadow: false,
          });
        });
        if (st.need && st.progress > 0) {
          const [bx, by] = screen(st.pos[0] + 0.5, st.pos[1] + 0.5, 1.5);
          labels.push({
            key: `bar:${st.pos[0]},${st.pos[1]}`,
            text: String(
              Math.min(100, Math.round((st.progress / st.need) * 100)),
            ),
            cls: "bar",
            x: bx,
            y: by,
          });
        }
      }
    }

    this.place(items);
    this.ui.labels(labels);

    if (this.openPos) {
      const kind =
        this.kindByCell.get(`${this.openPos[0]},${this.openPos[1]}`) ?? "";
      // a little slack over the server's reach so the window does not flicker at the edge
      if (!this.inReach(this.openPos, kind, 0.3)) this.closeWindow();
    }
  }

  private hand(
    out: Drawable[],
    hand: PublicItem | null,
    at: [number, number],
    face: [number, number],
  ): void {
    if (!hand) return;
    const it = itemSprite(hand);
    const l = Math.hypot(face[0], face[1]) || 1;
    out.push({
      tex: it.tex,
      x: at[0] + (face[0] / l) * 0.38,
      y: at[1] + (face[1] / l) * 0.38,
      z: 0.45,
      h: Math.min(it.h, 0.55),
      flip: false,
      shade: it.shade,
      shadow: false,
    });
  }

  /** Put the frame's drawables onto pooled sprites; extra pooled ones are hidden. */
  private place(items: Drawable[]): void {
    const iso = this.iso;
    let si = 0;
    let gi = 0;
    for (const d of items) {
      const tex = this.textures.get(d.tex);
      if (!tex) continue;
      const [px, py] = iso.proj(d.x, d.y, d.z);
      const z = iso.depth(d.x, d.y);
      if (d.shadow) {
        const sh = this.shadows[gi] ?? this.newShadow();
        gi++;
        sh.visible = true;
        sh.position.set(px, iso.proj(d.x, d.y, 0)[1]);
        sh.scale.y = iso.squash / 0.5;
        sh.zIndex = z - 0.001;
      }
      const sp = this.pool[si] ?? this.newSprite();
      si++;
      sp.visible = true;
      sp.texture = tex;
      const hpx = iso.height(d.h);
      const k = hpx / tex.height;
      sp.scale.set(d.flip ? -k : k, k);
      sp.tint = grey(d.shade);
      sp.position.set(px, py);
      sp.zIndex = z;
    }
    for (let i = si; i < this.pool.length; i++)
      (this.pool[i] as Sprite).visible = false;
    for (let i = gi; i < this.shadows.length; i++)
      (this.shadows[i] as Graphics).visible = false;
  }

  private newSprite(): Sprite {
    const sp = new Sprite();
    sp.anchor.set(0.5, 1);
    this.entities.addChild(sp);
    this.pool.push(sp);
    return sp;
  }

  private newShadow(): Graphics {
    const g = new Graphics();
    g.ellipse(0, 0, 0.32 * S, 0.32 * S * 0.5).fill({
      color: 0x000000,
      alpha: 0.28,
    });
    this.entities.addChild(g);
    this.shadows.push(g);
    return g;
  }
}

const grey = (v: number): number => {
  const n = Math.max(0, Math.min(255, Math.round(v * 255)));
  return (n << 16) | (n << 8) | n;
};
