//! Pure physics world logic shared by every front end (the Rustler NIF today,
//! the old TCP service while it lives, possibly Wasm later). No I/O, no NIF types,
//! no unsafe: a world is a plain value that one thread steps at a time.

use postamt_core::sim::{self, Body, Input};
use postamt_core::{Cell, GameMap, MapError, Rng};

#[derive(Debug, Clone, PartialEq)]
pub enum WorldError {
    BadMaxPlayers,
    InvalidMap(String),
    PlayerExists,
    RoomFull,
    NoFreeSpawn,
}

impl WorldError {
    /// Stable machine-readable name (what the wire protocols report).
    pub fn code(&self) -> &'static str {
        match self {
            WorldError::BadMaxPlayers => "bad_max_players",
            WorldError::InvalidMap(_) => "invalid_map",
            WorldError::PlayerExists => "player_exists",
            WorldError::RoomFull => "room_full",
            WorldError::NoFreeSpawn => "no_free_spawn",
        }
    }
}

/// State of one body after a tick (or right after spawning).
#[derive(Debug, Clone, PartialEq)]
pub struct BodyState {
    pub id: String,
    pub x: f32,
    pub y: f32,
    pub vx: f32,
    pub vy: f32,
    pub fx: f32,
    pub fy: f32,
    pub dash_cd: f32,
    pub stun: f32,
    pub dash_left: f32,
    /// Last accepted input sequence number.
    pub ack: u64,
}

/// One player's command for a tick. At most one per player per tick.
#[derive(Debug, Clone)]
pub struct InputCmd {
    pub id: String,
    pub seq: u64,
    pub dx: f32,
    pub dy: f32,
    pub dash: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum WorldEvent {
    Bump { a: String, b: String },
    StrongHit { id: String, speed: f32 },
}

#[derive(Debug, Clone)]
pub struct StepResult {
    pub tick: u64,
    pub bodies: Vec<BodyState>,
    pub events: Vec<WorldEvent>,
}

#[derive(Debug, Clone)]
pub struct StationInfo {
    pub x: usize,
    pub y: usize,
    pub access: Vec<(usize, usize)>,
}

/// Static description of a validated map (for the room server and the client).
#[derive(Debug, Clone)]
pub struct MapInfo {
    pub width: usize,
    pub height: usize,
    pub rows: Vec<String>,
    pub inside: Vec<Vec<bool>>,
    /// Station kind letter -> stations, in the fixed order below.
    pub stations: Vec<(char, Vec<StationInfo>)>,
    pub spawn_cells: usize,
    pub max_players: usize,
}

const STATION_KINDS: [Cell; 8] = [
    Cell::Counter,
    Cell::Boxes,
    Cell::Packing,
    Cell::Scale,
    Cell::Label,
    Cell::Scanner,
    Cell::Outlet,
    Cell::Trash,
];

fn parse_map(text: &str, max_players: usize) -> Result<GameMap, WorldError> {
    if !(1..=16).contains(&max_players) {
        return Err(WorldError::BadMaxPlayers);
    }
    GameMap::parse(text, max_players).map_err(|e: MapError| WorldError::InvalidMap(e.to_string()))
}

/// Validate a map and describe it.
pub fn describe_map(text: &str, max_players: usize) -> Result<MapInfo, WorldError> {
    let map = parse_map(text, max_players)?;
    let stations = STATION_KINDS
        .iter()
        .map(|&kind| {
            let list = map
                .stations(kind)
                .into_iter()
                .map(|p| StationInfo {
                    x: p.x,
                    y: p.y,
                    access: map.access_cells(p).into_iter().map(|a| (a.x, a.y)).collect(),
                })
                .collect();
            (kind.to_char(), list)
        })
        .collect();
    Ok(MapInfo {
        width: map.width,
        height: map.height,
        rows: map.to_text().lines().map(String::from).collect(),
        inside: (0..map.height)
            .map(|y| (0..map.width).map(|x| map.is_inside(x, y)).collect())
            .collect(),
        stations,
        spawn_cells: map.spawn_cells().len(),
        max_players,
    })
}

struct Player {
    id: String,
    body: Body,
    last_seq: u64,
    held: Input,
}

impl Player {
    fn state(&self) -> BodyState {
        let b = &self.body;
        BodyState {
            id: self.id.clone(),
            x: b.x,
            y: b.y,
            vx: b.vx,
            vy: b.vy,
            fx: b.fx,
            fy: b.fy,
            dash_cd: b.dash_cd,
            stun: b.stun,
            dash_left: b.dash_left,
            ack: self.last_seq,
        }
    }
}

/// One room's physical world.
pub struct World {
    map: GameMap,
    max_players: usize,
    players: Vec<Player>,
    tick: u64,
    dt: f32,
    rng: Rng,
}

impl World {
    pub fn new(map_text: &str, max_players: usize, seed: u64, dt: f32) -> Result<World, WorldError> {
        Ok(World {
            map: parse_map(map_text, max_players)?,
            max_players,
            players: Vec::new(),
            tick: 0,
            dt,
            rng: Rng::new(seed),
        })
    }

