//! The boxes' wallpapers: which one each box has comes from the save, in the
//! game's order (Forest, City, Desert, ...). The pictures are drawn here, not
//! the game's own. Each has a landscape for the title bar and a pattern for
//! the box itself. The patterns are made of 2 x 2 pixel dots on even rows, so
//! the CRT's scanlines cross every one of them the same way.

use super::{rgb, Canvas, H, W, WHITE};

struct Look {
    /// The title bar's picture: its sky, top and bottom, and what stands in it.
    sky: [u16; 2],
    scene: Scene,
    /// The box: the ground, then the pattern's darker ('#') and lighter ('+') dots.
    ground: u16,
    dark: u16,
    light: u16,
    dots: &'static [&'static str],
}

#[derive(Clone, Copy)]
enum Scene {
    Trees(u16, u16),
    City,
    Dunes,
    Savanna,
    Peaks(u16, u16),
    Volcano,
    Snow,
    Cave,
    Beach,
    Seafloor,
    River,
    Sky,
    Center,
    Machine,
    Checks,
    Plain,
}

const fn look(sky: [u16; 2], scene: Scene, ground: u16, dark: u16, light: u16, dots: &'static [&'static str]) -> Look {
    Look { sky, scene, ground, dark, light, dots }
}

const DAY: [u16; 2] = [rgb(150, 206, 238), rgb(214, 238, 248)];

/// The game's sixteen, in the order the save numbers them.
const LOOKS: [Look; 16] = [
    // Forest: grass tufts
    look(DAY, Scene::Trees(rgb(84, 156, 72), rgb(126, 190, 96)), rgb(146, 204, 122), rgb(122, 184, 100), rgb(170, 220, 148),
        &["#  #", "#  #", " ## ", "", "  +"]),
    // City: paving stones
    look([rgb(168, 200, 232), rgb(232, 232, 240)], Scene::City, rgb(192, 200, 212), rgb(172, 180, 196), rgb(210, 216, 226),
        &["########", "#+      ", "#       ", "#       "]),
    // Desert: ripples in the sand
    look([rgb(248, 208, 144), rgb(252, 236, 196)], Scene::Dunes, rgb(236, 212, 152), rgb(218, 190, 126), rgb(246, 228, 180),
        &[" ###", "#   ##", "", "   ++"]),
    // Savanna: dry grass
    look([rgb(248, 176, 112), rgb(252, 224, 160)], Scene::Savanna, rgb(214, 200, 112), rgb(190, 172, 84), rgb(230, 220, 146),
        &["#   #", " # #", " # #", "", "+"]),
    // Crag: cracks
    look(DAY, Scene::Peaks(rgb(150, 122, 98), rgb(184, 156, 128)), rgb(202, 178, 148), rgb(178, 152, 122), rgb(220, 200, 174),
        &["##", "  #", "  ##", "    #", "+"]),
    // Volcano: embers
    look([rgb(96, 48, 56), rgb(216, 104, 64)], Scene::Volcano, rgb(206, 132, 110), rgb(182, 104, 86), rgb(244, 176, 112),
        &["  #", " #+#", "#+++#", " ###"]),
    // Snow: flakes
    look([rgb(168, 196, 228), rgb(232, 242, 250)], Scene::Snow, rgb(214, 230, 242), rgb(188, 210, 232), rgb(246, 250, 252),
        &["  +", "+ + +", " +++", "+ + +", "  +", "", "     #"]),
    // Cave: pebbles
    look([rgb(64, 56, 80), rgb(104, 92, 120)], Scene::Cave, rgb(152, 140, 160), rgb(130, 118, 140), rgb(174, 162, 180),
        &[" ++", "+  #", " ##", "", "     #"]),
    // Beach: shells and foam
    look(DAY, Scene::Beach, rgb(244, 226, 176), rgb(226, 202, 146), rgb(252, 242, 212),
        &["  #", " ###", "#+#+#", " ###"]),
    // Seafloor: bubbles
    look([rgb(56, 120, 184), rgb(40, 88, 152)], Scene::Seafloor, rgb(112, 172, 214), rgb(90, 150, 198), rgb(156, 204, 232),
        &[" ++", "+  +", "+  +", " ++", "", "     +"]),
    // River: waves
    look(DAY, Scene::River, rgb(140, 204, 226), rgb(112, 182, 212), rgb(180, 226, 240),
        &[" ##   ", "#  #  #", "    ##", "", " ++"]),
    // Sky: small clouds
    look([rgb(104, 176, 240), rgb(184, 224, 252)], Scene::Sky, rgb(164, 212, 246), rgb(142, 196, 238), rgb(214, 236, 252),
        &["  ++", " ++++", "++++++", " ####"]),
    // Pokémon Center: Poké Balls
    look([rgb(252, 208, 200), rgb(252, 236, 228)], Scene::Center, rgb(248, 206, 198), rgb(236, 176, 170), rgb(254, 236, 230),
        &[" ###", "#####", "##+##", "+++++", " +++"]),
    // Machine: plates with rivets
    look([rgb(72, 88, 112), rgb(112, 132, 156)], Scene::Machine, rgb(160, 176, 188), rgb(136, 152, 168), rgb(186, 200, 210),
        &["#######", "#+   +", "#", "#", "#+   +", "#"]),
    // Checks: a chessboard
    look([rgb(248, 224, 128), rgb(252, 240, 184)], Scene::Checks, rgb(248, 232, 168), rgb(238, 214, 138), rgb(248, 232, 168),
        &["########", "########", "########", "########", "########", "########", "########", "########"]),
    // Simple: a few dots
    look([rgb(200, 192, 228), rgb(228, 224, 244)], Scene::Plain, rgb(216, 210, 236), rgb(200, 192, 226), rgb(230, 226, 244),
        &["", "  ##", "  ##"]),
];

