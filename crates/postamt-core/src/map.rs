//! `.map` parser and validator (design document, section "Формат карты").
//!
//! Coordinates: x grows to the east (column), y grows to the south (row).
//! One cell is 1.0 world unit.

use serde::Serialize;
use std::collections::VecDeque;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub enum Cell {
    Floor,
    Wall,
    Counter, // C
    Boxes,   // B
    Packing, // P
    Scale,   // W
    Label,   // L
    Scanner, // S
    Outlet,  // O
    Trash,   // M
}

impl Cell {
    pub fn from_char(c: char) -> Option<Cell> {
        Some(match c {
            '_' => Cell::Floor,
            'D' => Cell::Wall,
            'C' => Cell::Counter,
            'B' => Cell::Boxes,
            'P' => Cell::Packing,
            'W' => Cell::Scale,
            'L' => Cell::Label,
            'S' => Cell::Scanner,
            'O' => Cell::Outlet,
            'M' => Cell::Trash,
            _ => return None,
        })
    }

    pub fn to_char(self) -> char {
        match self {
            Cell::Floor => '_',
            Cell::Wall => 'D',
            Cell::Counter => 'C',
            Cell::Boxes => 'B',
            Cell::Packing => 'P',
            Cell::Scale => 'W',
            Cell::Label => 'L',
            Cell::Scanner => 'S',
            Cell::Outlet => 'O',
            Cell::Trash => 'M',
        }
    }

    /// A station (anything that is neither floor nor wall).
    pub fn is_station(self) -> bool {
        !matches!(self, Cell::Floor | Cell::Wall)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum MapError {
    Empty,
    NotRectangular {
        row: usize,
        expected: usize,
        got: usize,
    },
    UnknownChar {
        x: usize,
        y: usize,
        ch: char,
    },
    /// A station other than `C` is outside the wall contour.
    StationOutside {
        x: usize,
        y: usize,
        ch: char,
    },
    /// `C` is not separated from the play area by exactly one wall cell.
    CounterNotAttached {
        x: usize,
        y: usize,
    },
    /// `C` is inside the play area.
    CounterInside {
        x: usize,
        y: usize,
    },
    MissingStation(char),
    NoPlayArea,
    /// Some floor cells or stations cannot be reached from the rest.
    Unreachable {
        x: usize,
        y: usize,
    },
    NotEnoughSpawns {
        have: usize,
        need: usize,
    },
}

impl std::fmt::Display for MapError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            MapError::Empty => write!(f, "map is empty"),
            MapError::NotRectangular { row, expected, got } => {
                write!(f, "row {row} has length {got}, expected {expected}")
            }
            MapError::UnknownChar { x, y, ch } => {
                write!(f, "unknown character {ch:?} at ({x},{y})")
            }
            MapError::StationOutside { x, y, ch } => {
                write!(f, "station {ch} at ({x},{y}) is outside the walls")
            }
            MapError::CounterNotAttached { x, y } => write!(
                f,
                "C at ({x},{y}) must be separated from the play area by exactly one wall cell"
            ),
            MapError::CounterInside { x, y } => write!(f, "C at ({x},{y}) is inside the walls"),
            MapError::MissingStation(c) => write!(f, "map has no station {c}"),
            MapError::NoPlayArea => write!(f, "no enclosed play area"),
            MapError::Unreachable { x, y } => write!(f, "cell ({x},{y}) is not reachable"),
            MapError::NotEnoughSpawns { have, need } => {
                write!(f, "only {have} spawn cells, need at least {need}")
            }
        }
    }
}

impl std::error::Error for MapError {}

