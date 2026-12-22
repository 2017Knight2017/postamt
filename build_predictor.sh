#!/bin/sh
# Builds the prediction module for the browser into the Phoenix static dir.
# Needs: rustup target add wasm32-unknown-unknown; cargo install wasm-bindgen-cli
# (version must equal the wasm-bindgen crate version in Cargo.lock).
set -eu
cd "$(dirname "$0")"
cargo build -p predictor_wasm --target wasm32-unknown-unknown --release
wasm-bindgen --target web --out-dir phoenix_app/priv/static/wasm --out-name predictor \
  "${CARGO_TARGET_DIR:-target}/wasm32-unknown-unknown/release/predictor_wasm.wasm"
echo "predictor built into phoenix_app/priv/static/wasm/"
