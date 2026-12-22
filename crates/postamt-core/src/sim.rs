//! Deterministic 2D movement/collision step shared by the physics service and
//! (later) the Wasm client, so client-side prediction matches the server.
//!
//! Units: 1 cell = 1.0. Time in seconds. The world is f32; the step uses only
//! `+ - * /` and `sqrt`, which are IEEE-exact, so native and wasm agree.

use crate::map::GameMap;
use serde::Serialize;

pub const PLAYER_RADIUS: f32 = 0.34;
pub const MAX_SPEED: f32 = 4.2; // cells / s
pub const ACCEL: f32 = 28.0; // cells / s^2
pub const FRICTION: f32 = 14.0; // 1 / s, applied when no input
pub const DASH_SPEED: f32 = 9.5;
pub const DASH_TIME: f32 = 0.18;
pub const DASH_COOLDOWN: f32 = 4.0;
pub const BUMP_IMPULSE: f32 = 5.0;
pub const BUMP_STUN: f32 = 0.35;
/// Relative speed above which a collision is reported as "strong" (fragile items may break).
pub const STRONG_HIT_SPEED: f32 = 6.0;

#[derive(Clone, Copy, Debug, Default)]
pub struct Input {
    /// Movement axes, each in -1..=1 (WASD already converted to world axes).
    pub dx: f32,
    pub dy: f32,
    pub dash: bool,
}

#[derive(Clone, Debug, Serialize)]
pub struct Body {
    pub x: f32,
    pub y: f32,
    pub vx: f32,
    pub vy: f32,
    /// Facing (unit-ish vector of last non-zero input).
    pub fx: f32,
    pub fy: f32,
    pub dash_left: f32,
    pub dash_cd: f32,
    pub stun: f32,
}