#[derive(Clone, Debug)]
pub struct GameMap {
    pub width: usize,
    pub height: usize,
    cells: Vec<Cell>,
    /// true for cells inside the closed wall contour (walls themselves are false).
    inside: Vec<bool>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct Pos {
    pub x: usize,
    pub y: usize,
}

const DIRS: [(i32, i32); 4] = [(1, 0), (-1, 0), (0, 1), (0, -1)];

impl GameMap {
    /// Parse and fully validate a map. `max_players` is the room limit
    /// (the map must offer at least that many spawn cells).
    pub fn parse(text: &str, max_players: usize) -> Result<GameMap, MapError> {
        let lines: Vec<&str> = text
            .lines()
            .map(|l| l.trim_end_matches('\r'))
            .collect::<Vec<_>>();
        // drop trailing empty lines only
        let mut end = lines.len();
        while end > 0 && lines[end - 1].is_empty() {
            end -= 1;
        }
        let lines = &lines[..end];
        if lines.is_empty() {
            return Err(MapError::Empty);
        }
        let width = lines[0].chars().count();
        if width == 0 {
            return Err(MapError::Empty);
        }
        let height = lines.len();
        let mut cells = Vec::with_capacity(width * height);
        for (y, line) in lines.iter().enumerate() {
            let got = line.chars().count();
            if got != width {
                return Err(MapError::NotRectangular {
                    row: y,
                    expected: width,
                    got,
                });
            }
            for (x, ch) in line.chars().enumerate() {
                cells.push(Cell::from_char(ch).ok_or(MapError::UnknownChar { x, y, ch })?);
            }
        }
        let mut map = GameMap {
            width,
            height,
            cells,
            inside: vec![false; width * height],
        };
        map.compute_inside();
        map.validate(max_players)?;
        Ok(map)
    }

    pub fn cell(&self, x: usize, y: usize) -> Cell {
        self.cells[y * self.width + x]
    }

    /// Cell at signed coordinates; out of range reads as `Wall` (solid).
    pub fn cell_i(&self, x: i32, y: i32) -> Cell {
        if x < 0 || y < 0 || x as usize >= self.width || y as usize >= self.height {
            Cell::Wall
        } else {
            self.cell(x as usize, y as usize)
        }
    }

    pub fn is_inside(&self, x: usize, y: usize) -> bool {
        self.inside[y * self.width + x]
    }

    /// Whether a body can occupy the cell: interior floor only.
    pub fn is_walkable(&self, x: i32, y: i32) -> bool {
        if x < 0 || y < 0 || x as usize >= self.width || y as usize >= self.height {
            return false;
        }
        let (ux, uy) = (x as usize, y as usize);
        self.cell(ux, uy) == Cell::Floor && self.is_inside(ux, uy)
    }

    /// Solid for physics: everything except interior floor.
    pub fn is_solid(&self, x: i32, y: i32) -> bool {
        !self.is_walkable(x, y)
    }

    pub fn stations(&self, kind: Cell) -> Vec<Pos> {
        let mut v = Vec::new();
        for y in 0..self.height {
            for x in 0..self.width {
                if self.cell(x, y) == kind {
                    v.push(Pos { x, y });
                }
            }
        }
        v
    }

    /// Floor cells where a player may stand to interact with the station at `p`.
    /// For `C` this is the floor cell on the far side of the single wall cell.
    pub fn access_cells(&self, p: Pos) -> Vec<Pos> {
        let (px, py) = (p.x as i32, p.y as i32);
        let mut out = Vec::new();
        if self.cell(p.x, p.y) == Cell::Counter {
            for (dx, dy) in DIRS {
                if self.cell_i(px + dx, py + dy) == Cell::Wall
                    && self.is_walkable(px + 2 * dx, py + 2 * dy)
                {
                    out.push(Pos {
                        x: (px + 2 * dx) as usize,
                        y: (py + 2 * dy) as usize,
                    });
                }
            }
        } else {
            for (dx, dy) in DIRS {
                if self.is_walkable(px + dx, py + dy) {
                    out.push(Pos {
                        x: (px + dx) as usize,
                        y: (py + dy) as usize,
                    });
                }
            }
        }
        out
    }

    /// Spawn candidates: interior floor cells sharing a side with a wall `D`.
    pub fn spawn_cells(&self) -> Vec<Pos> {
        let mut v = Vec::new();
        for y in 0..self.height {
            for x in 0..self.width {
                if !self.is_walkable(x as i32, y as i32) {
                    continue;
                }
                let touches_wall = DIRS
                    .iter()
                    .any(|(dx, dy)| self.cell_i(x as i32 + dx, y as i32 + dy) == Cell::Wall);
                if touches_wall {
                    v.push(Pos { x, y });
                }
            }
        }
        v
    }

    pub fn to_text(&self) -> String {
        let mut s = String::new();
        for y in 0..self.height {
            for x in 0..self.width {
                s.push(self.cell(x, y).to_char());
            }
            s.push('\n');
        }
        s
    }

