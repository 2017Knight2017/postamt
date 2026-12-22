Postamt is a multiplayer, competitive browser game in which several players fulfil orders for parcels at a post office. During a match the players can get in each other's way. The player with the most points at the end of the match wins.
## Visual style
The main reference is Paper Mario: The Origami King. All stations, tables and walls are three-dimensional and coloured (every station has its own colour) against a blue sky; all characters and objects are 2D sprites that always face the player. A character's sprite may change with its physical rotation relative to the camera. The camera follows the player smoothly, is tilted down by 45 degrees and looks from south to north.
## Platform requirements
The game runs in the browser only. Rendering goes through PixiJS: WebGPU has priority if it is available (`navigator.gpu` exists and `requestAdapter()` returned an adapter); otherwise the client switches to WebGL automatically. The "Browser not supported" screen is shown only when both modes are unavailable (no WebGPU and no WebGL) or when the Wasm prediction module fails to load. The check runs on the first page load, before the lobby is shown.
## Languages
The interface is available in English and Russian. A switcher (a small button in the top-right corner, visible in the lobby and in a room) changes the language at once, without reloading the page and without leaving the room. On the first visit the language follows the browser (Russian for Russian browsers, English otherwise); the choice is remembered in the browser. Only text that the player sees is localized: texts, buttons, errors and the help. Server messages are codes (for example `room_full`, `nick_taken`) that the client turns into text in the current language. The text of the game, code comments and internal logs are not part of the localization.
## Lobby
On entering the site the user sees the lobby. In its centre there is a widget where the user can enter a nick, choose the look of the character and type the code of the desired room. At the bottom of the widget there are the buttons "Join a room" and "Create a room", and for a user who is not logged in, below them, the buttons "Log in" and "Register". If the code is empty, the player joins a random public room out of 10, the one with the fewest players; if no room with the entered code exists, an error is shown below the buttons.

The lobby also shows a leaderboard: the ten accounts that are online right now with the most total points of all time. Every entry shows the place, the nick and the total points. "Online" means that the account has an active session (in the lobby or in a match). Guests (users who are not logged in) do not take part in the leaderboard and do not accumulate total points. The leaderboard updates without reloading the page.
## Creating a room
When a room is created, its author is moved onto the map and can walk around the game world. The room code appears in the URL, and other users can type it in the lobby to join. The room configuration is taken from the author's account settings or is the default one. In the top-right corner of the screen of every player in the room there is a list of the settings of this room, but only the author can change it. If the author leaves, the rights pass to a random player in the room, or the room is deleted if nobody is left. The settings are:
1. match time (3:00 minutes by default)
2. maximum players (4 by default)
3. map (test.map by default; changing it shows an "Are you sure?" card. If agreed, the map changes and all players spawn again by the spawn rules of the section "Map format")
4. order difficulty (1 to 4 by default; set with one scale with a pointer for the minimum and one for the maximum; the level of every new order is chosen at random from this range; the levels are described in the section "Orders and match phases")
   - for every affected difficulty level (from the chosen minimum to the maximum) the field "Order time, lvl N, s" is shown (60 / 75 / 90 / 100 s by default; 10 to 600 s); the time limit of urgent orders is 40% shorter than this value.
