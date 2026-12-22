//! Client-side prediction for the browser: the very same movement step as the server
//! (`postamt_core::sim::step`), wrapped for wasm-bindgen. No rendering, no GPU.
//! Build: `./build_predictor.sh` (output goes to phoenix_app/priv/static/wasm/).

#[cfg(target_arch = "wasm32")]
mod wasm {
    use postamt_core::predict::{Predictor as Core, ServerBody};
    use postamt_core::{GameMap, Input};
    use wasm_bindgen::prelude::*;

    #[wasm_bindgen]
    pub struct Predictor {
        inner: Core,
    }

    #[wasm_bindgen]
    impl Predictor {
        #[wasm_bindgen(constructor)]
        pub fn new(map_text: &str, tick_rate: f32, x: f32, y: f32) -> Result<Predictor, JsValue> {
            let map = GameMap::parse(map_text, 1).map_err(|e| JsValue::from_str(&e.to_string()))?;
            Ok(Predictor {
                inner: Core::new(map, tick_rate, x, y),
            })
        }

        /// Apply one local input now; returns its sequence number (sent to the server).
        pub fn apply(&mut self, dx: f32, dy: f32, dash: bool) -> f64 {
            self.inner.apply(Input { dx, dy, dash }) as f64
        }

        #[allow(clippy::too_many_arguments)]
        pub fn reconcile(
            &mut self,
            x: f32,
            y: f32,
            vx: f32,
            vy: f32,
            fx: f32,
            fy: f32,
            dash_cd: f32,
            dash_left: f32,
            stun: f32,
            last_ack_seq: f64,
        ) {
            self.inner.reconcile(
                ServerBody {
                    x,
                    y,
                    vx,
                    vy,
                    fx,
                    fy,
                    dash_cd,
                    dash_left,
                    stun,
                },
                last_ack_seq as u64,
            );
        }

        pub fn reset(&mut self, x: f32, y: f32) {
            self.inner.reset(x, y);
        }

        /// `[x, y, vx, vy, fx, fy, dash_cd, stun]`
        pub fn state(&self) -> Vec<f32> {
            let b = self.inner.body();
            vec![b.x, b.y, b.vx, b.vy, b.fx, b.fy, b.dash_cd, b.stun]
        }
    }
}