/// The special ones the game unlocks (16 to 23) are plain, each in a colour
/// of its own; any other number a save could hold is the first.
const SPECIAL: [[u16; 3]; 8] = [
    [rgb(244, 200, 220), rgb(232, 178, 204), rgb(252, 226, 238)],
    [rgb(176, 172, 188), rgb(156, 150, 170), rgb(200, 196, 210)],
    [rgb(188, 208, 160), rgb(168, 190, 138), rgb(210, 226, 188)],
    [rgb(244, 216, 160), rgb(230, 196, 134), rgb(252, 232, 194)],
    [rgb(172, 220, 208), rgb(148, 202, 190), rgb(202, 236, 228)],
    [rgb(236, 180, 160), rgb(220, 158, 136), rgb(246, 206, 192)],
    [rgb(180, 196, 236), rgb(158, 176, 222), rgb(206, 218, 246)],
    [rgb(212, 184, 228), rgb(194, 162, 214), rgb(230, 210, 242)],
];

/// The pattern repeats every TILE pixels both ways.
const TILE: usize = 32;

impl Canvas<'_> {
    /// Fill the box, from row `top` down, with wallpaper `n`.
    pub(super) fn wallpaper(&mut self, n: u8, top: usize) {
        let n = n as usize;
        let l = &LOOKS[if n < 16 { n } else if n < 24 { 15 } else { 0 }];
        let [ground, dark, light] = if (16..24).contains(&n) { SPECIAL[n - 16] } else { [l.ground, l.dark, l.light] };
        let mut tile = [ground; TILE * TILE];
        // the pattern twice, the second one half a tile across and down
        for (ox, oy) in [(0, 0), (8, 8)] {
            for (j, row) in l.dots.iter().enumerate() {
                for (i, ch) in row.bytes().enumerate() {
                    let c = match ch {
                        b'#' => dark,
                        b'+' => light,
                        _ => continue,
                    };
                    let (x, y) = ((ox + i) * 2 % TILE, (oy + j) * 2 % TILE);
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                        tile[(y + dy) * TILE + x + dx] = c;
                    }
                }
            }
        }
        for y in top..H {
            let row = (y - top) % TILE * TILE;
            for part in self.px[y * W..(y + 1) * W].chunks_mut(TILE) {
                part.copy_from_slice(&tile[row..row + part.len()]);
            }
        }
    }

    /// The title bar's landscape for wallpaper `n`, inside x, y, w, h.
    pub(super) fn landscape(&mut self, n: u8, x: i32, y: i32, w: i32, h: i32) {
        let n = n as usize;
        let l = &LOOKS[if n < 16 { n } else if n < 24 { 15 } else { 0 }];
        let sky = if (16..24).contains(&n) { [SPECIAL[n - 16][0], SPECIAL[n - 16][2]] } else { l.sky };
        self.fill(x, y, w, 14, sky[0]);
        self.fill(x, y + 14, w, h - 14, sky[1]);
        let mut p = Pane { c: self, x, y, w, h };
        p.draw(l.scene);
    }
}

