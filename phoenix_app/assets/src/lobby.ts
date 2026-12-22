import type { Channel, Socket } from "phoenix";
import { CHARACTERS } from "./sprites";
import {
  authenticate,
  humanError,
  joinChannel,
  request,
  setToken,
} from "./net";
import { onLang, t } from "./i18n";

interface BoardRow {
  place: number;
  nick: string;
  points: number;
}

interface LobbyReply {
  user: { nick: string; total_points: number } | null;
  leaderboard: BoardRow[];
}

export interface LobbyHandlers {
  /** Enter the room with this code; throws (with a user-visible message) on failure. */
  enter(code: string, nick: string, appearance: string): Promise<void>;
}

const NICK_KEY = "postamt.nick";
const LOOK_KEY = "postamt.look";

function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  cls = "",
  text = "",
): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  return e;
}

/** The lobby widget: nick, look, room code, join/create buttons, leaderboard. */
export class Lobby {
  private ch: Channel | null = null;
  private error = el("div", "error");
  private nick = el("input");
  private code = el("input");
  private look: string = CHARACTERS[0];
  private buttons: HTMLButtonElement[] = [];
  private board = el("div", "board");
  private user: LobbyReply["user"] = null;

  constructor(
    private root: HTMLElement,
    private socket: Socket,
    private handlers: LobbyHandlers,
    private presetCode: string | null,
  ) {
    // the language switcher redraws the lobby, keeping what was typed
    onLang(() => {
      if (this.root.classList.contains("hidden")) return;
      this.presetCode = this.code.value;
      const typed = this.nick.value;
      this.ch?.leave();
      this.ch = null;
      void this.show().then(() => {
        if (!this.nick.readOnly) this.nick.value = typed;
      });
    });
  }

  async show(): Promise<void> {
    this.root.className = "lobby";
    this.root.replaceChildren();
    this.nick.type = "text";
    this.nick.maxLength = 16;
    this.nick.placeholder = t("lobby.nick");
    this.nick.value = localStorage.getItem(NICK_KEY) ?? "";
    this.code.type = "text";
    this.code.maxLength = 8;
    this.code.placeholder = t("lobby.code");
    this.code.value = this.presetCode ?? "";
    this.look = localStorage.getItem(LOOK_KEY) ?? CHARACTERS[0];

    const widget = el("div", "widget");
    widget.append(el("h1", "", "Postamt"));
    widget.append(this.nick, this.looks(), this.code);

    const join = el("button", "primary", t("lobby.join"));
    const create = el("button", "", t("lobby.create"));
    join.addEventListener("click", () => void this.go("find"));
    create.addEventListener("click", () => void this.go("create"));
    this.buttons = [join, create];
    const row = el("div", "buttons");
    row.append(join, create);
    widget.append(row, this.error);

    widget.append(this.authBlock());

    this.board.replaceChildren(el("h2", "", t("lobby.board")));
    this.board.className = "board";

    this.root.append(widget, this.board);
    const { ch, reply } = await joinChannel<LobbyReply>(
      this.socket,
      "lobby",
      {},
    );
    this.ch = ch;
    this.user = reply.user;
    this.renderBoard(reply.leaderboard);
    ch.on("leaderboard", (p: { rows: BoardRow[] }) => this.renderBoard(p.rows));
    if (reply.user) {
      this.nick.value = reply.user.nick;
      this.nick.readOnly = true;
      this.root.querySelector(".auth")?.replaceWith(this.authBlock());
    }
  }