    /// Outside = reachable from the map border through non-wall cells (4-neighbourhood).
    fn compute_inside(&mut self) {
        let (w, h) = (self.width, self.height);
        let mut outside = vec![false; w * h];
        let mut q = VecDeque::new();
        for y in 0..h {
            for x in 0..w {
                let border = x == 0 || y == 0 || x == w - 1 || y == h - 1;
                if border && self.cell(x, y) != Cell::Wall {
                    outside[y * w + x] = true;
                    q.push_back((x, y));
                }
            }
        }
        while let Some((x, y)) = q.pop_front() {
            for (dx, dy) in DIRS {
                let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                if nx < 0 || ny < 0 || nx as usize >= w || ny as usize >= h {
                    continue;
                }
                let (nx, ny) = (nx as usize, ny as usize);
                if outside[ny * w + nx] || self.cell(nx, ny) == Cell::Wall {
                    continue;
                }
                outside[ny * w + nx] = true;
                q.push_back((nx, ny));
            }
        }
        for i in 0..w * h {
            self.inside[i] = self.cells[i] != Cell::Wall && !outside[i];
        }
    }

    fn validate(&self, max_players: usize) -> Result<(), MapError> {
        if !self.inside.iter().any(|&b| b) {
            return Err(MapError::NoPlayArea);
        }
        for y in 0..self.height {
            for x in 0..self.width {
                let c = self.cell(x, y);
                let inside = self.is_inside(x, y);
                match c {
                    Cell::Counter => {
                        if inside {
                            return Err(MapError::CounterInside { x, y });
                        }
                        if self.access_cells(Pos { x, y }).is_empty() {
                            return Err(MapError::CounterNotAttached { x, y });
                        }
                    }
                    Cell::Floor | Cell::Wall => {}
                    _ => {
                        if !inside {
                            return Err(MapError::StationOutside {
                                x,
                                y,
                                ch: c.to_char(),
                            });
                        }
                    }
                }
            }
        }
        for kind in [
            Cell::Boxes,
            Cell::Packing,
            Cell::Scale,
            Cell::Label,
            Cell::Scanner,
            Cell::Outlet,
            Cell::Trash,
            Cell::Counter,
        ] {
            if self.stations(kind).is_empty() {
                return Err(MapError::MissingStation(kind.to_char()));
            }
        }
        self.check_connectivity()?;
        let have = self.spawn_cells().len();
        if have < max_players {
            return Err(MapError::NotEnoughSpawns {
                have,
                need: max_players,
            });
        }
        Ok(())
    }

