use physics_core::{InputCmd, World, WorldError, describe_map};
use proptest::prelude::*;

const MAP: &str = include_str!("../../../maps/test.map");

fn cmd(id: &str, seq: u64, dx: f32, dy: f32, dash: bool) -> InputCmd {
    InputCmd {
        id: id.into(),
        seq,
        dx,
        dy,
        dash,
    }
}

#[test]
fn describes_the_map() {
    let info = describe_map(MAP, 4).unwrap();
    assert_eq!(info.rows.len(), 17);
    let counters = info.stations.iter().find(|(k, _)| *k == 'C').unwrap();
    assert_eq!(counters.1.len(), 4);
    assert!(matches!(
        describe_map("DDD\nD_\nDDD", 4),
        Err(WorldError::InvalidMap(_))
    ));
    assert_eq!(describe_map(MAP, 0).unwrap_err(), WorldError::BadMaxPlayers);
    assert_eq!(
        describe_map(MAP, 17).unwrap_err(),
        WorldError::BadMaxPlayers
    );
}

#[test]
fn spawn_rules() {
    let mut w = World::new(MAP, 2, 1, 0.05).unwrap();
    let a = w.add_body("a").unwrap();
    let b = w.add_body("b").unwrap();
    assert_ne!(
        (a.x.floor(), a.y.floor()),
        (b.x.floor(), b.y.floor()),
        "distinct spawn cells"
    );
    assert_eq!(w.add_body("a").unwrap_err(), WorldError::PlayerExists);
    assert_eq!(w.add_body("c").unwrap_err(), WorldError::RoomFull);
    assert!(w.remove_body("a"));
    assert!(!w.remove_body("a"));
    assert!(w.add_body("c").is_ok());
}

#[test]
fn held_input_persists_stale_seq_ignored_dash_is_an_edge() {
    let mut w = World::new(MAP, 1, 3, 0.05).unwrap();
    w.add_body("a").unwrap();
    let r = w.step(&[cmd("a", 5, 1.0, 0.0, false)]);
    assert_eq!(r.bodies[0].ack, 5);
    let before = r.bodies[0].vx;
    // no command this tick: still pushing right
    let r = w.step(&[]);
    assert!(r.bodies[0].vx >= before - 1e-3);
    assert_eq!(r.bodies[0].ack, 5);
    // stale seq does not change input or ack
    let r = w.step(&[cmd("a", 4, -1.0, 0.0, true)]);
    assert_eq!(r.bodies[0].ack, 5);
    assert!(r.bodies[0].dash_left == 0.0, "stale dash must not fire");
    // a fresh dash fires once
    let r = w.step(&[cmd("a", 6, 1.0, 0.0, true)]);
    assert!(r.bodies[0].dash_left > 0.0);
    assert_eq!(r.tick, 4);
}

#[test]
fn same_seed_same_inputs_same_result() {
    let run = || {
        let mut w = World::new(MAP, 3, 99, 0.05).unwrap();
        for id in ["a", "b", "c"] {
            w.add_body(id).unwrap();
        }
        let mut last = None;
        for t in 1..=120u64 {
            let ins: Vec<_> = ["a", "b", "c"]
                .iter()
                .enumerate()
                .map(|(i, id)| {
                    cmd(
                        id,
                        t,
                        ((t + i as u64) % 7) as f32 - 3.0,
                        (t % 5) as f32 - 2.0,
                        t % 31 == i as u64,
                    )
                })
                .collect();
            last = Some(w.step(&ins));
        }
        last.unwrap()
            .bodies
            .iter()
            .map(|b| (b.x.to_bits(), b.y.to_bits()))
            .collect::<Vec<_>>()
    };
    assert_eq!(run(), run());
}

proptest! {
    /// Whatever the inputs (including NaN-free extremes), bodies stay finite and inside the map.
    #[test]
    fn bodies_stay_finite_and_inside(
        seed in 0u64..1000,
        script in prop::collection::vec((-5.0f32..5.0, -5.0f32..5.0, any::<bool>(), 0usize..4), 1..300),
    ) {
        let mut w = World::new(MAP, 4, seed, 0.05).unwrap();
        let ids = ["a", "b", "c", "d"];
        for id in ids { w.add_body(id).unwrap(); }
        let info = describe_map(MAP, 4).unwrap();
        for (t, (dx, dy, dash, who)) in script.into_iter().enumerate() {
            let r = w.step(&[cmd(ids[who], t as u64 + 1, dx, dy, dash)]);
            for b in &r.bodies {
                prop_assert!(b.x.is_finite() && b.y.is_finite() && b.vx.is_finite() && b.vy.is_finite());
                let (cx, cy) = (b.x.floor() as i64, b.y.floor() as i64);
                prop_assert!(cx >= 0 && cy >= 0 && (cx as usize) < info.width && (cy as usize) < info.height);
                prop_assert!(info.inside[cy as usize][cx as usize], "body left the building at {},{}", b.x, b.y);
            }
        }
    }
}