  private authBlock(): HTMLElement {
    const box = el("div", "auth");
    if (this.user) {
      const who = el(
        "div",
        "who",
        `${this.user.nick} · ${t("lobby.points", { n: this.user.total_points })}`,
      );
      const out = el("button", "ghost", t("lobby.logout"));
      out.addEventListener("click", () => this.reloadWithToken(null));
      box.append(who, out);
      return box;
    }
    const form = el("div", "authform hidden");
    const nick = el("input");
    nick.placeholder = t("lobby.accountNick");
    nick.maxLength = 16;
    const pass = el("input");
    pass.type = "password";
    pass.placeholder = t("lobby.password");
    pass.maxLength = 72;
    const err = el("div", "error");
    const submit = el("button", "primary", "");
    let kind: "login" | "register" = "login";
    const open = (k: "login" | "register") => {
      kind = k;
      submit.textContent =
        k === "login" ? t("lobby.login") : t("lobby.register");
      form.classList.remove("hidden");
      err.textContent = "";
      nick.focus();
    };
    const run = async () => {
      submit.disabled = true;
      try {
        const r = await authenticate(kind, nick.value, pass.value);
        this.reloadWithToken(r.token);
      } catch (e) {
        err.textContent = e instanceof Error ? e.message : String(e);
        submit.disabled = false;
      }
    };
    submit.addEventListener("click", () => void run());
    pass.addEventListener("keydown", (e) => {
      if (e.key === "Enter") void run();
    });
    form.append(nick, pass, submit, err);
    const row = el("div", "buttons");
    for (const [k, label] of [
      ["login", t("lobby.login")],
      ["register", t("lobby.register")],
    ] as const) {
      const b = el("button", "ghost", label);
      b.addEventListener("click", () => open(k));
      row.append(b);
    }
    box.append(row, form);
    return box;
  }

  /** The socket carries the token from connect time, so switching account = fresh page. */
  private reloadWithToken(token: string | null): void {
    setToken(token);
    // close the old session explicitly so the server drops it from the online list at once
    this.ch?.leave();
    this.socket.disconnect();
    setTimeout(() => location.reload(), 150);
  }

  private renderBoard(rows: BoardRow[]): void {
    this.board.replaceChildren(el("h2", "", t("lobby.board")));
    if (rows.length === 0) {
      this.board.append(el("div", "empty", t("lobby.boardEmpty")));
      return;
    }
    const list = el("ol", "rows");
    for (const r of rows) {
      const li = el("li", r.nick === this.user?.nick ? "me" : "");
      li.append(
        el("span", "pl", String(r.place)),
        el("span", "nk", r.nick),
        el("span", "pt", String(r.points)),
      );
      list.append(li);
    }
    this.board.append(list);
  }

  hide(): void {
    this.root.className = "lobby hidden";
    this.ch?.leave();
    this.ch = null;
  }

  private looks(): HTMLElement {
    const wrap = el("div", "looks");
    const refresh = () => {
      for (const b of wrap.querySelectorAll("button"))
        b.classList.toggle("active", b.dataset["look"] === this.look);
    };
    for (const who of CHARACTERS) {
      const b = el("button", "look");
      b.type = "button";
      b.dataset["look"] = who;
      const img = el("img");
      img.src = `/sprites/${who}_front_idle.png`;
      img.alt = who;
      b.append(img);
      b.addEventListener("click", () => {
        this.look = who;
        refresh();
      });
      wrap.append(b);
    }
    queueMicrotask(refresh);
    return wrap;
  }

  private async go(kind: "find" | "create"): Promise<void> {
    this.error.textContent = "";
    const nick = this.nick.value.trim();
    if (!nick) {
      this.error.textContent = humanError(new Error("bad_nick"));
      return;
    }
    if (!this.ch) return;
    for (const b of this.buttons) b.disabled = true;
    try {
      let code: string;
      if (kind === "create") {
        const r = await request<{ code: string }>(this.ch, "create_room", {
          nick,
          appearance: this.look,
        });
        code = r.code;
      } else {
        const r = await request<{ code: string }>(this.ch, "find_room", {
          code: this.code.value.trim(),
        });
        code = r.code;
      }
      localStorage.setItem(NICK_KEY, nick);
      localStorage.setItem(LOOK_KEY, this.look);
      await this.handlers.enter(code, nick, this.look);
    } catch (e) {
      this.error.textContent = humanError(e);
    } finally {
      for (const b of this.buttons) b.disabled = false;
    }
  }
}
