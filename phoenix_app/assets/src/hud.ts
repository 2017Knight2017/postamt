import type { Label } from "./game";
import { digitRow } from "./digits";
import { t, onLang, type Key } from "./i18n";
import {
  CONTAINER_ORDER,
  containerName,
  howTo,
  stationMeta,
  STATION_KINDS,
} from "./stations";
import type {
  GameEvent,
  InspectPayload,
  LobbyPayload,
  MatchState,
  OrderView,
  PublicItem,
  RankRow,
  Settings,
  StationView,
} from "./types";

const SIZES = ["envelope", "s", "m", "l"];
const TYPES = ["normal", "fragile", "heavy"];
const sizeName = (s: string | undefined): string =>
  s && SIZES.includes(s) ? t(`size.${s}` as Key) : (s ?? "");
const typeName = (s: string | undefined): string =>
  s && TYPES.includes(s) ? t(`type.${s}` as Key) : (s ?? "");
type El = HTMLElement;

function h<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  cls = "",
  text = "",
  attrs: Record<string, string> = {},
): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  return e;
}

/** Short name of an item for the hand bar and the station windows. */
function itemName(it: PublicItem): string {
  if (it.kind === "film") return t("item.film");
  if (it.kind === "content")
    return `${typeName(it.type ?? "normal")} ${sizeName(it.size)}`.trim();
  const bits = [
    it.size === "envelope"
      ? t("size.envelope")
      : t("item.box", { size: sizeName(it.size) }),
  ];
  if (it.filled) bits.push(t("item.inside", { n: it.filled }));
  if (it.film) bits.push(t("item.withFilm"));
  bits.push(it.sealed ? t("item.sealed") : t("item.open"));
  return bits.join(", ");
}

