//! Rustler front end for `physics-core`. One `World` per room lives in a resource
//! owned by the room's GenServer; the hot path (`step`) moves tuples, not JSON.
//!
//! No `unsafe` here: a panic becomes an Elixir exception, never a VM crash.

use physics_core::{describe_map, BodyState, InputCmd, World, WorldError, WorldEvent};
use rustler::{Atom, Encoder, Env, ResourceArc, Term};
use std::sync::Mutex;

mod atoms {
    rustler::atoms! {
        ok, error, bump, strong_hit, invalid_map, destroyed,
    }
}

pub struct WorldResource(Mutex<Option<World>>);

#[rustler::resource_impl]
impl rustler::Resource for WorldResource {}

/// Body as a flat tuple: {id, x, y, vx, vy, fx, fy, dash_cd, stun, dash_left, ack}.
#[derive(rustler::NifTuple)]
struct BodyTuple {
    id: String,
    x: f64,
    y: f64,
    vx: f64,
    vy: f64,
    fx: f64,
    fy: f64,
    dash_cd: f64,
    stun: f64,
    dash_left: f64,
    ack: u64,
}

/// f32 -> f64 through the shortest decimal form (0.3f32 becomes 0.3, not
/// 0.30000001192...), the same numbers the JSON protocol produced.
fn short(x: f32) -> f64 {
    x.to_string().parse().unwrap_or(x as f64)
}

fn body_tuple(b: BodyState) -> BodyTuple {
    BodyTuple {
        id: b.id,
        x: short(b.x),
        y: short(b.y),
        vx: short(b.vx),
        vy: short(b.vy),
        fx: short(b.fx),
        fy: short(b.fy),
        dash_cd: short(b.dash_cd),
        stun: short(b.stun),
        dash_left: short(b.dash_left),
        ack: b.ack,
    }
}

fn error_term<'a>(env: Env<'a>, e: WorldError) -> Term<'a> {
    match e {
        WorldError::InvalidMap(detail) => {
            (atoms::error(), (atoms::invalid_map(), detail)).encode(env)
        }
        other => (atoms::error(), other.code()).encode(env),
    }
}

/// Validate a map and describe it. Cold path: returned as a JSON binary.
#[rustler::nif]
fn load_map<'a>(env: Env<'a>, text: String, max_players: usize) -> Term<'a> {
    match describe_map(&text, max_players) {
        Ok(info) => {
            let mut stations = serde_json::Map::new();
            for (kind, list) in &info.stations {
                let list: Vec<_> = list
                    .iter()
                    .map(|s| {
                        serde_json::json!({
                            "x": s.x, "y": s.y,
                            "access": s.access.iter().map(|(x, y)| [x, y]).collect::<Vec<_>>()
                        })
                    })
                    .collect();
                stations.insert(kind.to_string(), serde_json::Value::Array(list));
            }
            let json = serde_json::json!({
                "width": info.width, "height": info.height, "rows": info.rows,
                "inside": info.inside, "stations": stations,
                "spawn_cells": info.spawn_cells, "max_players": info.max_players
            });
            (atoms::ok(), json.to_string()).encode(env)
        }
        Err(e) => error_term(env, e),
    }
}

#[rustler::nif]
fn new_world<'a>(env: Env<'a>, map: String, max_players: usize, seed: u64, dt: f64) -> Term<'a> {
    match World::new(&map, max_players, seed, dt as f32) {
        Ok(w) => (atoms::ok(), ResourceArc::new(WorldResource(Mutex::new(Some(w))))).encode(env),
        Err(e) => error_term(env, e),
    }
}

fn with_world<'a, R>(
    env: Env<'a>,
    res: &ResourceArc<WorldResource>,
    f: impl FnOnce(&mut World) -> R,
) -> Result<R, Term<'a>> {
    let mut guard = res.0.lock().map_err(|_| (atoms::error(), "poisoned").encode(env))?;
    match guard.as_mut() {
        Some(w) => Ok(f(w)),
        None => Err((atoms::error(), atoms::destroyed()).encode(env)),
    }
}

#[rustler::nif]
fn add_body<'a>(env: Env<'a>, world: ResourceArc<WorldResource>, id: String) -> Term<'a> {
    match with_world(env, &world, |w| w.add_body(&id)) {
        Ok(Ok(b)) => (atoms::ok(), body_tuple(b)).encode(env),
        Ok(Err(e)) => error_term(env, e),
        Err(t) => t,
    }
}

#[rustler::nif]
fn remove_body<'a>(env: Env<'a>, world: ResourceArc<WorldResource>, id: String) -> Term<'a> {
    match with_world(env, &world, |w| w.remove_body(&id)) {
        Ok(removed) => (atoms::ok(), removed).encode(env),
        Err(t) => t,
    }
}

/// inputs: [{id, seq, dx, dy, dash}]. Returns {:ok, {tick, [body], [event]}}.
#[rustler::nif]
fn step<'a>(
    env: Env<'a>,
    world: ResourceArc<WorldResource>,
    inputs: Vec<(String, u64, f64, f64, bool)>,
) -> Term<'a> {
    let cmds: Vec<InputCmd> = inputs
        .into_iter()
        .map(|(id, seq, dx, dy, dash)| InputCmd { id, seq, dx: dx as f32, dy: dy as f32, dash })
        .collect();
    match with_world(env, &world, |w| w.step(&cmds)) {
        Ok(r) => {
            let bodies: Vec<BodyTuple> = r.bodies.into_iter().map(body_tuple).collect();
            let events: Vec<Term<'a>> = r
                .events
                .into_iter()
                .map(|e| match e {
                    WorldEvent::Bump { a, b } => (atoms::bump(), a, b).encode(env),
                    WorldEvent::StrongHit { id, speed } => {
                        (atoms::strong_hit(), id, short(speed)).encode(env)
                    }
                })
                .collect();
            (atoms::ok(), (r.tick, bodies, events)).encode(env)
        }
        Err(t) => t,
    }
}

/// Free the world now (the resource itself is freed when the last reference is dropped).
#[rustler::nif]
fn destroy(world: ResourceArc<WorldResource>) -> Atom {
    if let Ok(mut g) = world.0.lock() {
        *g = None;
    }
    atoms::ok()
}

rustler::init!("Elixir.PhoenixApp.Physics.Native");