/// The title bar's picture: drawing stays inside it. Heights count up from
/// its bottom edge.
struct Pane<'a, 'b> {
    c: &'a mut Canvas<'b>,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
}

impl Pane<'_, '_> {
    fn dot(&mut self, x: i32, up: i32, c: u16) {
        if (0..self.w).contains(&x) && (0..self.h).contains(&up) {
            self.c.put(self.x + x, self.y + self.h - 1 - up, c);
        }
    }

    fn rect(&mut self, x: i32, up: i32, w: i32, h: i32, c: u16) {
        for j in up..up + h {
            for i in x..x + w {
                self.dot(i, j, c);
            }
        }
    }

    fn oval(&mut self, cx: i32, up: i32, rx: i32, ry: i32, c: u16) {
        for j in -ry..=ry {
            for i in -rx..=rx {
                if i * i * ry * ry + j * j * rx * rx <= rx * rx * ry * ry {
                    self.dot(cx + i, up + j, c);
                }
            }
        }
    }

    /// A mountain: `half` wide either side of `cx` at the bottom, its right
    /// side in the shade and the top `cap` rows in another colour.
    fn peak(&mut self, cx: i32, half: i32, high: i32, [lit, shade, top]: [u16; 3], cap: i32) {
        for j in 0..high {
            let r = half * (high - j) / high;
            for i in -r..=r {
                let c = if j >= high - cap { top } else if i > 0 { shade } else { lit };
                self.dot(cx + i, j, c);
            }
        }
    }

    fn clouds(&mut self, c: u16) {
        for (x, up) in [(38, 24), (self.w - 58, 26)] {
            self.oval(x, up, 8, 3, c);
            self.oval(x + 7, up + 1, 6, 3, c);
        }
    }

