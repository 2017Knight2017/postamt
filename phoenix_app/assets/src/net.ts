import { Socket, type Channel } from "phoenix";
import { hasKey, t, type Key } from "./i18n";

const TOKEN_KEY = "postamt.token";

export const getToken = (): string | null => localStorage.getItem(TOKEN_KEY);
export const setToken = (t: string | null): void =>
  t ? localStorage.setItem(TOKEN_KEY, t) : localStorage.removeItem(TOKEN_KEY);

export interface AuthResult {
  token: string;
  user: { id: number; nick: string; total_points: number };
}

/** Register or log in; throws a user-visible message. */
export async function authenticate(
  kind: "login" | "register",
  nick: string,
  password: string,
): Promise<AuthResult> {
  const res = await fetch(`/api/${kind}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ nick, password }),
  });
  const body = (await res.json().catch(() => ({}))) as {
    error?: string;
    fields?: Record<string, string[]>;
  };
  if (res.ok) return body as unknown as AuthResult;
  if (res.status === 429) throw new Error(t("err.tooMany"));
  if (res.status === 401) throw new Error(t("err.badCreds"));
  const first = body.fields ? Object.entries(body.fields)[0] : undefined;
  if (first)
    throw new Error(
      `${first[0] === "password" ? t("err.password") : t("err.nick")}: ${fieldMessage(first[1][0] ?? "")}`,
    );
  throw new Error(t("err.failed"));
}

export function connect(): Socket {
  const proto = location.protocol === "https:" ? "wss" : "ws";
  const token = getToken();
  const socket = new Socket(`${proto}://${location.host}/socket`, {
    params: token ? { token } : {},
  });
  socket.connect();
  return socket;
}

/** Promise wrapper around a channel push. */
export function request<T = unknown>(
  ch: Channel,
  event: string,
  payload: object = {},
): Promise<T> {
  return new Promise((resolve, reject) => {
    ch.push(event, payload, 5000)
      .receive("ok", (r: T) => resolve(r))
      .receive("error", (e: { reason?: string }) =>
        reject(new Error(e?.reason ?? "error")),
      )
      .receive("timeout", () => reject(new Error("timeout")));
  });
}

export function joinChannel<T = unknown>(
  socket: Socket,
  topic: string,
  params: object,
): Promise<{ ch: Channel; reply: T }> {
  return new Promise((resolve, reject) => {
    const ch = socket.channel(topic, params);
    ch.join()
      .receive("ok", (reply: T) => resolve({ ch, reply }))
      .receive("error", (e: { reason?: string }) =>
        reject(new Error(e?.reason ?? "error")),
      )
      .receive("timeout", () => reject(new Error("timeout")));
  });
}

/** A validation message from the server: a code of ours or a stock Ecto text. */
function fieldMessage(msg: string): string {
  const code = `err.${msg}`;
  if (hasKey(code)) return t(code);
  const len = /^should be (at least|at most) (\d+) character/.exec(msg);
  if (len)
    return t(len[1] === "at least" ? "err.lenMin" : "err.lenMax", {
      n: len[2] ?? "",
    });
  if (msg === "can't be blank") return t("err.blank");
  if (msg === "has invalid format") return t("err.format");
  return msg;
}

/** The text for an error code the server sent (or a client-side one). */
export function humanError(e: unknown): string {
  const msg = e instanceof Error ? e.message : String(e);
  if (msg.startsWith("{:invalid_map")) return t("err.invalidMap", { msg });
  const key = `err.${msg}`;
  return hasKey(key) ? t(key as Key) : t("err.generic", { msg });
}
