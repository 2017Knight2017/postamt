//! Client-side prediction and reconciliation (design document, "Поток данных":
//! `seq` / `last_ack_seq`). Pure and host-testable; the Wasm client wraps it.
//!
//! The predictor runs the very same `sim::step` as the physics service, so with
//! no other bodies in the way the predicted state equals the server state exactly.

use crate::map::GameMap;
use crate::sim::{self, Body, Input};
use std::collections::VecDeque;

/// Subset of the server's per-player state that is needed to rewind.
#[derive(Clone, Copy, Debug)]
pub struct ServerBody {
    pub x: f32,
    pub y: f32,
    pub vx: f32,
    pub vy: f32,
    pub fx: f32,
    pub fy: f32,
    pub dash_cd: f32,
    pub dash_left: f32,
    pub stun: f32,
}

pub struct Predictor {
    map: GameMap,
    dt: f32,
    body: Body,
    pending: VecDeque<(u64, Input)>,
    next_seq: u64,
}

/// Upper bound of unacknowledged inputs kept (5 s at 20 Hz): beyond this the link is dead.
const MAX_PENDING: usize = 100;

impl Predictor {
    pub fn new(map: GameMap, tick_rate: f32, x: f32, y: f32) -> Predictor {
        Predictor {
            map,
            dt: 1.0 / tick_rate,
            body: Body::new(x, y),
            pending: VecDeque::new(),
            next_seq: 1,
        }
    }

    pub fn body(&self) -> &Body {
        &self.body
    }

    pub fn pending_len(&self) -> usize {
        self.pending.len()
    }

    /// Apply one local input immediately and remember it. Returns its `seq`.
    pub fn apply(&mut self, input: Input) -> u64 {
        let seq = self.next_seq;
        self.next_seq += 1;
        sim::step(
            &self.map,
            std::slice::from_mut(&mut self.body),
            &[input],
            self.dt,
        );
        self.pending.push_back((seq, input));
        if self.pending.len() > MAX_PENDING {
            self.pending.pop_front();
        }
        seq
    }

    /// Server snapshot with the last input it has processed. Rewinds to the
    /// server state and replays everything newer.
    pub fn reconcile(&mut self, s: ServerBody, last_ack_seq: u64) {
        while let Some(&(seq, _)) = self.pending.front() {
            if seq <= last_ack_seq {
                self.pending.pop_front();
            } else {
                break;
            }
        }
        let mut b = Body::new(s.x, s.y);
        b.vx = s.vx;
        b.vy = s.vy;
        b.fx = s.fx;
        b.fy = s.fy;
        b.dash_cd = s.dash_cd;
        b.dash_left = s.dash_left;
        b.stun = s.stun;
        for (_, input) in &self.pending {
            sim::step(&self.map, std::slice::from_mut(&mut b), &[*input], self.dt);
        }
        self.body = b;
    }

    /// Hard reset (spawn, map change).
    pub fn reset(&mut self, x: f32, y: f32) {
        self.body = Body::new(x, y);
        self.pending.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEST_MAP: &str = include_str!("../../../maps/test.map");

    fn map() -> GameMap {
        GameMap::parse(TEST_MAP, 4).unwrap()
    }

    fn sb(b: &Body) -> ServerBody {
        ServerBody {
            x: b.x,
            y: b.y,
            vx: b.vx,
            vy: b.vy,
            fx: b.fx,
            fy: b.fy,
            dash_cd: b.dash_cd,
            dash_left: b.dash_left,
            stun: b.stun,
        }
    }

    fn script(i: usize) -> Input {
        Input {
            dx: if (i / 8).is_multiple_of(2) { 1.0 } else { -0.5 },
            dy: if (i / 5).is_multiple_of(3) { 1.0 } else { -1.0 },
            dash: i % 37 == 20,
        }
    }

    #[test]
    fn prediction_equals_server_under_latency() {
        let m = map();
        let dt = 0.05;
        let mut server = [Body::new(6.5, 8.5)];
        let mut client = Predictor::new(m.clone(), 20.0, 6.5, 8.5);
        let latency = 3; // ticks of delay each way
        let mut inflight: VecDeque<(usize, u64, Input)> = VecDeque::new(); // (arrival tick, seq, input)
        let mut snapshots: VecDeque<(usize, ServerBody, u64)> = VecDeque::new();
        let mut acked = 0u64;

        for tick in 0..400 {
            let input = script(tick);
            let seq = client.apply(input);
            inflight.push_back((tick + latency, seq, input));
            while inflight.front().is_some_and(|f| f.0 <= tick) {
                let (_, seq, inp) = inflight.pop_front().unwrap();
                sim::step(&m, &mut server, &[inp], dt);
                acked = seq;
                snapshots.push_back((tick + latency, sb(&server[0]), acked));
            }
            while snapshots.front().is_some_and(|f| f.0 <= tick) {
                let (_, s, ack) = snapshots.pop_front().unwrap();
                client.reconcile(s, ack);
            }
        }
        // drain: after all messages land, client == server bit for bit
        for _ in 0..latency * 2 + 2 {
            while let Some((_, seq, inp)) = inflight.pop_front() {
                sim::step(&m, &mut server, &[inp], dt);
                acked = seq;
            }
        }
        client.reconcile(sb(&server[0]), acked);
        let (c, s) = (client.body(), &server[0]);
        assert_eq!(
            (c.x.to_bits(), c.y.to_bits()),
            (s.x.to_bits(), s.y.to_bits())
        );
        assert_eq!(client.pending_len(), 0);
    }

    #[test]
    fn mid_flight_reconcile_has_no_visible_jump() {
        // with a deterministic server and no other bodies the corrected position
        // equals the previously predicted one at every snapshot
        let m = map();
        let mut server = [Body::new(6.5, 8.5)];
        let mut client = Predictor::new(m.clone(), 20.0, 6.5, 8.5);
        let mut sent: Vec<(u64, Input)> = Vec::new();
        for tick in 0..120 {
            let seq = client.apply(script(tick));
            sent.push((seq, script(tick)));
            if tick >= 4 {
                let (seq, inp) = sent[tick - 4];
                sim::step(&m, &mut server, &[inp], 0.05);
                let before = (client.body().x, client.body().y);
                client.reconcile(sb(&server[0]), seq);
                let after = (client.body().x, client.body().y);
                assert_eq!(before.0.to_bits(), after.0.to_bits(), "tick {tick}");
                assert_eq!(before.1.to_bits(), after.1.to_bits(), "tick {tick}");
            }
        }
    }

    #[test]
    fn server_correction_wins_when_pushed() {
        let m = map();
        let mut client = Predictor::new(m, 20.0, 6.5, 8.5);
        for _ in 0..4 {
            client.apply(Input {
                dx: 1.0,
                dy: 0.0,
                dash: false,
            });
        }
        // the server says: you were shoved far west and acknowledged seq 2
        client.reconcile(
            ServerBody {
                x: 4.5,
                y: 8.5,
                vx: 0.0,
                vy: 0.0,
                fx: 1.0,
                fy: 0.0,
                dash_cd: 0.0,
                dash_left: 0.0,
                stun: 0.0,
            },
            2,
        );
        assert_eq!(client.pending_len(), 2);
        assert!(client.body().x < 6.0, "{}", client.body().x);
    }

    #[test]
    fn unacked_buffer_is_bounded() {
        let mut client = Predictor::new(map(), 20.0, 6.5, 8.5);
        for _ in 0..1000 {
            client.apply(Input::default());
        }
        assert!(client.pending_len() <= 100);
    }
}
