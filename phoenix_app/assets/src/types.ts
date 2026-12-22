// Wire types shared with the Phoenix channels (see lib/phoenix_app/game/*.ex).

export type Size = "envelope" | "s" | "m" | "l";
export type ItemKind = "content" | "box" | "film";
export type Character = "jack" | "mike" | "zombie" | "emma";

export interface PublicItem {
  id: number;
  kind: ItemKind;
  size?: Size;
  type?: "normal" | "fragile" | "heavy";
  sealed?: boolean;
  film?: boolean;
  filled?: number;
}

export interface Settings {
  duration_ms: number;
  max_players: number;
  map: string;
  difficulty_min: number;
  difficulty_max: number;
  time_1: number;
  time_2: number;
  time_3: number;
  time_4: number;
  public: boolean;
}

export interface LobbyPlayer {
  id: string;
  nick: string;
  appearance: string;
}

export interface LobbyPayload {
  code: string;
  owner: string;
  settings: Settings;
  maps: string[];
  players: LobbyPlayer[];
}

export interface StationInfo {
  x: number;
  y: number;
  access: [number, number][];
}

export interface MapInfo {
  rows: string[];
  inside: boolean[][];
  width: number;
  height: number;
  stations: Record<string, StationInfo[]>;
}

export interface JoinInfo extends LobbyPayload {
  phase: "lobby" | "countdown" | "playing" | "finished";
  map: MapInfo;
  you: string;
  bodies: Record<string, number | string>[];
}

/** Body as sent by the match snapshot. */
export interface NetPlayer {
  id: string;
  nick: string;
  appearance: string;
  x: number;
  y: number;
  vx: number;
  vy: number;
  fx: number;
  fy: number;
  hand: PublicItem | null;
  score: number;
  streak: number;
  dash_cd: number;
  dash_left: number;
  stun: number;
  inspecting: boolean;
}

export interface OrderView {
  id: number;
  level: number;
  urgent: boolean;
  contents: { size: Size; ctype: string }[];
  box: Size;
  film: boolean;
  weight_limit: number | null;
  index: number;
  remaining_ms: number;
  total_ms: number;
  counter: [number, number];
}

export interface StationView {
  pos: [number, number];
  kind: string;
  slot: PublicItem[];
  progress: number;
  need: number | null;
  worker: string | null;
  stock: Record<string, number> | null;
}

export interface MatchState {
  t: number;
  duration: number;
  phase: "warmup" | "flow" | "chaos";
  players: NetPlayer[];
  scores: { id: string; nick: string; score: number; left: boolean }[];
  items: { pos: [number, number]; item: PublicItem }[];
  stations: StationView[];
  orders: OrderView[];
  acks: Record<string, number>;
}

/** Lobby-phase state: raw physics bodies. */
export interface LobbyState {
  t: 0;
  players: Record<string, number | string>[];
  acks: Record<string, number>;
}

export interface GameEvent {
  kind: string;
  [k: string]: unknown;
}

export interface InspectPayload {
  item: number;
  actual: {
    box?: Size;
    contents?: { type: string; size: Size }[];
    weight?: number;
    sticker?: number | null;
    film?: boolean;
    sealed?: boolean;
    weighed?: boolean;
    scanned?: boolean;
    damaged?: boolean;
    type?: string;
    size?: Size;
  };
  required: null | {
    box: Size;
    contents: { type: string; size: Size }[];
    weight_limit: number | null;
    index: number;
    film: boolean;
    weigh: boolean;
  };
}

export interface RankRow {
  place: number;
  player: string;
  nick: string;
  score: number;
  clean: number;
  left: boolean;
}