    pub fn player_count(&self) -> usize {
        self.players.len()
    }

    /// Spawn on a random free cell next to a wall, not shared with anyone.
    pub fn add_body(&mut self, id: &str) -> Result<BodyState, WorldError> {
        if self.players.iter().any(|p| p.id == id) {
            return Err(WorldError::PlayerExists);
        }
        if self.players.len() >= self.max_players {
            return Err(WorldError::RoomFull);
        }
        let taken: Vec<(usize, usize)> = self
            .players
            .iter()
            .map(|p| (p.body.x.floor() as usize, p.body.y.floor() as usize))
            .collect();
        let free: Vec<_> =
            self.map.spawn_cells().into_iter().filter(|c| !taken.contains(&(c.x, c.y))).collect();
        if free.is_empty() {
            return Err(WorldError::NoFreeSpawn);
        }
        let c = free[self.rng.below(free.len())];
        let player = Player {
            id: id.to_string(),
            body: Body::new(c.x as f32 + 0.5, c.y as f32 + 0.5),
            last_seq: 0,
            held: Input::default(),
        };
        let state = player.state();
        self.players.push(player);
        Ok(state)
    }

    pub fn remove_body(&mut self, id: &str) -> bool {
        let before = self.players.len();
        self.players.retain(|p| p.id != id);
        before != self.players.len()
    }

    /// One tick of `dt`. Players without a command keep their last input; a stale
    /// or repeated `seq` is ignored; `dash` is an edge, never repeated.
    pub fn step(&mut self, inputs: &[InputCmd]) -> StepResult {
        for cmd in inputs {
            let Some(p) = self.players.iter_mut().find(|p| p.id == cmd.id) else { continue };
            if cmd.seq <= p.last_seq && p.last_seq != 0 {
                continue;
            }
            p.last_seq = cmd.seq;
            p.held = Input { dx: cmd.dx, dy: cmd.dy, dash: cmd.dash };
        }
        let mut bodies: Vec<Body> = self.players.iter().map(|p| p.body.clone()).collect();
        let held: Vec<Input> = self.players.iter().map(|p| p.held).collect();
        let events = sim::step(&self.map, &mut bodies, &held, self.dt);
        for (p, b) in self.players.iter_mut().zip(bodies) {
            p.body = b;
            p.held.dash = false;
        }
        self.tick += 1;
        let events = events
            .iter()
            .map(|e| match e {
                sim::Event::Bump { a, b } => WorldEvent::Bump {
                    a: self.players[*a].id.clone(),
                    b: self.players[*b].id.clone(),
                },
                sim::Event::StrongHit { i, speed } => {
                    WorldEvent::StrongHit { id: self.players[*i].id.clone(), speed: *speed }
                }
            })
            .collect();
        StepResult { tick: self.tick, bodies: self.players.iter().map(Player::state).collect(), events }
    }
}
