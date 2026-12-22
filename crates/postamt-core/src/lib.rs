//! Shared game core: map format and deterministic movement physics.
//! Compiled both into the physics service and (later) the Wasm client.

pub mod map;
pub mod predict;
pub mod sim;

pub use map::{Cell, GameMap, MapError, Pos};
pub use sim::{Body, Event, Input};

/// Tiny deterministic RNG (xorshift64*), so spawn choice is reproducible from a seed.
pub struct Rng(u64);

impl Rng {
    pub fn new(seed: u64) -> Rng {
        Rng(if seed == 0 {
            0x9E37_79B9_7F4A_7C15
        } else {
            seed
        })
    }
    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.0 = x;
        x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }
    pub fn below(&mut self, n: usize) -> usize {
        (self.next_u64() % n as u64) as usize
    }
}

/// Pick `n` distinct spawn cells (random, deterministic for a seed).
pub fn pick_spawns(map: &GameMap, n: usize, seed: u64) -> Option<Vec<Pos>> {
    let mut cells = map.spawn_cells();
    if cells.len() < n {
        return None;
    }
    let mut rng = Rng::new(seed);
    // Fisher–Yates
    for i in (1..cells.len()).rev() {
        cells.swap(i, rng.below(i + 1));
    }
    cells.truncate(n);
    Some(cells)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spawns_are_distinct_and_reproducible() {
        let m = GameMap::parse(include_str!("../../../maps/test.map"), 4).unwrap();
        let a = pick_spawns(&m, 4, 42).unwrap();
        let b = pick_spawns(&m, 4, 42).unwrap();
        assert_eq!(a, b);
        for i in 0..a.len() {
            for j in i + 1..a.len() {
                assert_ne!(a[i], a[j]);
            }
        }
        assert!(pick_spawns(&m, 10_000, 1).is_none());
    }
}
