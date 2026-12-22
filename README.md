<h1 align="center">Postamt</h1>

<p align="center">
  <img src="assets/gameplay.png" alt="Gameplay" height=370>
</p>

A multiplayer browser game about postal orders (design document: `docs/Postamt_Design_Document.md`). Rendered with PixiJS: WebGPU, with an automatic fallback to WebGL when it is missing. The interface is available in English and Russian (switcher in the top-right corner; the first visit follows the browser language).

```
crates/postamt-core        .map format, deterministic movement step, prediction/reconciliation (shared Rust crate)
crates/physics-core        pure logic of a room's physical world (no network, no NIF)
crates/physics-nif         Rustler NIF on top of physics-core: one world per room inside the BEAM (API: crates/physics-nif/README.md)
crates/predictor-wasm      movement prediction for the browser: the same step as on the server, ~80 KB of Wasm
phoenix_app       Phoenix 1.8: rooms (GenServer), Presence, channels, match rules, physics through the NIF
phoenix_app/assets  TypeScript + PixiJS 8.23.0 client (Bun), served by Phoenix as static files
maps/test.map              reference map (a copy lives in phoenix_app/priv/maps)
docker-compose.yml         postgres, phoenix
```

Two services: Phoenix and PostgreSQL.

## Running

<p align="center">
  <img src="assets/main_menu.png" alt="Main Menu" height=370>
</p>

With compose (the phoenix build context is the repository root, where the shared crates live):

```
docker compose up --build        # http://localhost:4000
```

Locally without Docker (needs Rust 1.100.1 with the wasm32-unknown-unknown target, the same wasm-bindgen-cli version as in Cargo.lock, Elixir, Bun, PostgreSQL):

```
./build_predictor.sh             # prediction Wasm -> phoenix_app/priv/static/wasm/
cd phoenix_app
mix deps.get && mix ecto.create  # the physics NIF is built automatically
mix assets.setup && mix assets.build
mix phx.server                   # http://localhost:4000
```

## Checks

<p align="center">
  <img src="assets/lobby.png" alt="Lobby" height=370>
</p>

```
cargo test --workspace && cargo clippy --workspace --all-targets -- -D warnings
cargo clippy -p predictor_wasm --target wasm32-unknown-unknown -- -D warnings
cd phoenix_app && mix precommit          # the tests start the physics inside the BEAM
mix test --include load                           # load test: 100 rooms x 4 players
cd assets && bun lint && bun check && bun run i18n:check
```

Physics is checked with a golden scenario (`test/fixtures/physics_golden.json`), with properties in Rust (`cargo test -p physics-core`) and with the load test. `bun run i18n:check` verifies that the English and Russian dictionaries have the same keys and placeholders.

## Controls

Everything at a station is done with the mouse: hover a station to see its name, click it to open its window (you must stand within 1.5 cells of it), click an item on the floor to pick it up.
WASD — walk (relative to the camera), Space — dash (4 s cooldown), ←/→ — rotate the camera, ↑/↓ or the mouse wheel — tilt and zoom, E — quick action at the station in front of you, H — help, Esc — close a window.
Cycle: B (container) → P (put the box on the table, bring the contents from C and put them in the box, film for fragile things, seal) → W (when the order has a weight limit) → L (type the six-digit index of the order) → S → O.

## License

Postamt is licensed under **MIT License**.

Sprites of characters and items are taken from [Kenney.nl](https://kenney.nl/) and licensed under **Creative Commons Zero License**