    fn draw(&mut self, scene: Scene) {
        let w = self.w;
        match scene {
            Scene::Trees(dark, light) => {
                self.clouds(WHITE);
                for k in 0..w / 11 + 1 {
                    let (x, r) = (4 + k * 11 + k % 3 * 2, 5 + k * 7 % 3);
                    self.oval(x, r, r, r, dark);
                    self.oval(x - 1, r + 2, r - 2, r - 2, light);
                }
                self.rect(0, 0, w, 3, dark);
            }
            Scene::City => {
                self.clouds(WHITE);
                for k in 0..w / 15 + 1 {
                    let (x, high) = (k * 15, 9 + k * 37 % 13);
                    let c = [rgb(120, 136, 168), rgb(144, 156, 184), rgb(104, 120, 152)][k as usize % 3];
                    self.rect(x, 0, 14, high, c);
                    for up in (3..high - 2).step_by(4) {
                        for i in [3, 7, 11] {
                            self.rect(x + i - 1, up, 2, 2, if (k + up + i) % 5 < 3 { rgb(252, 236, 160) } else { rgb(88, 100, 128) });
                        }
                    }
                }
            }
            Scene::Dunes => {
                self.oval(w - 40, 23, 6, 6, rgb(252, 244, 208));
                for (x, rx, ry, c) in [(50, 90, 11, rgb(232, 196, 120)), (170, 100, 13, rgb(224, 184, 108)), (110, 70, 7, rgb(240, 208, 136))] {
                    self.oval(x, 0, rx, ry, c);
                }
                let green = rgb(88, 148, 88);
                for x in [22, 206] {
                    self.rect(x, 7, 4, 14, green);
                    self.rect(x - 5, 12, 5, 3, green);
                    self.rect(x - 5, 12, 3, 6, green);
                    self.rect(x + 4, 10, 5, 3, green);
                    self.rect(x + 6, 10, 3, 6, green);
                }
            }
            Scene::Savanna => {
                self.oval(w / 2 + 70, 12, 10, 10, rgb(252, 240, 184));
                self.rect(0, 0, w, 6, rgb(196, 168, 80));
                for x in [26, 84, 214] {
                    self.rect(x, 5, 3, 13, rgb(120, 84, 56));
                    self.oval(x + 1, 19, 16, 4, rgb(120, 140, 56));
                    self.oval(x - 3, 21, 10, 3, rgb(150, 168, 72));
                }
            }
            Scene::Peaks(shade, lit) => {
                self.clouds(WHITE);
                for (x, half, high) in [(20, 34, 18), (76, 30, 13), (128, 38, 20), (182, 32, 14), (222, 36, 21)] {
                    self.peak(x, half, high, [lit, shade, lit], 0);
                }
            }
            Scene::Volcano => {
                let rock = [rgb(112, 72, 72), rgb(80, 48, 56), rgb(112, 72, 72)];
                self.peak(30, 40, 14, rock, 0);
                self.peak(206, 44, 22, rock, 0);
                self.peak(96, 36, 11, rock, 0);
                // the crater, a stream of lava down each side, and smoke
                for j in 3..22 {
                    self.rect(205 - (22 - j) / 2, j, 2, 1, rgb(248, 120, 48));
                    self.rect(206 + (22 - j) / 3, j, 2, 1, rgb(252, 168, 64));
                }
                for (x, up, r) in [(207, 25, 4), (213, 28, 6), (222, 30, 7)] {
                    self.oval(x, up, r, r / 2, rgb(148, 104, 108));
                }
                self.rect(0, 0, w, 3, rgb(248, 120, 48));
            }
            Scene::Snow => {
                self.rect(0, 0, w, 5, WHITE);
                for k in 0..w / 26 + 1 {
                    let (x, high) = (10 + k * 26, 14 + k * 5 % 8);
                    let pine = rgb(88, 136, 136);
                    self.peak(x, 8, high, [pine, rgb(72, 116, 124), WHITE], 6);
                    self.rect(x - 5, 5, 6, 2, WHITE);
                }
                for k in 0..20 {
                    self.rect(k * 53 % w, 8 + k * 17 % 22, 2, 2, WHITE);
                }
            }
            Scene::Cave => {
                let (rock, edge) = (rgb(72, 60, 84), rgb(136, 120, 152));
                for k in 0..w / 12 + 1 {
                    let (x, high) = (k * 12 + 4, 5 + k * 11 % 9);
                    self.peak(x, 7, high, [edge, rock, edge], 0);
                    for j in 0..12 - k * 7 % 8 {
                        let r = 5 - j / 2;
                        self.rect(x + 5 - r, 31 - j, 2 * r.max(0) + 1, 1, rgb(48, 40, 60));
                    }
                }
            }
            Scene::Beach => {
                self.clouds(WHITE);
                self.rect(0, 0, w, 13, rgb(72, 160, 212));
                for k in 0..w / 18 + 1 {
                    self.rect(k * 18 + 4, 9, 8, 2, rgb(168, 220, 240));
                }
                self.oval(40, 0, 70, 7, rgb(244, 220, 160));
                self.oval(210, 0, 60, 6, rgb(244, 220, 160));
                for x in [20, 216] {
                    for j in 0..15 {
                        self.rect(x + j / 5, 5 + j, 3, 1, rgb(152, 108, 72));
                    }
                    for (dx, dy) in [(-8, 0), (8, 0), (-5, 3), (6, 3)] {
                        self.oval(x + 4 + dx, 20 + dy, 6, 2, rgb(80, 160, 88));
                    }
                }
            }
            Scene::Seafloor => {
                self.rect(0, 0, w, 4, rgb(200, 184, 136));
                for k in 0..w / 17 + 1 {
                    let x = 5 + k * 17;
                    let c = [rgb(64, 160, 120), rgb(224, 112, 128), rgb(88, 184, 136)][k as usize % 3];
                    for j in 0..10 + k * 5 % 9 {
                        self.rect(x + [0, 1, 2, 1][j as usize / 2 % 4], 3 + j, 3, 1, c);
                    }
                    self.oval(x + 8, 12 + k * 13 % 16, 2, 2, rgb(168, 212, 240));
                }
            }
            Scene::River => {
                self.clouds(WHITE);
                self.rect(0, 11, w, 5, rgb(120, 188, 96));
                self.rect(0, 0, w, 11, rgb(80, 168, 216));
                for k in 0..w / 14 + 1 {
                    self.rect(k * 14, 7, 7, 2, rgb(176, 224, 244));
                    self.rect(k * 14 + 7, 3, 7, 2, rgb(136, 204, 236));
                }
                for x in [14, 20, 26, 208, 214, 220] {
                    self.rect(x, 5, 2, 13, rgb(80, 148, 80));
                    self.rect(x - 1, 17, 4, 5, rgb(144, 100, 64));
                }
            }
            Scene::Sky => {
                for (x, up, r) in [(24, 5, 15), (70, 22, 11), (118, 3, 18), (168, 24, 10), (212, 6, 17)] {
                    self.oval(x, up, r, r / 3 + 1, WHITE);
                    self.oval(x + r / 2, up + 3, r / 2, r / 3 + 1, WHITE);
                    self.oval(x - r / 3, up + 2, r / 3, r / 4 + 1, WHITE);
                }
            }
            Scene::Center => {
                self.rect(0, 0, w, 4, rgb(224, 208, 200));
                for x in [8, 190] {
                    self.rect(x, 3, 40, 12, rgb(248, 244, 240));
                    self.rect(x - 3, 14, 46, 8, rgb(224, 80, 72));
                    self.rect(x + 1, 22, 38, 3, rgb(240, 120, 104));
                    self.rect(x + 14, 3, 12, 9, rgb(136, 192, 224));
                    self.oval(x + 20, 18, 3, 3, WHITE);
                }
            }
            Scene::Machine => {
                for k in 0..w / 24 + 1 {
                    let x = k * 24;
                    self.rect(x + 1, 0, 22, 20 + k * 5 % 9, rgb(88, 104, 128));
                    self.rect(x + 4, 4, 16, 9, rgb(48, 60, 80));
                    self.rect(x + 6, 7, 4 + k * 3 % 9, 2, rgb(104, 224, 200));
                    self.rect(x + 5, 15, 3, 2, rgb(248, 104, 88));
                    self.rect(x + 10, 15, 3, 2, rgb(248, 216, 104));
                }
            }
            Scene::Checks => {
                for j in 0..4 {
                    for k in 0..w / 8 + 1 {
                        if (j + k) % 2 == 0 {
                            self.rect(k * 8, j * 8, 8, 8, rgb(240, 188, 88));
                        }
                    }
                }
            }
            Scene::Plain => {
                let line = rgb(250, 248, 252);
                self.rect(0, 4, w, 2, line);
                self.rect(0, 26, w, 2, line);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::*;

    #[test]
    fn every_wallpaper_looks_different() {
        let draw = |n: u8| {
            let mut px = vec![0u16; W * H];
            render_box(&mut px, &BoxView { name: "BOX".into(), wallpaper: n, ..Default::default() }, &[], Arrows::default(), 0);
            px
        };
        let all: Vec<_> = (0..24).map(draw).collect();
        for a in 0..24 {
            for b in 0..a {
                assert!(all[a][..W * 46] != all[b][..W * 46], "titles of {a} and {b}");
                assert!(all[a][W * 46..] != all[b][W * 46..], "boxes {a} and {b}");
            }
            // each pair of rows is the same, so the scanlines cross it evenly
            for y in (46..H).step_by(2) {
                assert!(all[a][y * W..(y + 1) * W] == all[a][(y + 1) * W..(y + 2) * W]);
            }
        }
        // a number no game writes: the first
        assert!(draw(200) == all[0]);
    }
}
