# physics-nif

A Rustler NIF (`rustler 0.38.0`) on top of `physics-core`. One world (`World`) per room lives
in a Rustler resource inside the state of the room's GenServer; when the room crashes, the resource is released on its own.
Elixir wrapper: `PhoenixApp.Physics.Native` (raw functions) and `PhoenixApp.Physics.Nif` (the `PhoenixApp.Physics` behaviour).

Units: map cells (x — east, y — south), seconds. One `step` = one tick of `dt = 1/TICK_RATE`.

| function | arguments | result |
|---|---|---|
| `load_map/2` | map text, max_players (1–16) | `{:ok, json}` (rows, width, height, inside, stations, spawn_cells, max_players) / `{:error, {:invalid_map, detail}}` / `{:error, "bad_max_players"}` |
| `new_world/4` | map, max_players, seed, dt | `{:ok, world}` / `{:error, …}` |
| `add_body/2` | world, id | `{:ok, body}` / `{:error, "room_full" \| "player_exists" \| "no_free_spawn"}` |
| `remove_body/2` | world, id | `{:ok, removed?}` |
| `step/2` | world, `[{id, seq, dx, dy, dash}]` | `{:ok, {tick, [body], [event]}}` |
| `destroy/1` | world | `:ok` (the world is released at once) |

`body` = `{id, x, y, vx, vy, fx, fy, dash_cd, stun, dash_left, ack}`; events are `{:bump, a, b}` and `{:strong_hit, id, speed}`.
A player may send one command per tick; a player without a command continues with the last input; a `seq` not greater than the accepted one is ignored;
`dash` is a single impulse. The physics knows nothing about items and order rules: that is Phoenix logic.

A step takes about 65 µs (100 rooms x 4 players), so the normal scheduler is used, not a dirty one.
No `unsafe`: a panic in Rust becomes an Elixir exception, not a VM crash.