    /// All interior floor cells form one region, and every station (incl. `C`)
    /// has at least one reachable access cell.
    fn check_connectivity(&self) -> Result<(), MapError> {
        let (w, h) = (self.width, self.height);
        let start = (0..w * h)
            .find(|&i| self.is_walkable((i % w) as i32, (i / w) as i32))
            .map(|i| (i % w, i / w));
        let Some((sx, sy)) = start else {
            return Err(MapError::NoPlayArea);
        };
        let mut seen = vec![false; w * h];
        let mut q = VecDeque::new();
        seen[sy * w + sx] = true;
        q.push_back((sx, sy));
        while let Some((x, y)) = q.pop_front() {
            for (dx, dy) in DIRS {
                let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                if self.is_walkable(nx, ny) && !seen[ny as usize * w + nx as usize] {
                    seen[ny as usize * w + nx as usize] = true;
                    q.push_back((nx as usize, ny as usize));
                }
            }
        }
        for y in 0..h {
            for x in 0..w {
                if self.is_walkable(x as i32, y as i32) && !seen[y * w + x] {
                    return Err(MapError::Unreachable { x, y });
                }
                if self.cell(x, y).is_station() {
                    let ok = self
                        .access_cells(Pos { x, y })
                        .iter()
                        .any(|a| seen[a.y * w + a.x]);
                    if !ok {
                        return Err(MapError::Unreachable { x, y });
                    }
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEST_MAP: &str = include_str!("../../../maps/test.map");

    #[test]
    fn parses_reference_map() {
        let m = GameMap::parse(TEST_MAP, 4).expect("test.map must be valid");
        assert_eq!((m.width, m.height), (18, 17));
        assert_eq!(m.stations(Cell::Counter).len(), 4);
        assert_eq!(m.stations(Cell::Scanner), vec![Pos { x: 8, y: 7 }]);
        assert!(m.spawn_cells().len() >= 4);
        // round trip
        assert_eq!(m.to_text().trim_end(), TEST_MAP.trim_end());
    }

    #[test]
    fn counters_have_floor_across_wall() {
        let m = GameMap::parse(TEST_MAP, 4).unwrap();
        // C at (4,3): wall at (5,3), floor at (6,3)
        let a = m.access_cells(Pos { x: 4, y: 3 });
        assert!(a.contains(&Pos { x: 6, y: 3 }), "{a:?}");
        // C at (16,7): wall at (15,7), floor at (14,7)
        assert!(
            m.access_cells(Pos { x: 16, y: 7 })
                .contains(&Pos { x: 14, y: 7 })
        );
        // C at (10,15): wall at (10,14), floor at (10,13)
        assert!(
            m.access_cells(Pos { x: 10, y: 15 })
                .contains(&Pos { x: 10, y: 13 })
        );
    }

    #[test]
    fn spawns_touch_walls_and_are_inside() {
        let m = GameMap::parse(TEST_MAP, 4).unwrap();
        for p in m.spawn_cells() {
            assert!(m.is_walkable(p.x as i32, p.y as i32));
        }
    }

    #[test]
    fn rejects_non_rectangular() {
        let e = GameMap::parse("DDD\nD_\nDDD", 1).unwrap_err();
        assert!(matches!(e, MapError::NotRectangular { row: 1, .. }));
    }

    #[test]
    fn rejects_unknown_char() {
        let e = GameMap::parse("DDD\nDXD\nDDD", 1).unwrap_err();
        assert!(matches!(e, MapError::UnknownChar { ch: 'X', .. }));
    }

    #[test]
    fn rejects_station_outside() {
        let mut s = TEST_MAP.to_string();
        s.replace_range(0..1, "B"); // top-left corner is outside
        assert!(matches!(
            GameMap::parse(&s, 4).unwrap_err(),
            MapError::StationOutside {
                x: 0,
                y: 0,
                ch: 'B'
            }
        ));
    }

    #[test]
    fn rejects_counter_without_wall_neighbour() {
        let mut lines: Vec<String> = TEST_MAP.lines().map(String::from).collect();
        // move C at (10,15) one row down: no longer one wall away
        lines[15] = "__________________".into();
        lines[16] = "__________C_______".into();
        let s = lines.join("\n");
        assert!(matches!(
            GameMap::parse(&s, 4).unwrap_err(),
            MapError::CounterNotAttached { x: 10, y: 16 }
        ));
    }

    #[test]
    fn rejects_missing_station() {
        let s = TEST_MAP.replace('M', "_");
        assert_eq!(
            GameMap::parse(&s, 4).unwrap_err(),
            MapError::MissingStation('M')
        );
    }

    #[test]
    fn rejects_isolated_region() {
        // wall off the scanner area: a vertical wall that splits the room in two
        let mut lines: Vec<Vec<char>> = TEST_MAP.lines().map(|l| l.chars().collect()).collect();
        for row in lines.iter_mut().take(14).skip(3) {
            row[9] = 'D';
        }
        let s: String = lines
            .iter()
            .map(|r| r.iter().collect::<String>())
            .collect::<Vec<_>>()
            .join("\n");
        let e = GameMap::parse(&s, 4).unwrap_err();
        assert!(
            matches!(
                e,
                MapError::Unreachable { .. } | MapError::MissingStation(_)
            ),
            "{e:?}"
        );
    }

    #[test]
    fn rejects_too_many_players() {
        let e = GameMap::parse(TEST_MAP, 500).unwrap_err();
        assert!(matches!(e, MapError::NotEnoughSpawns { need: 500, .. }));
    }

    #[test]
    fn rejects_open_contour() {
        // knock a hole in the wall: everything becomes "outside"
        let s = TEST_MAP.replace("DDDDDDDDDDD_____", "DDDDD_DDDDD_____");
        let e = GameMap::parse(&s, 4).unwrap_err();
        assert!(
            matches!(e, MapError::StationOutside { .. } | MapError::NoPlayArea),
            "{e:?}"
        );
    }
}
