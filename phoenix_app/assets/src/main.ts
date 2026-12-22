import type { Channel, Socket } from "phoenix";
import { Application } from "pixi.js";
import { Hud } from "./hud";
import { Lobby } from "./lobby";
import { connect, humanError, joinChannel, request } from "./net";
import type { JoinInfo, LobbyPayload, Settings } from "./types";
import { Game } from "./game";
import { loadPredictor, type PredictorModule } from "./predictor";
import { loadTextures } from "./textures";
import { getLang, onLang, setLang, t } from "./i18n";

const $ = <T extends HTMLElement>(id: string): T => {
  const e = document.getElementById(id);
  if (!e) throw new Error(`#${id} missing`);
  return e as T;
};

/** The language switcher: one small button in the corner, always on screen. */
function langSwitcher(): void {
  const b = document.createElement("button");
  b.className = "lang-switch";
  const paint = () => {
    b.textContent = t("lang.other");
    b.title = t("lang.title");
  };
  b.addEventListener("click", () => setLang(getLang() === "en" ? "ru" : "en"));
  onLang(paint);
  paint();
  document.body.append(b);
}

async function main(): Promise<void> {
  langSwitcher();
  const socket = connect();
  const preset = new URLSearchParams(location.search).get("room");

  let predictor: PredictorModule | null = null;
  let game: Game | null = null;
  let hud: Hud | null = null;
  let roomCh: Channel | null = null;
  const lobby = new Lobby(
    $("lobby"),
    socket,
    { enter: (code, nick, look) => enterRoom(socket, code, nick, look) },
    preset,
  );

  async function enterRoom(
    sock: Socket,
    code: string,
    nick: string,
    appearance: string,
  ): Promise<void> {
    const { ch, reply } = await joinChannel<JoinInfo>(sock, `room:${code}`, {
      nick,
      appearance,
    });
    roomCh = ch;
    const canvas = $<HTMLCanvasElement>("view");
    const gameEl = $("game");
    lobby.hide();
    gameEl.classList.remove("hidden");
    history.replaceState(null, "", `/?room=${code}`);

    // WebGPU when available, WebGL otherwise (Pixi falls back by itself).
    const app = new Application();
    await app.init({
      canvas,
      preference: "webgpu",
      resizeTo: gameEl,
      backgroundAlpha: 0,
      antialias: true,
      resolution: Math.min(devicePixelRatio || 1, 2),
      autoDensity: true,
    });
    const textures = await loadTextures();
    const version =
      document.querySelector<HTMLMetaElement>('meta[name="wasm-version"]')
        ?.content ?? "dev";
    predictor ??= await loadPredictor(version);

    const thisHud = new Hud($("hud"), {
      start: () =>
        void request(ch, "start").catch((e) =>
          thisHud.toast(humanError(e), "bad"),
        ),
      cancelStart: () =>
        void request(ch, "cancel_start").catch((e) =>
          thisHud.toast(humanError(e), "bad"),
        ),
      updateSettings: async (patch: Partial<Settings>) => {
        try {
          await request(ch, "settings", patch);
        } catch (e) {
          throw new Error(humanError(e), { cause: e });
        }
      },
      backToLobby: () => void backToLobby(),
      closeInspect: () => game?.closeInspect(),
      leave: () => leave(),
      station: (pos, action, args) => game?.stationAction(pos, action, args),
      inspectHand: () => game?.inspectHand(),
      putDown: () => game?.putDown(),
    });
    hud = thisHud;
    thisHud.setYou(reply.you);
    thisHud.setLobby(reply);
    thisHud.setPhase(reply.phase);

    const g = new Game(
      {
        onLobby: (p: LobbyPayload) => thisHud.setLobby(p),
        onCountdown: (ms) => {
          thisHud.setPhase(ms == null ? "lobby" : "countdown");
          thisHud.countdown(ms);
        },
        onMatchStarted: () => {
          thisHud.setPhase("playing");
          thisHud.hideOverlay();
        },
        onState: (s) => thisHud.setState(s),
        onEvents: (e) => thisHud.events(e),
        onPrivateEvent: (e) => thisHud.privateEvent(e),
        onInspect: (p) => thisHud.inspect(p),
        onMatchOver: (rows) => {
          thisHud.setPhase("finished");
          thisHud.results(rows);
        },
        hover: (k, x, y) => thisHud.hover(k, x, y),
        openStation: (k, p) => thisHud.openStation(k, p),
        closeStation: () => thisHud.closeStation(),
        setReach: (ok) => thisHud.setReach(ok),
        toggleHelp: () => thisHud.toggleHelp(),
        labels: (l) => thisHud.labels(l),
      },
      app,
      textures,
      ch,
      reply,
      predictor,
    );
    game = g;
    (window as unknown as { __postamt: unknown }).__postamt = {
      debug: () => g.debug(),
      project: (x: number, y: number, z: number) => g.project(x, y, z),
    };
    g.start();
  }

  async function backToLobby(): Promise<void> {
    if (!roomCh || !hud) return;
    try {
      await request(roomCh, "back_to_lobby");
    } catch (e) {
      // someone else already reset the room: that is fine
      if (!(e instanceof Error) || e.message !== "bad_phase") {
        hud.toast(humanError(e), "bad");
        return;
      }
    }
    hud.hideOverlay();
    hud.setPhase("lobby");
    game?.backToLobby();
  }

  function leave(): void {
    game?.destroy();
    location.assign("/");
  }

  await lobby.show();
}

main().catch((e) => {
  const box = document.getElementById("fatal");
  if (box) {
    box.textContent = t("err.fatal", {
      msg: e instanceof Error ? e.message : String(e),
    });
    box.classList.remove("hidden");
  }
  console.error(e);
});
