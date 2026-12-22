// Typed view of the wasm-bindgen output in /wasm/predictor.js (built by ./build_predictor.sh).

export interface PredictorApi {
  apply(dx: number, dy: number, dash: boolean): number;
  reconcile(
    x: number,
    y: number,
    vx: number,
    vy: number,
    fx: number,
    fy: number,
    dashCd: number,
    dashLeft: number,
    stun: number,
    lastAckSeq: number,
  ): void;
  reset(x: number, y: number): void;
  state(): Float32Array;
}

export interface PredictorModule {
  default(input?: unknown): Promise<unknown>;
  Predictor: new (
    mapText: string,
    tickRate: number,
    x: number,
    y: number,
  ) => PredictorApi;
}

/** Loads the (small, ~80 KB) prediction module; the version token lets the browser cache it. */
export async function loadPredictor(version: string): Promise<PredictorModule> {
  const url = `/wasm/predictor.js?v=${encodeURIComponent(version)}`;
  const mod = (await import(/* webpackIgnore: true */ url)) as PredictorModule;
  await mod.default({
    module_or_path: `/wasm/predictor_bg.wasm?v=${encodeURIComponent(version)}`,
  });
  return mod;
}