impl Body {
    pub fn new(x: f32, y: f32) -> Body {
        Body {
            x,
            y,
            vx: 0.0,
            vy: 0.0,
            fx: 0.0,
            fy: 1.0,
            dash_left: 0.0,
            dash_cd: 0.0,
            stun: 0.0,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Event {
    /// `a` pushed `b` with a dash.
    Bump { a: usize, b: usize },
    /// Collision stronger than `STRONG_HIT_SPEED` for body `i` (wall or body).
    StrongHit { i: usize, speed: f32 },
}

fn len(x: f32, y: f32) -> f32 {
    (x * x + y * y).sqrt()
}

/// Advance every body by `dt`. `inputs[i]` belongs to `bodies[i]`.
pub fn step(map: &GameMap, bodies: &mut [Body], inputs: &[Input], dt: f32) -> Vec<Event> {
    let mut events = Vec::new();
    assert_eq!(bodies.len(), inputs.len());

    for (b, inp) in bodies.iter_mut().zip(inputs) {
        b.dash_cd = (b.dash_cd - dt).max(0.0);
        b.dash_left = (b.dash_left - dt).max(0.0);
        b.stun = (b.stun - dt).max(0.0);

        let (mut ix, mut iy) = (inp.dx.clamp(-1.0, 1.0), inp.dy.clamp(-1.0, 1.0));
        let l = len(ix, iy);
        if l > 1.0 {
            ix /= l;
            iy /= l;
        }
        if l > 0.01 {
            let ll = len(ix, iy);
            b.fx = ix / ll;
            b.fy = iy / ll;
        }
        if b.stun > 0.0 {
            ix = 0.0;
            iy = 0.0;
        }
        if inp.dash && b.dash_cd == 0.0 && b.stun == 0.0 {
            b.dash_cd = DASH_COOLDOWN;
            b.dash_left = DASH_TIME;
            b.vx = b.fx * DASH_SPEED;
            b.vy = b.fy * DASH_SPEED;
        }
        if b.dash_left > 0.0 {
            // keep dash velocity, no steering
        } else if ix != 0.0 || iy != 0.0 {
            b.vx += ix * ACCEL * dt;
            b.vy += iy * ACCEL * dt;
            let sp = len(b.vx, b.vy);
            if sp > MAX_SPEED {
                // only clamp the part from walking, so knock-back decays by friction
                let k = (sp - (sp - MAX_SPEED).min(ACCEL * dt * 2.0)) / sp;
                b.vx *= k;
                b.vy *= k;
            }
        } else {
            let k = (1.0 - FRICTION * dt).max(0.0);
            b.vx *= k;
            b.vy *= k;
        }
    }

    // integrate per axis with wall resolution
    for (i, b) in bodies.iter_mut().enumerate() {
        let before = len(b.vx, b.vy);
        move_axis(map, b, dt, true);
        move_axis(map, b, dt, false);
        let after = len(b.vx, b.vy);
        if before - after > STRONG_HIT_SPEED {
            events.push(Event::StrongHit {
                i,
                speed: before - after,
            });
        }
    }

    // body-body resolution (few iterations, O(n^2): n <= 16)
    let n = bodies.len();
    for _ in 0..3 {
        for i in 0..n {
            for j in (i + 1)..n {
                resolve_pair(map, bodies, i, j, &mut events);
            }
        }
    }
    events
}

fn move_axis(map: &GameMap, b: &mut Body, dt: f32, horizontal: bool) {
    let (v, pos) = if horizontal {
        (b.vx, &mut b.x)
    } else {
        (b.vy, &mut b.y)
    };
    let old = *pos;
    *pos += v * dt;
    let (x, y) = (b.x, b.y);
    if collides(map, x, y) {
        // restore this axis, then zero its velocity (inelastic wall)
        if horizontal {
            b.x = old;
            b.vx = 0.0;
        } else {
            b.y = old;
            b.vy = 0.0;
        }
    }
}

/// Circle vs. solid cells.
pub fn collides(map: &GameMap, x: f32, y: f32) -> bool {
    let r = PLAYER_RADIUS;
    let (x0, x1) = ((x - r).floor() as i32, (x + r).floor() as i32);
    let (y0, y1) = ((y - r).floor() as i32, (y + r).floor() as i32);
    for cy in y0..=y1 {
        for cx in x0..=x1 {
            if !map.is_solid(cx, cy) {
                continue;
            }
            // closest point of the cell square to the circle centre
            let px = x.clamp(cx as f32, cx as f32 + 1.0);
            let py = y.clamp(cy as f32, cy as f32 + 1.0);
            let (dx, dy) = (x - px, y - py);
            if dx * dx + dy * dy < r * r {
                return true;
            }
        }
    }
    false
}

fn resolve_pair(map: &GameMap, bodies: &mut [Body], i: usize, j: usize, events: &mut Vec<Event>) {
    let (dx, dy) = (bodies[j].x - bodies[i].x, bodies[j].y - bodies[i].y);
    let d2 = dx * dx + dy * dy;
    let min = PLAYER_RADIUS * 2.0;
    if d2 >= min * min {
        return;
    }
    let d = d2.sqrt();
    // deterministic separation axis for coincident bodies
    let (nx, ny) = if d > 1e-4 {
        (dx / d, dy / d)
    } else if i < j {
        (1.0, 0.0)
    } else {
        (-1.0, 0.0)
    };
    let pen = min - d;

    // dashing body pushes the other (bump): impulse + stun, no damage
    let (di, dj) = (bodies[i].dash_left > 0.0, bodies[j].dash_left > 0.0);
    if di != dj {
        let (a, b, sx, sy) = if di { (i, j, nx, ny) } else { (j, i, -nx, -ny) };
        bodies[b].vx += sx * BUMP_IMPULSE;
        bodies[b].vy += sy * BUMP_IMPULSE;
        bodies[b].stun = bodies[b].stun.max(BUMP_STUN);
        bodies[a].dash_left = 0.0;
        bodies[a].vx *= 0.3;
        bodies[a].vy *= 0.3;
        events.push(Event::Bump { a, b });
    }

    // positional correction, split evenly; skip a half if it would enter a wall
    for (idx, sign) in [(i, -1.0f32), (j, 1.0f32)] {
        let nxp = bodies[idx].x + sign * nx * pen * 0.5;
        let nyp = bodies[idx].y + sign * ny * pen * 0.5;
        if !collides(map, nxp, nyp) {
            bodies[idx].x = nxp;
            bodies[idx].y = nyp;
        } else if !collides(map, nxp, bodies[idx].y) {
            bodies[idx].x = nxp;
        } else if !collides(map, bodies[idx].x, nyp) {
            bodies[idx].y = nyp;
        }
    }
    // damp the approach velocity (soft push, players can "squeeze" through slowly)
    let rel = (bodies[j].vx - bodies[i].vx) * nx + (bodies[j].vy - bodies[i].vy) * ny;
    if rel < 0.0 {
        if -rel > STRONG_HIT_SPEED {
            events.push(Event::StrongHit { i, speed: -rel });
            events.push(Event::StrongHit { i: j, speed: -rel });
        }
        let imp = rel * 0.5;
        bodies[i].vx += nx * imp;
        bodies[i].vy += ny * imp;
        bodies[j].vx -= nx * imp;
        bodies[j].vy -= ny * imp;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::map::GameMap;

    const TEST_MAP: &str = include_str!("../../../maps/test.map");
    const DT: f32 = 0.05;

    fn map() -> GameMap {
        GameMap::parse(TEST_MAP, 4).unwrap()
    }

    fn run(map: &GameMap, bodies: &mut [Body], inputs: &[Input], secs: f32) -> Vec<Event> {
        let mut ev = Vec::new();
        for _ in 0..(secs / DT).round() as usize {
            ev.extend(step(map, bodies, inputs, DT));
        }
        ev
    }

    #[test]
    fn walks_and_stops_with_inertia() {
        let m = map();
        let mut b = [Body::new(6.5, 8.5)];
        run(
            &m,
            &mut b,
            &[Input {
                dx: 1.0,
                dy: 0.0,
                dash: false,
            }],
            0.5,
        );
        assert!(b[0].x > 7.5, "moved east: {}", b[0].x);
        assert!(b[0].vx > 0.0);
        let x_release = b[0].x;
        run(&m, &mut b, &[Input::default()], 1.0);
        assert!(b[0].x > x_release, "inertia carries the body");
        assert!(b[0].vx.abs() < 0.01, "friction stops it");
    }

    #[test]
    fn speed_is_capped() {
        let m = map();
        let mut b = [Body::new(5.5, 10.5)];
        run(
            &m,
            &mut b,
            &[Input {
                dx: 1.0,
                dy: 0.0,
                dash: false,
            }],
            0.4,
        );
        assert!(len(b[0].vx, b[0].vy) <= MAX_SPEED + 1e-3);
    }

    #[test]
    fn diagonal_not_faster() {
        let m = map();
        let mut b = [Body::new(5.5, 8.5)];
        run(
            &m,
            &mut b,
            &[Input {
                dx: 1.0,
                dy: 1.0,
                dash: false,
            }],
            0.3,
        );
        assert!(len(b[0].vx, b[0].vy) <= MAX_SPEED + 1e-3);
    }

    #[test]
    fn walls_block() {
        let m = map();
        // west wall column x=2; start inside at x=3.5
        let mut b = [Body::new(3.5, 8.5)];
        run(
            &m,
            &mut b,
            &[Input {
                dx: -1.0,
                dy: 0.0,
                dash: false,
            }],
            3.0,
        );
        assert!(
            b[0].x >= 3.0 + PLAYER_RADIUS - 1e-3,
            "stopped by wall: {}",
            b[0].x
        );
        assert!(!collides(&m, b[0].x, b[0].y));
    }

    #[test]
    fn stations_block() {
        let m = map();
        // scanner S at (8,7): walk up into it from below, x centred at 8.5
        let mut b = [Body::new(8.5, 9.5)];
        run(
            &m,
            &mut b,
            &[Input {
                dx: 0.0,
                dy: -1.0,
                dash: false,
            }],
            3.0,
        );
        assert!(
            b[0].y >= 8.0 + PLAYER_RADIUS - 1e-3 || b[0].y > 8.3,
            "{}",
            b[0].y
        );
        assert!(!collides(&m, b[0].x, b[0].y));
    }

    #[test]
    fn cannot_leave_play_area() {
        let m = map();
        let mut b = [Body::new(6.5, 3.5)]; // next to the counter wall at (5,3)
        run(
            &m,
            &mut b,
            &[Input {
                dx: -1.0,
                dy: 0.0,
                dash: false,
            }],
            3.0,
        );
        assert!(b[0].x >= 6.0 + PLAYER_RADIUS - 1e-3);
    }

    #[test]
    fn bodies_do_not_overlap_when_pushing() {
        let m = map();
        let mut b = [Body::new(5.5, 8.5), Body::new(6.3, 8.5)];
        let inp = [
            Input {
                dx: 1.0,
                dy: 0.0,
                dash: false,
            },
            Input::default(),
        ];
        run(&m, &mut b, &inp, 1.0);
        let d = len(b[1].x - b[0].x, b[1].y - b[0].y);
        assert!(d >= PLAYER_RADIUS * 2.0 - 0.02, "d={d}");
        assert!(!collides(&m, b[0].x, b[0].y) && !collides(&m, b[1].x, b[1].y));
    }

    #[test]
    fn dash_has_cooldown() {
        let m = map();
        let mut b = [Body::new(4.5, 8.5)];
        step(
            &m,
            &mut b,
            &[Input {
                dx: 1.0,
                dy: 0.0,
                dash: true,
            }],
            DT,
        );
        assert!(b[0].dash_left > 0.0 && b[0].dash_cd > 3.0);
        let v1 = b[0].vx;
        // second dash during cooldown does nothing special
        run(
            &m,
            &mut b,
            &[Input {
                dx: 0.0,
                dy: 0.0,
                dash: false,
            }],
            0.5,
        );
        step(
            &m,
            &mut b,
            &[Input {
                dx: 1.0,
                dy: 0.0,
                dash: true,
            }],
            DT,
        );
        assert!(b[0].dash_cd > 0.0 && b[0].dash_left == 0.0);
        assert!(v1 > MAX_SPEED);
    }

    #[test]
    fn dash_bumps_opponent_without_damage() {
        let m = map();
        let mut b = [Body::new(4.5, 8.5), Body::new(5.6, 8.5)];
        let mut ev = step(
            &m,
            &mut b,
            &[
                Input {
                    dx: 1.0,
                    dy: 0.0,
                    dash: true,
                },
                Input::default(),
            ],
            DT,
        );
        for _ in 0..6 {
            ev.extend(step(
                &m,
                &mut b,
                &[
                    Input {
                        dx: 1.0,
                        dy: 0.0,
                        dash: false,
                    },
                    Input::default(),
                ],
                DT,
            ));
        }
        assert!(ev.contains(&Event::Bump { a: 0, b: 1 }), "{ev:?}");
        assert!(b[1].x > 5.6, "opponent moved");
        assert!(b[1].stun > 0.0 || b[1].vx > 0.0);
    }

    #[test]
    fn deterministic() {
        let m = map();
        let mk = || {
            let mut b = [
                Body::new(5.5, 8.5),
                Body::new(6.2, 8.9),
                Body::new(7.5, 10.5),
            ];
            let inp = [
                Input {
                    dx: 1.0,
                    dy: 0.3,
                    dash: true,
                },
                Input {
                    dx: -1.0,
                    dy: 0.0,
                    dash: false,
                },
                Input {
                    dx: 0.0,
                    dy: -1.0,
                    dash: false,
                },
            ];
            run(&m, &mut b, &inp, 2.0);
            b
        };
        let (a, b) = (mk(), mk());
        for (p, q) in a.iter().zip(&b) {
            assert_eq!(
                (p.x.to_bits(), p.y.to_bits()),
                (q.x.to_bits(), q.y.to_bits())
            );
        }
    }
}
