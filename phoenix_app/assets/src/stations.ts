import { t, type Key } from "./i18n";

/** Station names and colours shared by the hover tip, the station windows and the how-to-play window. */
export interface StationMeta {
  /** Name of the station in the current language. */
  readonly name: string;
  /** What the station is for, in a few words (current language). */
  readonly role: string;
  /** CSS colour of the label; matches the colour of the station in the world. */
  readonly color: string;
}

const COLORS: Record<string, string> = {
  C: "#2a9d8f",
  B: "#c48a3f",
  P: "#b58863",
  W: "#3d8b5f",
  L: "#3b6fb6",
  S: "#6a4c93",
  O: "#e07a2e",
  M: "#8c3b3b",
};

export const STATION_KINDS = Object.keys(COLORS);

/** Meta of a station kind, or undefined for an unknown kind. */
export function stationMeta(kind: string): StationMeta | undefined {
  const color = COLORS[kind];
  if (!color) return undefined;
  return {
    name: t(`station.${kind}.name` as Key),
    role: t(`station.${kind}.role` as Key),
    color,
  };
}

/** Approximate height of each station's model, for picking it with the mouse. */
export const STATION_HEIGHT: Record<string, number> = {
  C: 1.05,
  B: 1.75,
  P: 1.25,
  W: 1.4,
  L: 1.4,
  S: 1.85,
  O: 1.0,
  M: 0.95,
};

export const CONTAINER_ORDER = ["envelope", "s", "m", "l", "film"] as const;

export function containerName(id: string): string {
  return CONTAINER_ORDER.includes(id as (typeof CONTAINER_ORDER)[number])
    ? t(`container.${id}` as Key)
    : id;
}

/** Step by step: how one order is done. */
export function howTo(): string[] {
  return Array.from({ length: 11 }, (_, i) => t(`help.${i}` as Key));
}