function fmtTime(ms: number): string {
  const s = Math.max(0, Math.ceil(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

export interface HudActions {
  start(): void;
  cancelStart(): void;
  updateSettings(patch: Partial<Settings>): Promise<void>;
  /** after the match: stay in the room, back to its lobby */
  backToLobby(): void;
  closeInspect(): void;
  /** leave the room for the site lobby */
  leave(): void;
  /** a button in a station window */
  station(
    pos: [number, number],
    action: "take" | "put" | "work" | "stop",
    args?: Record<string, unknown>,
  ): void;
  inspectHand(): void;
  putDown(): void;
}

export class Hud {
  private root: El;
  private timer = h("div", "timer hidden");
  private orders = h("div", "orders");
  private scores = h("div", "scores");
  private settings = h("div", "settings");
  private startBtn = h("button", "primary");
  private openBtn = h("button", "settings-open hidden");
  private settingsHidden = false;
  private tip = h("div", "tip hidden");
  private handBar = h("div", "handbar hidden");
  private stwin = h("div", "stwin hidden");
  private help = h("div", "help hidden");
  private leaveBtn = h("button", "leave-open");
  private helpBtn = h("button", "help-open");
  private lastState: MatchState | null = null;
  private toasts = h("div", "toasts");
  private overlay = h("div", "overlay hidden");
  private labelLayer = h("div", "labels");
  private labelEls = new Map<string, El>();
  private lobby: LobbyPayload | null = null;
  private you = "";
  private phase: "lobby" | "countdown" | "playing" | "finished" = "lobby";
  private countdownTimer = 0;
  private lastOrdersKey = "";
  private lastScoresKey = "";

  constructor(
    root: El,
    private actions: HudActions,
  ) {
    this.root = root;
    root.replaceChildren(
      this.labelLayer,
      this.timer,
      this.orders,
      this.scores,
      this.settings,
      this.toasts,
      this.tip,
      this.handBar,
      this.stwin,
      this.help,
      this.overlay,
      this.openBtn,
      this.leaveBtn,
      this.helpBtn,
    );
    this.leaveBtn.addEventListener("click", () =>
      this.confirm(
        t("hud.leaveTitle"),
        t("hud.leaveText"),
        () => actions.leave(),
        () => {},
      ),
    );
    this.helpBtn.addEventListener("click", () => this.toggleHelp());
    window.addEventListener("keydown", (e) => this.windowKey(e));
    this.buildHelp();
    this.applyStatic();
    onLang(() => this.relocalize());
    this.openBtn.addEventListener("click", () => this.setSettingsHidden(false));
    this.startBtn.addEventListener("click", () =>
      this.phase === "countdown" ? actions.cancelStart() : actions.start(),
    );
  }

  /** Texts of the fixed buttons (set again whenever the language changes). */
  private applyStatic(): void {
    this.leaveBtn.textContent = t("hud.leave");
    this.helpBtn.textContent = t("hud.help");
    this.openBtn.textContent = t("hud.settings");
    this.startBtn.textContent =
      this.phase === "countdown" ? t("hud.cancel") : t("hud.start");
  }

  /** The language changed while the HUD is on screen: redraw everything that has text. */
  private relocalize(): void {
    this.applyStatic();
    this.renderSettings();
    this.help.replaceChildren();
    this.buildHelp();
    this.lastOrdersKey = this.lastScoresKey = "";
    this.setState(this.lastState);
    this.handKey = "";
    this.renderHand();
    this.renderStation();
    this.relocalizeOverlay?.();
  }

  /** Redraws the dialog that is open (confirm, inspect, results), if there is one. */
  private relocalizeOverlay: (() => void) | null = null;

  setYou(id: string): void {
    this.you = id;
  }

  /** Anyone can fold the settings away; the panel is hidden on its own while a match runs. */
  private setSettingsHidden(hidden: boolean): void {
    this.settingsHidden = hidden;
    this.settings.classList.toggle("hidden", hidden);
    // while a match runs neither the panel nor its button are shown
    this.openBtn.classList.toggle(
      "hidden",
      !hidden || this.phase === "playing",
    );
  }

  setPhase(p: "lobby" | "countdown" | "playing" | "finished"): void {
    const prev = this.phase;
    this.phase = p;
    if (p === "playing" && prev !== "playing") this.setSettingsHidden(true);
    else if (p === "playing") this.openBtn.classList.add("hidden");
    if (p === "lobby" && prev !== "lobby") this.setSettingsHidden(false);
    this.renderSettings();
    if (p !== "playing") this.closeStation();
  }

  // ---- settings panel ---------------------------------------------------------

  setLobby(p: LobbyPayload): void {
    this.lobby = p;
    this.renderSettings();
  }

  private renderSettings(): void {
    const p = this.lobby;
    const box = this.settings;
    box.replaceChildren();
    if (!p) return;
    const owner = p.owner === this.you;
    const s = p.settings;
    const head = h("div", "settings-head");
    const fold = h("button", "link", t("hud.fold"));
    fold.addEventListener("click", () => this.setSettingsHidden(true));
    head.append(h("div", "room-code", t("hud.room", { code: p.code })), fold);
    box.append(head);
    const link = h("button", "link", t("hud.copyLink"));
    link.addEventListener(
      "click",
      () =>
        void navigator.clipboard?.writeText(
          `${location.origin}/?room=${p.code}`,
        ),
    );
    box.append(link);

    const row = (label: string, control: HTMLElement) => {
      const r = h("label", "row");
      r.append(h("span", "", label), control);
      box.append(r);
    };
    const dis = !owner || this.phase !== "lobby";

    const dur = h("input", "", "", {
      type: "number",
      min: "30",
      max: "1800",
      step: "30",
    });
    dur.value = String(s.duration_ms / 1000);
    dur.disabled = dis;
    dur.addEventListener(
      "change",
      () =>
        void this.patch({ duration_ms: Math.round(Number(dur.value) * 1000) }),
    );
    row(t("set.duration"), dur);

    const mx = h("input", "", "", { type: "number", min: "1", max: "16" });
    mx.value = String(s.max_players);
    mx.disabled = dis;
    mx.addEventListener(
      "change",
      () => void this.patch({ max_players: Number(mx.value) }),
    );
    row(t("set.maxPlayers"), mx);

    const map = h("select");
    for (const m of p.maps) map.append(new Option(m, m, false, m === s.map));
    map.disabled = dis;
    map.addEventListener("change", () => {
      const next = map.value;
      this.confirm(
        t("set.sure"),
        t("set.mapChange"),
        () => void this.patch({ map: next }),
        () => (map.value = s.map),
      );
    });
    row(t("set.map"), map);

    // one scale with two pointers: minimum and maximum order level
    const diff = h("div", "range");
    const lo = h("input", "", "", {
      type: "range",
      min: "1",
      max: "4",
      step: "1",
    });
    const hi = h("input", "", "", {
      type: "range",
      min: "1",
      max: "4",
      step: "1",
    });
    lo.value = String(s.difficulty_min);
    hi.value = String(s.difficulty_max);
    lo.disabled = hi.disabled = dis;
    const val = h(
      "span",
      "range-val",
      `${s.difficulty_min}–${s.difficulty_max}`,
    );
    const push = () => {
      let a = Number(lo.value);
      let b = Number(hi.value);
      if (a > b) [a, b] = [b, a];
      val.textContent = `${a}–${b}`;
      void this.patch({ difficulty_min: a, difficulty_max: b });
    };
    lo.addEventListener("change", push);
    hi.addEventListener("change", push);
    diff.append(lo, hi, val);
    row(t("set.difficulty"), diff);

    // time for an order of every level that can appear with the chosen difficulty range
    for (let lvl = s.difficulty_min; lvl <= s.difficulty_max; lvl++) {
      const key = `time_${lvl}` as "time_1" | "time_2" | "time_3" | "time_4";
      const inp = h("input", "", "", {
        type: "number",
        min: "10",
        max: "600",
        step: "5",
      });
      inp.value = String(s[key]);
      inp.disabled = dis;
      inp.addEventListener(
        "change",
        () => void this.patch({ [key]: Number(inp.value) }),
      );
      row(t("set.orderTime", { n: lvl }), inp);
    }

    const pub = h("input", "", "", { type: "checkbox" });
    pub.checked = !s.public;
    pub.disabled = dis;
    pub.addEventListener(
      "change",
      () => void this.patch({ public: !pub.checked }),
    );
    row(t("set.private"), pub);

    const pl = h("div", "players");
    for (const q of p.players)
      pl.append(
        h(
          "div",
          q.id === p.owner ? "owner" : "",
          `${q.nick}${q.id === p.owner ? " ★" : ""}`,
        ),
      );
    box.append(pl);

    if (owner && (this.phase === "lobby" || this.phase === "countdown")) {
      this.startBtn.textContent =
        this.phase === "countdown" ? t("hud.cancel") : t("hud.start");
      box.append(this.startBtn);
    }
  }

  private async patch(change: Partial<Settings>): Promise<void> {
    try {
      await this.actions.updateSettings(change);
    } catch (e) {
      this.toast(e instanceof Error ? e.message : String(e), "bad");
      if (this.lobby) this.renderSettings();
    }
  }

  // ---- match HUD -----------------------------------------------------------------

  setState(s: MatchState | null): void {
    this.lastState = s;
    this.renderHand();
    this.refreshStation();
    if (!s) {
      this.timer.textContent = "";
      this.timer.className = "timer hidden";
      this.orders.replaceChildren();
      this.scores.replaceChildren();
      this.lastOrdersKey = this.lastScoresKey = "";
      return;
    }
    const phase = t(`phase.${s.phase}` as Key);
    this.timer.textContent = `${fmtTime(s.duration - s.t)} · ${phase}`;
    this.timer.className = `timer ${s.phase}`;

    // orders: rebuild only when the list changes, tick the bars every frame
    const key = s.orders.map((o) => o.id).join(",");
    if (key !== this.lastOrdersKey) {
      this.orders.replaceChildren(
        ...[...s.orders]
          .sort((a, b) => a.remaining_ms - b.remaining_ms)
          .map((o) => this.orderCard(o)),
      );
      this.lastOrdersKey = key;
    }
    for (const o of s.orders) {
      const card = this.orders.querySelector<HTMLElement>(
        `[data-id="${o.id}"]`,
      );
      if (!card) continue;
      const frac = Math.max(0, o.remaining_ms / o.total_ms);
      const bar = card.querySelector<HTMLElement>(".fill");
      if (bar) {
        bar.style.width = `${frac * 100}%`;
        bar.className = `fill ${frac < 0.25 ? "low" : ""}`;
      }
      const left = card.querySelector<HTMLElement>(".left");
      if (left) left.textContent = fmtTime(o.remaining_ms);
    }

    const scoreKey = s.scores
      .map((p) => `${p.id}:${p.score}:${p.left}`)
      .join("|");
    if (scoreKey !== this.lastScoresKey) {
      this.scores.replaceChildren(
        ...[...s.scores]
          .sort((a, b) => b.score - a.score)
          .map((p) =>
            h(
              "div",
              `${p.id === this.you ? "me" : ""} ${p.left ? "left" : ""}`,
              `${p.nick}${p.left ? t("scores.left") : ""}: ${p.score}`,
            ),
          ),
      );
      this.lastScoresKey = scoreKey;
    }
  }

  private orderCard(o: OrderView): El {
    const c = h("div", `order lvl${o.level} ${o.urgent ? "urgent" : ""}`, "", {
      "data-id": String(o.id),
    });
    const head = h("div", "head");
    head.append(h("b", "", t("order.head", { id: o.id, level: o.level })));
    if (o.urgent) head.append(h("span", "tag", t("order.urgent")));
    c.append(head);
    const idx = h("div", "line idxline");
    idx.append(h("span", "", t("order.index")), digitRow(String(o.index), 22));
    c.append(idx);
    const things = o.contents
      .map((x) => `${typeName(x.ctype)} ${sizeName(x.size)}`)
      .join(" + ");
    c.append(
      h(
        "div",
        "line",
        `${things} → ${sizeName(o.box)}${o.film ? t("order.film") : ""}`,
      ),
    );
    c.append(
      h(
        "div",
        "line",
        o.weight_limit != null
          ? t("order.limit", { kg: o.weight_limit })
          : t("order.noWeigh"),
      ),
    );
    const bar = h("div", "bar");
    bar.append(h("div", "fill"));
    c.append(bar, h("div", "left"));
    return c;
  }

  // ---- events --------------------------------------------------------------------

  /** Public match events. The player is not interrupted with notices: only what a window shows matters. */
  events(list: GameEvent[]): void {
    for (const e of list) {
      // a sticker was put on: the next parcel needs its own index typed again
      if (
        e.kind === "work_done" &&
        e.player === this.you &&
        e.station === "label"
      ) {
        this.typed = "";
        this.refreshStation(true);
      }
    }
  }

  privateEvent(e: GameEvent): void {
    if (e.kind === "weighed") {
      this.weight = { item: this.slotItemAt("W"), kg: Number(e.weight) };
      this.refreshStation(true);
    }
  }

  /** Errors of lobby actions (settings, start); in a match nothing is announced. */
  toast(text: string, cls: "info" | "good" | "bad"): void {
    const t = h("div", `toast ${cls}`, text);
    this.toasts.append(t);
    while (this.toasts.children.length > 5)
      this.toasts.firstElementChild?.remove();
    setTimeout(() => t.remove(), 3500);
  }

  // ---- overlays --------------------------------------------------------------------

  private show(children: El[]): void {
    // every dialog sits on a dark card so its text stays readable over the game
    const only = children.length === 1 ? children[0] : undefined;
    const card = only?.classList.contains("card") ? only : h("div", "card");
    if (card !== only) card.append(...children);
    this.overlay.replaceChildren(card);
    this.overlay.className = "overlay";
  }

  hideOverlay(): void {
    this.relocalizeOverlay = null;
    this.overlay.className = "overlay hidden";
    this.overlay.replaceChildren();
  }

  countdown(ms: number | null): void {
    clearInterval(this.countdownTimer);
    if (ms == null) {
      this.hideOverlay();
      return;
    }
    const end = performance.now() + ms;
    const big = h("div", "big");
    const card = h("div", "card");
    card.append(big, h("div", "sub", t("countdown.soon")));
    this.show([card]);
    this.overlay.classList.add("passive");
    const tick = () => {
      const left = Math.max(0, Math.ceil((end - performance.now()) / 1000));
      big.textContent = String(left);
      if (left <= 0) clearInterval(this.countdownTimer);
    };
    tick();
    this.countdownTimer = window.setInterval(tick, 200);
  }

  confirm(
    title: string,
    text: string,
    ok: () => void,
    cancel: () => void,
  ): void {
    const yes = h("button", "primary", t("dialog.yes"));
    const no = h("button", "", t("dialog.cancel"));
    this.relocalizeOverlay = () => this.confirm(title, text, ok, cancel);
    yes.addEventListener("click", () => {
      this.hideOverlay();
      ok();
    });
    no.addEventListener("click", () => {
      this.hideOverlay();
      cancel();
    });
    const buttons = h("div", "buttons");
    buttons.append(yes, no);
    this.show([
      h("div", "dialog-title", title),
      h("div", "sub", text),
      buttons,
    ]);
  }

  inspect(p: InspectPayload | null): void {
    if (!p) {
      this.hideOverlay();
      return;
    }
    const table = h("table", "inspect");
    const row = (name: string, req: string, act: string, bad: boolean) => {
      const tr = h("tr", bad ? "mismatch" : "");
      tr.append(h("td", "", name), h("td", "", req), h("td", "", act));
      table.append(tr);
    };
    this.relocalizeOverlay = () => this.inspect(p);
    const head = h("tr");
    head.append(
      h("th", "", ""),
      h("th", "", t("inspect.required")),
      h("th", "", t("inspect.actual")),
    );
    table.append(head);
    const a = p.actual;
    const r = p.required;
    if (!r) {
      row(
        t("inspect.item"),
        "—",
        `${typeName(a.type)} ${sizeName(a.size)}${a.damaged ? t("inspect.damagedTag") : ""}`,
        !!a.damaged,
      );
    } else {
      const names = (xs: { type: string; size: string }[]) =>
        xs.map((x) => `${typeName(x.type)} ${sizeName(x.size)}`).join(" + ");
      row(
        t("inspect.contents"),
        names(r.contents),
        names(a.contents ?? []),
        names(r.contents) !== names(a.contents ?? []),
      );
      const yn = (v: unknown) => (v ? t("word.yes") : t("word.no"));
      row(
        t("inspect.box"),
        sizeName(r.box),
        sizeName(a.box ?? ""),
        r.box !== a.box,
      );
      row(t("inspect.film"), yn(r.film), yn(a.film), r.film && !a.film);
      row(
        t("inspect.weight"),
        r.weight_limit != null
          ? `≤ ${t("word.kg", { n: r.weight_limit })}`
          : t("inspect.notChecked"),
        t("word.kg", { n: a.weight ?? 0 }),
        r.weight_limit != null && (a.weight ?? 0) > r.weight_limit,
      );
      row(
        t("inspect.sticker"),
        String(r.index),
        a.sticker == null ? t("inspect.noSticker") : String(a.sticker),
        a.sticker !== r.index,
      );
      row(
        t("inspect.weighed"),
        r.weigh ? t("word.yes") : t("inspect.notNeeded"),
        yn(a.weighed),
        r.weigh && !a.weighed,
      );
      row(t("inspect.scanner"), t("word.yes"), yn(a.scanned), !a.scanned);
      row(
        t("inspect.state"),
        t("inspect.intact"),
        a.damaged ? t("inspect.damaged") : t("inspect.intact"),
        !!a.damaged,
      );
    }
    const close = h("button", "close-x", "✕", { title: t("inspect.close") });
    close.addEventListener("click", () => this.actions.closeInspect());
    const top = h("div", "dialog-head");
    top.append(h("div", "dialog-title", t("inspect.title")), close);
    this.show([top, table]);
  }

  results(rows: RankRow[]): void {
    this.relocalizeOverlay = () => this.results(rows);
    const table = h("table", "results");
    const head = h("tr");
    head.append(
      h("th", "", "#"),
      h("th", "", t("results.player")),
      h("th", "", t("results.points")),
      h("th", "", t("results.clean")),
    );
    table.append(head);
    for (const r of rows) {
      const tr = h(
        "tr",
        `${r.player === this.you ? "me" : ""} ${r.left ? "left" : ""}`,
      );
      tr.append(
        h("td", "", String(r.place)),
        h("td", "", `${r.nick}${r.left ? t("scores.left") : ""}`),
        h("td", "", String(r.score)),
        h("td", "", String(r.clean)),
      );
      table.append(tr);
    }
    const back = h("button", "", t("results.back"));
    back.addEventListener("click", () => this.actions.leave());
    const stay = h("button", "primary", t("results.continue"));
    stay.addEventListener("click", () => this.actions.backToLobby());
    const buttons = h("div", "buttons");
    buttons.append(back, stay);
    this.show([h("div", "dialog-title", t("results.title")), table, buttons]);
  }

  // ---- hover tip, hand bar and station windows (mouse is the main way to work) ---------------

  /** Tooltip with the name of the station under the mouse. */
  hover(kind: string | null, x: number, y: number): void {
    if (!kind) {
      this.tip.classList.add("hidden");
      return;
    }
    const m = stationMeta(kind);
    this.tip.textContent = m ? `${kind} · ${m.name} — ${m.role}` : kind;
    this.tip.style.borderColor = m?.color ?? "";
    this.tip.classList.remove("hidden");
    this.tip.style.transform = `translate(${x + 14}px, ${y + 16}px)`;
  }

  private openAt: { kind: string; pos: [number, number] } | null = null;
  private reach = true;
  private typed = "";
  private weight: { item: number | null; kg: number } | null = null;
  private winKey = "";
  private handKey = "";
  private confirmTrash = false;
  private bar: HTMLElement | null = null;

  private myHand(): PublicItem | null {
    return this.lastState?.players.find((p) => p.id === this.you)?.hand ?? null;
  }

  private stationView(): StationView | undefined {
    const at = this.openAt;
    return at
      ? this.lastState?.stations.find(
          (s) => s.pos[0] === at.pos[0] && s.pos[1] === at.pos[1],
        )
      : undefined;
  }

  private slotItemAt(_kind: string): number | null {
    return this.stationView()?.slot[0]?.id ?? null;
  }

  openStation(kind: string, pos: [number, number]): void {
    if (this.phase !== "playing") return;
    if (
      !this.openAt ||
      this.openAt.pos[0] !== pos[0] ||
      this.openAt.pos[1] !== pos[1]
    )
      this.confirmTrash = false;
    this.openAt = { kind, pos };
    this.renderStation();
  }

  closeStation(): void {
    this.openAt = null;
    this.confirmTrash = false;
    this.renderStation();
  }

  stationOpen(): boolean {
    return this.openAt !== null;
  }

  /** Whether the player is close enough to the open station (set by the game every frame). */
  setReach(ok: boolean): void {
    if (ok === this.reach) return;
    this.reach = ok;
    this.renderStation();
  }

  private windowKey(e: KeyboardEvent): void {
    const at = this.openAt;
    if (!at || e.repeat || e.ctrlKey || e.metaKey) return;
    if (at.kind === "B") {
      const id = /^[1-5]$/.test(e.key)
        ? CONTAINER_ORDER[Number(e.key) - 1]
        : undefined;
      if (id) this.actions.station(at.pos, "take", { item: id });
    } else if (at.kind === "L") {
      if (/^[0-9]$/.test(e.key) && this.typed.length < 6) {
        this.typed += e.key;
        this.renderStation();
      } else if (e.key === "Backspace") {
        this.typed = this.typed.slice(0, -1);
        this.renderStation();
      } else if (e.key === "Enter" && this.typed.length === 6) {
        this.actions.station(at.pos, "work", { index: Number(this.typed) });
      }
    }
  }

  /** The state changed: redraw the window only when something it shows changed. */
  private refreshStation(force = false): void {
    if (!this.openAt) return;
    const sv = this.stationView();
    const hand = this.myHand();
    const it = (i: PublicItem) => [i.id, i.sealed, i.filled, i.film];
    const key = JSON.stringify([
      sv?.slot.map(it),
      hand && it(hand),
      sv?.stock,
      sv?.worker === this.you,
      this.lastState?.orders.map((o) => o.index),
      this.weight,
    ]);
    if (force || key !== this.winKey) this.renderStation();
    else this.updateBar();
  }

  private updateBar(): void {
    const sv = this.stationView();
    if (!this.bar || !sv?.need) return;
    this.bar.style.width = `${Math.min(100, (sv.progress / sv.need) * 100)}%`;
  }

  private renderStation(): void {
    const at = this.openAt;
    const box = this.stwin;
    this.bar = null;
    if (!at) {
      box.className = "stwin hidden";
      box.replaceChildren();
      this.winKey = "";
      return;
    }
    const sv = this.stationView();
    const hand = this.myHand();
    const slot = sv?.slot ?? [];
    const meta = stationMeta(at.kind);
    const working = sv?.worker === this.you && (sv?.progress ?? 0) > 0;
    this.winKey = JSON.stringify([
      sv?.slot.map((i) => [i.id, i.sealed, i.filled, i.film]),
      hand && [hand.id, hand.sealed, hand.filled, hand.film],
      sv?.stock,
      sv?.worker === this.you,
      this.lastState?.orders.map((o) => o.index),
      this.weight,
    ]);

    box.className = "stwin";
    box.style.borderColor = meta?.color ?? "";
    const head = h("div", "stwin-head");
    const title = h("b", "", `${at.kind} · ${meta?.name ?? at.kind}`);
    title.style.color = meta?.color ?? "";
    const close = h("button", "close-x", "✕", { title: t("win.close") });
    close.addEventListener("click", () => this.closeStation());
    head.append(title, close);
    box.replaceChildren(head, h("div", "stwin-role", meta?.role ?? ""));
    if (!this.reach) box.append(h("div", "stwin-far", t("win.far")));
    box.append(
      h(
        "div",
        "stwin-line",
        t("win.hands", { item: hand ? itemName(hand) : t("win.nothing") }),
      ),
    );

    const btn = (
      label: string,
      fn: () => void,
      enabled = true,
      cls = "",
    ): HTMLButtonElement => {
      const b = h("button", cls, label);
      b.disabled = !enabled || !this.reach;
      b.addEventListener("click", fn);
      return b;
    };
    const row = (...els: El[]) => {
      const r = h("div", "stwin-row");
      r.append(...els);
      box.append(r);
    };
    const act =
      (
        action: "take" | "put" | "work" | "stop",
        args?: Record<string, unknown>,
      ) =>
      () =>
        this.actions.station(at.pos, action, args);
    const table = () =>
      box.append(
        h(
          "div",
          "stwin-line",
          t("win.onStation", {
            items: slot.length
              ? slot.map(itemName).join(" + ")
              : t("win.empty"),
          }),
        ),
      );
    const parcel = slot[0]?.kind === "box" ? slot[0] : null;
    const putBtn = (label = t("win.put")) =>
      btn(
        hand ? t("win.putItem", { label, item: itemName(hand) }) : label,
        act("put"),
        hand !== null,
        "primary",
      );
    const takeBtn = () =>
      btn(t("win.take"), act("take"), slot.length > 0 && hand === null);
    // a started operation cannot be cancelled: it simply runs to the end
    const workBtn = (go: string, can: boolean) =>
      working
        ? btn(t("win.working"), () => {}, false, "primary")
        : btn(go, act("work"), can && hand === null, "primary");
    const progress = () => {
      if (!sv?.need) return;
      const bar = h("div", "stwin-bar");
      const fill = h("div", "fill");
      bar.append(fill);
      this.bar = fill;
      box.append(bar);
      this.updateBar();
    };

    switch (at.kind) {
      case "C": {
        if (slot.length === 0)
          box.append(h("div", "stwin-line", t("win.c.empty")));
        for (const i of slot)
          row(
            btn(
              t("win.c.take", { item: itemName(i) }),
              act("take", { item: i.id }),
              hand === null,
              "primary",
            ),
          );
        break;
      }
      case "B": {
        const stock = sv?.stock ?? {};
        const grid = h("div", "stwin-grid");
        CONTAINER_ORDER.forEach((id, i) => {
          const left = stock[id];
          const b = btn(
            "",
            act("take", { item: id }),
            hand === null && left !== 0,
          );
          b.append(
            h("span", "key", String(i + 1)),
            h("span", "name", containerName(id)),
            h(
              "span",
              "left",
              left == null
                ? ""
                : left > 0
                  ? t("win.b.left", { n: left })
                  : t("win.b.none"),
            ),
          );
          b.classList.add("choice");
          grid.append(b);
        });
        box.append(grid);
        break;
      }
      case "P":
        table();
        row(putBtn(t("win.p.put")), takeBtn());
        row(workBtn(t("win.p.seal"), parcel !== null && !parcel.sealed));
        progress();
        box.append(h("div", "stwin-note", t("win.p.note")));
        break;
      case "W":
      case "S": {
        table();
        row(putBtn(), takeBtn());
        row(
          workBtn(
            at.kind === "W" ? t("win.w.weigh") : t("win.s.scan"),
            parcel?.sealed === true,
          ),
        );
        progress();
        if (
          at.kind === "W" &&
          this.weight &&
          this.weight.item === (slot[0]?.id ?? null)
        )
          box.append(
            h("div", "stwin-line", t("win.weight", { kg: this.weight.kg })),
          );
        if (!parcel?.sealed && slot.length)
          box.append(h("div", "stwin-note", t("win.sealedNeeded")));
        break;
      }
      case "L": {
        table();
        const field = h("div", "idxfield");
        field.append(digitRow(this.typed, 38, 6));
        box.append(h("div", "stwin-line", t("win.l.index")), field);
        const pad = h("div", "keypad");
        for (const d of ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]) {
          const k = h("button", "key-digit");
          k.append(digitRow(d, 26));
          k.addEventListener("click", () => {
            if (this.typed.length < 6) this.typed += d;
            this.renderStation();
          });
          pad.append(k);
        }
        const back = h("button", "key-digit", "⌫");
        back.addEventListener("click", () => {
          this.typed = this.typed.slice(0, -1);
          this.renderStation();
        });
        const clear = h("button", "key-digit", t("win.l.clear"));
        clear.addEventListener("click", () => {
          this.typed = "";
          this.renderStation();
        });
        pad.append(back, clear);
        box.append(pad);
        row(putBtn(), takeBtn());
        row(
          working
            ? btn(t("win.working"), () => {}, false, "primary")
            : btn(
                t("win.l.apply"),
                () =>
                  this.actions.station(at.pos, "work", {
                    index: Number(this.typed),
                  }),
                parcel?.sealed === true &&
                  this.typed.length === 6 &&
                  hand === null,
                "primary",
              ),
        );
        progress();
        break;
      }
      case "O":
        row(putBtn(t("win.o.deliver")));
        box.append(h("div", "stwin-note", t("win.o.note")));
        break;
      case "M": {
        const label = this.confirmTrash
          ? t("win.m.confirm")
          : hand
            ? t("win.m.throw", { item: itemName(hand) })
            : t("win.m.throwHands");
        row(
          btn(
            label,
            () => {
              if (!this.confirmTrash) {
                this.confirmTrash = true;
                this.renderStation();
              } else {
                this.confirmTrash = false;
                this.actions.station(at.pos, "put");
              }
            },
            hand !== null,
            "primary",
          ),
        );
        break;
      }
      default:
        break;
    }
  }

  /** What the player carries, with the buttons that do not depend on a station. */
  private renderHand(): void {
    const hand = this.phase === "playing" ? this.myHand() : null;
    const key = hand
      ? JSON.stringify([hand.id, hand.sealed, hand.filled, hand.film])
      : "";
    if (key === this.handKey) return;
    this.handKey = key;
    const bar = this.handBar;
    if (!hand) {
      bar.className = "handbar hidden";
      bar.replaceChildren();
      return;
    }
    bar.className = "handbar";
    const look = h("button", "", t("hand.inspect"));
    look.addEventListener("click", () => this.actions.inspectHand());
    const drop = h("button", "", t("hand.drop"));
    drop.addEventListener("click", () => this.actions.putDown());
    bar.replaceChildren(
      h("span", "", t("hand.bar", { item: itemName(hand) })),
      ...(hand.kind === "film" ? [] : [look]),
      drop,
    );
  }

  // ---- how to play ------------------------------------------------------------------------

  private buildHelp(): void {
    const close = h("button", "close-x", "✕", { title: t("help.close") });
    close.addEventListener("click", () => this.toggleHelp());
    const head = h("div", "stwin-head");
    head.append(h("b", "", t("help.title")), close);
    const steps = h("ol", "help-steps");
    for (const line of howTo()) steps.append(h("li", "", line));
    const legend = h("div", "help-legend");
    for (const k of STATION_KINDS) {
      const m = stationMeta(k)!;
      const row = h("div", "help-row");
      const tag = h("span", "help-tag", k);
      tag.style.background = m.color;
      row.append(tag, h("span", "", `${m.name} — ${m.role}`));
      legend.append(row);
    }
    this.help.append(head, steps, legend);
  }

  toggleHelp(): void {
    this.help.classList.toggle("hidden");
  }

  // ---- labels (nicks, station letters, progress) --------------------------------------

  labels(list: Label[]): void {
    const seen = new Set<string>();
    for (const l of list) {
      seen.add(l.key);
      let el = this.labelEls.get(l.key);
      if (!el) {
        el = h("div", `label ${l.cls}`);
        this.labelLayer.append(el);
        this.labelEls.set(l.key, el);
      }
      if (el.textContent !== l.text) el.textContent = l.text;
      if (l.color && el.style.borderColor !== l.color)
        el.style.borderColor = l.color;
      el.style.transform = `translate(${l.x}px, ${l.y}px) translate(-50%, -100%)`;
      el.style.display = l.x < -1000 ? "none" : "block";
    }
    for (const [k, el] of this.labelEls) {
      if (!seen.has(k)) {
        el.remove();
        this.labelEls.delete(k);
      }
    }
  }
}