Below the list of settings the author has the button "Start match". Pressing it starts a 10-second timer and the button turns into "Cancel". When the timer runs out, the match starts.
5. private (always yes when a room is created, regardless of the settings of the author's account; if yes, nobody can join the room without typing its code by hand)
## Map format
All maps are stored in the custom ".map" format. The format is:
- `_` — empty floor (a walkable cell)
- `D` — wall
- `C` — place where customers arrive (order counters; the only object that stands outside the walls)
- `B` — packaging store (boxes, film, envelopes)
- `P` — packing table (wrap, put in, seal)
- `W` — scale / meter
- `L` — labelling and sealing station (stickers, indexes, where a sticker can be swapped)
- `S` — central scanner / sorting hub (the common bottleneck)
- `O` — outlet window / belt (handing in finished parcels)
- `M` — trash chute / reject zone
An example of a valid map:
```
__________________
__________________
_____DDDDDDDDDDD__
____CD__B___W__D__
__DDDD_________D__
__D___P_____L__D__
__D____________D__
__D_____S______DC_
__D______M_____D__
__D___L_____P__D__
__D____________D__
_CD___W___B____D__
__D___O_____O__D__
__D_________DDDD__
__DDDDDDDDDDD_____
__________C_______
__________________
```
### Map rules
- The map is rectangular: all rows have the same length.
- The game area is everything inside a closed contour of walls `D`. Cells outside the contour are not walkable and are not part of the game area. The only object that may stand outside is `C`; anything else outside is only `_` as filler.
- Every `C` is separated from the game area by exactly one wall cell in a straight line (horizontal or vertical). This wall works as a counter: the customer stands behind it at `C` and lays out the contents of the parcel, and the player interacts with `C` from the floor cell opposite, across one wall cell.
- All stations except `C` are inside the game area and reachable for the player (there are no isolated regions).
- The map has at least one each of `B`, `P`, `W`, `L`, `S`, `O`, `M` and at least one `C`.
- Spawn: a player appears on a random free cell `_` inside the game area that touches a wall `D` by a side. Two players never appear on the same cell; there must be at least as many such cells on the map as the maximum number of players.
## Course of a match
### 1. Core loop
A match lasts a fixed time (3:00 by default, set by the room author) and is divided into three phases of a growing stream of orders and chaos (see "Orders and match phases"). There is one mode — every player for themselves, no teams. A player earns points for correctly prepared and timely sent parcels, loses them for mistakes, rejects and expired orders, and may also slow down or knock off the pace of the opponents.

The basic cycle of handling one order:
1. **Taking the order (`C`):** a customer appears at the receiving point (`C`), sets the requirements of the parcel (type/fragility, weight/size limit, direction/index, deadline/priority) and brings the contents, which they lay out on the counter. The order goes into the common list that all players see at once.
2. **Selecting and packing (`B` → `P`):** the player takes the contents at `C`, picks a suitable container (`B`), then wraps, puts in and seals the parcel at the packing table (`P`).
3. **Checking and labelling (`W` / `L`):** weighs/checks the norms (`W`) and sticks the correct label/seal (`L`).
4. **Sorting and sending (`S` → `O`):** passes it through the scanner/sorting hub (`S`) and hands it in at the outlet window/belt (`O`).
### 2. Orders and match phases
**Common pool.** Orders are common: every order is visible to all players from the moment it appears until it is closed or expires. The list of orders with their requirements and remaining time is always shown in the HUD. An order is not tied to a player: the points go to whoever hands a suitable parcel in at `O`. The contents that the customer brought lie on the counter `C` and any player can take them; after that the parcel is an ordinary item that can be carried, handed over and intercepted.

**Order parameters:**
- contents: normal, fragile or heavy; size — document / S / M / L (a document is packed in an envelope, the rest in a box of the matching size; fragile things also need film);
- weight limit (checked at `W`);
- direction index — a six-digit number (100000 to 999999) that is typed and stuck at `L`; the digits are drawn with strokes on a lattice of two squares with diagonals (0–8 after the customer's sample, 9 drawn as an upside-down 6);
- deadline and priority: urgent orders are marked in the list, their deadline is 40% shorter and their points are multiplied by 1.5.

**Difficulty levels:**

| Level | Contents | Steps | Base time |
| ----- | -------- | ----- | --------- |
| 1 | document or S, normal | `P` → `L` → `S` → `O` (no weighing) | 60 s |
| 2 | S/M, normal, with a weight limit | + check at `W` | 75 s |
| 3 | M/L, fragile | + film at `P`; damage from falls and strong collisions | 90 s |
| 4 | compound order: 2 items in one parcel, fragile, strict weight limit | all steps | 100 s |

**Order appearance.** A new order appears at a random free `C`; its level is chosen at random from the range set in the room settings. The first order appears right at the start of the match. There can be at most "number of players + 2" active orders at once and no more than the number of free `C`; when the limit is reached, a new order is postponed.

**Match phases:**

| Phase | Part of the match | Interval between orders | Share of urgent |
| ----- | ----------------- | ----------------------- | --------------- |
| Warm-up | 0–25% | 20 s | 10% |
| Flow | 25–75% | 14 s | 20% |
| Chaos | 75–100% | 9 s | 35% |

The intervals are given for 4 players and scale in inverse proportion to the number of players (but are never shorter than 3 s), so that there are enough orders on maps for 16 players. The phase boundaries are counted from the share of elapsed time, so they suit any match length.

**Duration of operations:** `P` — 3 s (film — 2 s more), `W` — 2 s, `L` — 2 s, `S` — 3 s, inspecting a parcel — 0.7 s. All numbers in this section and in the scoring section are starting values for balancing with playtests.
### 3. Basic controls and interaction
- **Movement and collisions:** movement in 8 directions (WASD) with light inertia and body physics. Players can push each other, "squeeze" through and take over bottlenecks. The default camera angle is 45 degrees. The down arrow moves the camera closer and lowers the angle by 5 degrees (minimum 30), the up arrow moves it away and raises the angle by 5 degrees (maximum 60); the mouse wheel does the same (forward — closer and lower, back — farther and higher); the left and right arrows rotate the camera by 45 degrees to another side of the world.
- **Take / Put / Hand over:** one action key (`E`) for picking items up, putting them on tables/belts/scales and handing them straight to another player who stands nearby.
- **Inspecting a parcel (hold `E`):** if the player holds a parcel, holding `E` opens a window with its parameters: the requirements of the order next to the actual values (type, size, weight, index on the sticker, state of the packing and damage). Differences are highlighted, which is how sabotage is found (a swapped index, hidden damage, overweight). The index, the actual weight and hidden damage are not visible on the sprite of the parcel; they can only be learned by inspecting it. While the window is open the game is not paused, but the player cannot move or act except to close the window (`E` again or `Esc`), so they can be pushed aside or overtaken.
- **Working at a station (main way — the mouse):** hovering a station shows its name and purpose (there are no permanent labels on the map). Clicking an item on the floor picks it up (if the player is near and their hands are free). Clicking a station opens its window: at `C` a list of the contents with "Take" buttons; at `B` a choice of container (boxes S/M/L, envelope, film with the stock left); at `P`, `W`, `L`, `S` the buttons "Put from hands", "Take from the station" and the operations ("Seal", "Weigh", "Stick the index", "Scan") with a progress bar; at `O` — "Hand in the parcel"; at `M` — "Throw away" with a confirmation. At `L` the index is typed in the window with digit buttons (or from the keyboard). The player can act only when standing within 1.5 cells of the station (2.5 for `C`, since it is behind a wall); the window does not open for a distant station and closes when the player walks away from it. The window also closes with `Esc`, with the ✕ button or by clicking an empty place. A started operation cannot be cancelled and runs to the end (walking away interrupts `W` and `L`). There are no game notifications (pop-up messages): the state is visible in the station windows. Under the screen the game shows what the player holds, with the buttons "Inspect" and "Put on the floor". The `E` key stays as a quick variant: a tap at the station in front of the player opens its window or performs the action, holding it starts work or an inspection. The operations `W` and `L` are interrupted if the player walks away from the station, while `P` and `S` are paused. Every station holds one item: while an item lies on it (even somebody else's), the station cannot be used until the item is removed.
- **Dash / Bump:** a short impulse for a dash to a window that has just been freed, for catching a falling item or for lightly shoving an opponent (no damage — only a shift and the risk of losing balance/an item). Cooldown — 4 s.
- **Disposal (`M`):** carrying rejected, damaged or wrongly assembled parcels to the reject zone (`M`) to free the hands and the work surfaces.
### 4. Parcel states, rejects and timers
So that assembling is not just carrying things from point A to point B, parcels change state:
- **Raw / Unpacked:** fragile or normal contents; may get damaged by a fall or a strong collision.
- **Packed:** closed in a container (`B` + `P`). A mismatch between the size of the box and the contents tears the packing or blocks the next step.
- **Checked / Labelled:** has passed the scale (`W`) and got a label/seal (`L`).
- **Reject / Expired:** the customer's timer ran out, the weight/size is violated, a wrong sticker is stuck or the parcel is damaged. Such an object cannot be handed in as valid — it must either be reworked (if possible) or sent to `M`.
### 5. Competitive interaction and sabotage
In multiplayer the players do not just compete in speed, they also affect each other through space and handling rules:
- **Swapping the label (`L`):** re-sticking the sticker or the index on somebody else's finished or nearly finished parcel (it must be taken and put through the operation at `L` with a wrong index chosen). The index is not visible on the sprite, so if the opponent does not inspect the parcel (hold `E`) and hands it in at `O`, the order closes with an error and a penalty. A discovered swap is fixed by labelling again at `L`.
- **Planting a problem object:** leaving a reject, an overweight parcel or an extra box at somebody else's workplace or near the opponent's hand-in point, forcing them to spend time sorting it out. A station holds one item, so a planted parcel blocks the station until it is removed.
- **Blocking bottlenecks:** occupying the central scanner (`S`), putting an item in a passage or forming a queue at the needed station.
- **Intercepting a resource:** taking the last suitable box (`B`) or getting ahead of an opponent at a station while they are distracted.
_Balance principle:_ aggressive sabotage takes time from the saboteur and leaves their own stream of orders unattended, so "pure spamming of nuisances" must not be more reliable than coordinated assembly.
### 6. Win conditions and scoring
- **There is no economy:** points are the only metric; there is no currency, no purchases and no upgrades in the game.
- **Awarding points:** for every parcel handed in at `O` that matches the requirements of the order. Points = base points of the level (1 — 100, 2 — 150, 3 — 200, 4 — 300) × (1 + speed bonus + streak bonus) × 1.5 for an urgent order. The speed bonus is up to +0.5, proportional to the share of the deadline left at the moment of hand-in; the streak bonus is +0.1 for every error-free hand-in in a row by the player, at most +0.5. The points go to the player who handed the parcel in, regardless of who assembled it.
- **Penalties:** for handing in a parcel with an error, a reject or a swapped label — minus 50% of the base points of the order, the streak is reset, the order is closed. When the deadline runs out, the order is closed and the parcel, if it exists in the game, becomes a reject; a penalty of 25% of the base points goes to the player who held it last (if nobody ever took the parcel, there is no penalty).
- **Score bounds:** the score of a player in a match never drops below 0.
- **Victory:** the player with the highest final score when the match time runs out wins (on a tie — a tiebreaker by the number of error-free hand-ins or by fewer rejects in `M`).
- **Total points of an account:** after a match the final score of every logged-in player (including those who left early) is added to their total points of all time; the lobby leaderboard is built from them.
## After the match
After the match a widget with the final leaderboard of the match (the points of all players, including those who left early) and two buttons is shown: "Back to the lobby" takes the player out of the room into the site lobby, "Continue" keeps them in this room (the room returns to the lobby state, from which the author can start a new match).
## A player leaving during a match
When a player leaves (closing the tab, losing the connection, going back to the lobby), their score in the match is frozen and their character disappears from the map; the item they held stays on the cell where they stood. The frozen score takes part in the final leaderboard like the others, is marked as "left" and is ranked by the common rules.
## Application architecture

The application has a client-server design with responsibilities split between the **browser client (TypeScript + PixiJS 8 + a small Wasm prediction module)**, the **Phoenix server (Elixir/OTP)** with **2D physics in Rust through a Rustler NIF** built into it, and **PostgreSQL**. This approach combines fast rendering and deterministic physics in Rust with the fault tolerance, the network model and the management of thousands of rooms on the BEAM, while the deployment has only two containers: Phoenix and PostgreSQL.
### 1. Technology stack
- Rust 1.100.1 (crates: `postamt-core`, `physics-core`, `physics-nif`, `predictor-wasm`)
- Rustler 0.38.0
- Elixir 1.20.5
- Phoenix Framework 1.8.17
- Hammer 7.6.0 (rate limiting on ETS)
- TypeScript 7.0.2 (Bun 1.5.0)
- PixiJS 8.23.0
- PostgreSQL 19.0
### 2. Overview of the system components
- **Client layer (browser: TS + PixiJS, WebGPU with WebGL fallback):**
    - Responsible for the local frame loop (`requestAnimationFrame`), drawing the scene with PixiJS on a `<canvas>` (stations and walls as coloured 3D primitives in an isometric projection, characters and items as 2D sprites, depth sorting), interpolating the states of the other players and `client-side prediction` with server reconciliation (`reconciliation`) for the local player.
    - Chooses the renderer at start (WebGPU, otherwise WebGL) and loads a small `.wasm` prediction module with asset versioning. The Wasm is built from the same Rust crate `postamt-core` as the server physics, so the prediction (inertia, bumps) matches the server calculation.
    - Keeps a local DOM overlay for the game HUD and contextual widgets (input of text/commands without the delay of a server round trip and with game hotkeys blocked while an input is active). All visible texts come from the language dictionaries (`assets/src/i18n.ts`, English and Russian); `bun run i18n:check` verifies that both have the same keys and placeholders.
- **Room and network server (Phoenix / Elixir):**
    - Accepts player connections over WebSockets through `Phoenix.Socket` and `Phoenix.Channel`, manages the lobby and meta screens (including through LiveView where rare updates are acceptable).
    - Isolates every match in its own process (`GenServer` / `Registry` / `DynamicSupervisor`), sets the tick rate of the room (20 Hz, the `TICK_RATE` setting), aggregates the players, calls the physics step and broadcasts state deltas through `Phoenix.PubSub` and the channels.
    - Keeps the authoritative state of the match (orders, parcels, points, phases) and applies the rules of the game and of sabotage. The hidden parameters of parcels (the index on the sticker, the actual weight, hidden damage) exist only on the server and are sent to the client only on an inspection request (hold `E`) for the parcel in the hands of that player.
    - Tracks the players online through `Phoenix.Presence`, keeps an ETS cache of the lobby leaderboard (the data source is PostgreSQL) and limits the rate of registration and login requests with Hammer.
- **2D physics (Rust, Rustler NIF inside Phoenix):**
    - The `physics-core` crate contains pure physics with no tie to the BEAM; the `physics-nif` crate connects it to Elixir through Rustler. The world of a room is stored as a NIF resource in the state of the room's `GenServer`; a world step is called straight from the room process and takes tens of microseconds (load test: 100 rooms × 4 players, p99 ≈ 170 µs per step in a release build), so neither dirty schedulers nor a network call are needed.
    - Performs a step of the 2D simulation (collisions, impulses, triggers) for the inputs of a tick and returns the updated coordinates and events. Designed for future maps for 16 players.
    - Limitation of the approach: an error inside a NIF can bring down the whole BEAM node, so the physics code does not use `unsafe` and panics are caught by Rustler. If the load or the risk grows, the physics can be moved back into a separate service without changing the `PhoenixApp.Physics` interface.
- **Data storage (PostgreSQL):**
    - Stores the permanent data — profiles, total points of accounts, ratings, progress, history and results of matches.
    - Ephemeral data (who is online, the lobby leaderboard, rate-limit counters) lives in the memory of the node: `Phoenix.Presence`, ETS and Hammer. There is no separate Redis.
### 3. Data flow and game loop
1. **Input and prediction on the client:** the player presses a movement key; the client updates the local prediction at once (`client-side prediction`) and sends a command with a sequence number (`seq`) to the `Phoenix.Channel`.
2. **Delivery to the room:** the channel routes the input to the `GenServer` of the corresponding room.
3. **Simulation step on the tick:** on the tick timer the room calls the physics NIF with the commands accumulated during the tick; the NIF computes a world step and returns the new state and events.
4. **Broadcasting deltas:** the room process broadcasts compact state deltas and the confirmed `last_ack_seq` to the players of the room.
5. **Reconciliation and rendering:** the client corrects its position by `last_ack_seq` (`reconciliation`), interpolates the other participants and draws the frame with PixiJS.
### 4. Responsibility boundaries
| **Component / layer**           | **Main task**                                                                  | **What does NOT go into it**                                                |
| ------------------------------- | ------------------------------------------------------------------------------ | --------------------------------------------------------------------------- |
| **TS + PixiJS (client)**        | Scene rendering, interpolation, local HUD/widgets; movement prediction through Wasm | Authoritative rule checks and anti-cheat                               |
| **Phoenix / Elixir**            | WebSockets, `GenServer` rooms, ticks/timers, `PubSub`, `Presence`, lobby and meta UI, authoritative rules and match state | Heavy bulk physics calculations and a high-frequency game HUD through LiveView |
| **Rust Physics (NIF)**          | 2D physics step, collisions, server-side validation of moves                   | Managing WebSocket sessions, match rules and storing profiles/ratings       |
| **PostgreSQL**                  | Accounts, total points, match history                                          | Ephemeral tick state, rate limits and a hot cache                           |
**From one node to a cluster:** at the start and under low load a single Phoenix node is enough (static files and Wasm are served by Phoenix itself or by a reverse proxy). As the load grows, Phoenix nodes are added behind a balancer; serving `.wasm` and static files is moved to a reverse proxy / CDN. Several nodes will need a shared view of who is online and of the lobby: `Phoenix.Presence` and `PubSub` work across a BEAM cluster, while the ETS cache and the Hammer limits stay local to a node (the limits can be moved to a distributed store if needed).
## Open questions
- Routing players to rooms with several Phoenix nodes: a room lives on one node, so a way is needed to direct a connection to the node that holds the room (for example through `Horde`/`:global` or sticky balancing by room code).
- Behaviour of the physics when a NIF crashes or a node restarts: the room state is lost together with the process; it has to be decided whether the match is aborted or a snapshot is kept.
- Limits of client prediction on a real network: inertia and bumps match the server through shared code, but behaviour under high ping and packet loss has been checked only in a local test.
