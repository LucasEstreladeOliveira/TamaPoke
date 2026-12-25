//! The link's own screen: the boxes of the save the DSi last opened, one at a
//! time (the keyboard's two grey buttons turn them), as the game shows a box: the box's name in a bar with arrows, and its 30
//! Pokémon as animated sprites (the pack's, the same ones the DSi lists use)
//! on a grassy wallpaper. 320 x 240 pixels, RGB565, drawn into a buffer the
//! device sends to the display (and the Mac turns into PNGs for previews).

use crate::font;
use crate::gen5;
use crate::savefile::{Save, Where};
use crate::tables::Tables;
use crate::text::ds_text;
use serde::{Deserialize, Serialize};

pub const W: usize = 320;
pub const H: usize = 240;
pub const COLS: usize = 6;
pub const ROWS: usize = 5;

/// What the screen shows of one box; kept in the state partition so it is
/// back on screen after a restart.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Default)]
pub struct BoxView {
    pub name: String,
    pub trainer: String,
    /// 30 slots, row by row.
    pub slots: Vec<Option<Slot>>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Slot {
    /// National Pokédex number (0 when the tables don't know the species).
    pub nat: u16,
    pub shiny: bool,
    pub egg: bool,
    pub nick: String,
}

/// Every box of a save, in order.
pub fn box_views(sv: &Save, tables: Option<&Tables>) -> Vec<BoxView> {
    let trainer = sv.trainer().name;
    sv.box_names().into_iter().enumerate().map(|(b, name)| box_view(sv, tables, b, name, trainer.clone())).collect()
}

fn box_view(sv: &Save, tables: Option<&Tables>, b: usize, name: String, trainer: String) -> BoxView {
    let slots = (0..30)
        .map(|s| {
            let plain = sv.get(Where::Box(b as i64, s)).ok().flatten()?;
            let p = gen5::parse(&plain);
            if p.species == 0 {
                return None;
            }
            let nat = tables.and_then(|t| t.to_nat(p.species as u32)).unwrap_or(0) as u16;
            Some(Slot { nat, shiny: p.shiny, egg: p.egg, nick: p.nickname })
        })
        .collect();
    BoxView { name, trainer, slots }
}

/// The sprite for one slot, from the pack's sprites.pak (eggs and empty slots
/// get none; so does a species the pack has no sprite for).
fn load_sprite(pak: Option<&crate::pak::Pak>, slot: Option<&Slot>) -> Option<Sprite> {
    let s = slot.filter(|s| !s.egg && s.nat > 0)?;
    let key = format!("{:04}{}", s.nat, if s.shiny { "s" } else { "" });
    let mut bytes = pak?.get(&key).ok().flatten().filter(|b| !b.is_empty());
    if bytes.is_none() && s.shiny {
        bytes = pak?.get(&format!("{:04}", s.nat)).ok().flatten().filter(|b| !b.is_empty());
    }
    parse_sprite(&bytes?)
}

/// The boxes, which one is on the screen, and its sprites. Only the box on the
/// screen has its sprites in memory. They load a few at a time, so turning to
/// another box shows it at once and its Pokémon appear as they come in.
#[derive(Default)]
pub struct Boxes {
    views: Vec<BoxView>,
    at: usize,
    sprites: Vec<Option<Sprite>>,
    /// Slots whose sprite hasn't been looked for yet.
    todo: Vec<usize>,
}

impl Boxes {
    pub fn new(views: Vec<BoxView>, at: usize) -> Boxes {
        let mut b = Boxes { at, ..Default::default() };
        b.set(views);
        b
    }

    /// New contents (the DSi opened a save or traded): stay on the same box,
    /// and keep the sprites of the slots that didn't change.
    pub fn set(&mut self, views: Vec<BoxView>) {
        let before = self.view().cloned().unwrap_or_default();
        let had = std::mem::take(&mut self.todo);
        self.views = views;
        if self.at >= self.views.len() {
            self.at = 0;
        }
        let n = self.view().map_or(0, |v| v.slots.len());
        self.sprites.resize_with(n, || None);
        for i in 0..n {
            if had.contains(&i) || before.slots.get(i) != Some(&self.views[self.at].slots[i]) {
                self.sprites[i] = None;
                self.todo.push(i);
            }
        }
    }

    /// Go `by` boxes to the right (left when negative), round past either end
    /// as in the game. False when that's the box already on the screen.
    pub fn turn(&mut self, by: i32) -> bool {
        let n = self.views.len() as i32;
        if n == 0 || by % n == 0 {
            return false;
        }
        self.at = (self.at as i32 + by).rem_euclid(n) as usize;
        let slots = self.views[self.at].slots.len();
        self.sprites.clear();
        self.sprites.resize_with(slots, || None);
        self.todo = (0..slots).collect();
        true
    }

    /// Load the sprites still missing, for as long as `go_on` says so.
    pub fn load(&mut self, pak: Option<&crate::pak::Pak>, mut go_on: impl FnMut() -> bool) {
        while !self.todo.is_empty() && go_on() {
            let i = self.todo.remove(0);
            self.sprites[i] = load_sprite(pak, self.views[self.at].slots[i].as_ref());
        }
    }

    pub fn loading(&self) -> bool {
        !self.todo.is_empty()
    }

    /// Which box is on the screen (0 = the first).
    pub fn at(&self) -> usize {
        self.at
    }

    pub fn view(&self) -> Option<&BoxView> {
        self.views.get(self.at)
    }

    pub fn views(&self) -> &[BoxView] {
        &self.views
    }

    pub fn sprites(&self) -> &[Option<Sprite>] {
        &self.sprites
    }
}

/// A sprite from the pack (`ds_sprite` in link/server.py): 'S', width,
/// height, frame count, a duration per frame (1/60 s), a pad byte to keep it
/// even, then each frame in DS colour (bit 15 set = opaque).
#[derive(Clone, Debug)]
pub struct Sprite {
    pub w: usize,
    pub h: usize,
    pub durations: Vec<u8>,
    pub frames: Vec<Vec<u16>>,
}

pub fn parse_sprite(b: &[u8]) -> Option<Sprite> {
    if b.len() < 4 || b[0] != b'S' {
        return None;
    }
    let (w, h, n) = (b[1] as usize, b[2] as usize, b[3] as usize);
    let head = 4 + n;
    let start = head + head % 2;
    if w == 0 || h == 0 || n == 0 || b.len() < start + n * w * h * 2 {
        return None;
    }
    let px: Vec<u16> = b[start..start + n * w * h * 2].chunks(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
    Some(Sprite { w, h, durations: b[4..head].to_vec(), frames: px.chunks(w * h).map(<[u16]>::to_vec).collect() })
}

impl Sprite {
    /// The frame showing at `ticks` (1/60 s).
    fn frame_at(&self, ticks: u64) -> &[u16] {
        let total: u64 = self.durations.iter().map(|&d| d.max(1) as u64).sum();
        let mut t = ticks % total.max(1);
        for (i, &d) in self.durations.iter().enumerate() {
            if t < d.max(1) as u64 {
                return &self.frames[i];
            }
            t -= d.max(1) as u64;
        }
        &self.frames[0]
    }
}

// ---- colours (taken from the reference screenshot) and drawing

const fn rgb(r: u8, g: u8, b: u8) -> u16 {
    ((r as u16 >> 3) << 11) | ((g as u16 >> 2) << 5) | (b as u16 >> 3)
}

const CREAM: u16 = rgb(248, 242, 222);
const CREAM_DARK: u16 = rgb(224, 214, 186);
const FRAME: u16 = rgb(104, 110, 128);
const FRAME_DARK: u16 = rgb(72, 76, 92);
const BUTTON: u16 = rgb(214, 216, 226);
const BUTTON_LIT: u16 = rgb(255, 196, 72);
const SKY_TOP: u16 = rgb(150, 206, 238);
const SKY_LOW: u16 = rgb(214, 238, 248);
const TREE: u16 = rgb(84, 156, 72);
const TREE_LIGHT: u16 = rgb(126, 190, 96);
const GRASS: u16 = rgb(146, 204, 122);
const GRASS_MARK: u16 = rgb(120, 180, 98);
const GRASS_SPARK: u16 = rgb(168, 218, 146);
const WHITE: u16 = rgb(250, 250, 250);
const INK: u16 = rgb(52, 56, 72);
const EGG: u16 = rgb(250, 244, 214);
const EGG_LINE: u16 = rgb(150, 132, 84);
const EGG_SPOT: u16 = rgb(120, 192, 96);
const BALL_RED: u16 = rgb(224, 72, 64);

pub fn ds_to_565(v: u16) -> u16 {
    let (r, g, b) = (v & 31, (v >> 5) & 31, (v >> 10) & 31);
    (r << 11) | ((g << 1 | g >> 4) << 5) | b
}

pub struct Canvas<'a> {
    pub px: &'a mut [u16],
}

impl Canvas<'_> {
    fn put(&mut self, x: i32, y: i32, c: u16) {
        if (0..W as i32).contains(&x) && (0..H as i32).contains(&y) {
            self.px[y as usize * W + x as usize] = c;
        }
    }

    fn fill(&mut self, x: i32, y: i32, w: i32, h: i32, c: u16) {
        for j in y.max(0)..(y + h).min(H as i32) {
            for i in x.max(0)..(x + w).min(W as i32) {
                self.px[j as usize * W + i as usize] = c;
            }
        }
    }

    /// A rectangle with its corners cut by `r` pixels (pixel-art rounding).
    fn round_rect(&mut self, x: i32, y: i32, w: i32, h: i32, r: i32, c: u16) {
        for j in 0..h {
            let d = if j < r { r - j } else if j >= h - r { j - (h - r - 1) } else { 0 };
            let cut = if d > 0 { (d * d) / r.max(1) } else { 0 };
            self.fill(x + cut, y + j, w - 2 * cut, 1, c);
        }
    }

    /// A framed panel: an outer border, then the fill.
    fn panel(&mut self, x: i32, y: i32, w: i32, h: i32, border: u16, fill: u16) {
        self.round_rect(x, y, w, h, 4, border);
        self.round_rect(x + 2, y + 2, w - 4, h - 4, 3, fill);
    }

    fn text_w(s: &str, scale: i32) -> i32 {
        let w: i32 = s.bytes().map(|ch| (font::WIDTH[(ch & 127) as usize] as i32 + 1) * scale).sum();
        (w - scale).max(0)
    }

    fn text(&mut self, mut x: i32, y: i32, s: &str, c: u16, scale: i32) {
        for ch in s.bytes() {
            let ch = if ch < 128 { ch } else { b'?' } as usize;
            let w = font::WIDTH[ch] as i32;
            for (j, row) in font::ROWS[ch].iter().enumerate() {
                for i in 0..w {
                    if row >> i & 1 == 1 {
                        self.fill(x + i * scale, y + j as i32 * scale, scale, scale, c);
                    }
                }
            }
            x += (w + 1) * scale;
        }
    }

    /// Text with a dark outline all round, like the game's box titles.
    fn text_outlined(&mut self, x: i32, y: i32, s: &str, c: u16, outline: u16, scale: i32) {
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)] {
            self.text(x + dx, y + dy, s, outline, scale);
        }
        self.text(x, y, s, c, scale);
    }

    fn sprite(&mut self, x: i32, y: i32, frame: &[u16], w: usize, h: usize) {
        for j in 0..h {
            for i in 0..w {
                let v = frame[j * w + i];
                if v & 0x8000 != 0 {
                    self.put(x + i as i32, y + j as i32, ds_to_565(v));
                }
            }
        }
    }

    fn ellipse(&mut self, cx: i32, cy: i32, rx: i32, ry: i32, c: u16) {
        for j in -ry..=ry {
            for i in -rx..=rx {
                if i * i * ry * ry + j * j * rx * rx <= rx * rx * ry * ry {
                    self.put(cx + i, cy + j, c);
                }
            }
        }
    }

    fn egg(&mut self, cx: i32, cy: i32) {
        self.ellipse(cx, cy, 10, 13, EGG_LINE);
        self.ellipse(cx, cy, 9, 12, EGG);
        self.ellipse(cx - 3, cy - 4, 3, 3, EGG_SPOT);
        self.ellipse(cx + 4, cy + 4, 2, 3, EGG_SPOT);
        self.fill(cx - 5, cy + 1, 2, 2, EGG_SPOT);
    }

    /// For a Pokémon the pack has no sprite for.
    fn ball(&mut self, cx: i32, cy: i32) {
        self.ellipse(cx, cy, 9, 9, INK);
        self.ellipse(cx, cy, 8, 8, WHITE);
        for j in -8..0 {
            for i in -8..=8 {
                if i * i + j * j <= 64 {
                    self.put(cx + i, cy + j, BALL_RED);
                }
            }
        }
        self.fill(cx - 8, cy - 1, 17, 2, INK);
        self.ellipse(cx, cy, 3, 3, INK);
        self.ellipse(cx, cy, 2, 2, WHITE);
    }

    fn wallpaper(&mut self, top: i32) {
        for y in top..H as i32 {
            for x in 0..W as i32 {
                let (cx, cy) = (x.rem_euclid(26), (y - top).rem_euclid(22));
                let shift = if ((y - top) / 22) % 2 == 1 { 13 } else { 0 };
                let gx = (x + shift).rem_euclid(26);
                let c = if (gx == 4 || gx == 7) && (9..13).contains(&cy) {
                    GRASS_MARK // a tuft: two short blades
                } else if (cx + shift / 2).rem_euclid(26) == 18 && cy == 3 || (cx + shift / 2).rem_euclid(26) == 17 && cy == 4 && x % 2 == 0 {
                    GRASS_SPARK
                } else {
                    GRASS
                };
                self.px[y as usize * W + x as usize] = c;
            }
        }
    }

    fn arrow_button(&mut self, x: i32, y: i32, left: bool, lit: bool) {
        self.panel(x, y, 30, 32, FRAME, if lit { BUTTON_LIT } else { BUTTON });
        for k in 0..8 {
            let (h, dx) = (2 * k + 1, if left { k } else { 7 - k });
            self.fill(x + 11 + dx, y + 16 - k - 1 + 0, 1, h, FRAME_DARK);
        }
    }

    /// The bar across the top: arrows and a framed landscape with the title.
    fn header(&mut self, title: &str, lit: Arrows) {
        self.fill(0, 0, W as i32, 44, CREAM);
        self.fill(0, 42, W as i32, 2, CREAM_DARK);
        self.fill(0, 44, W as i32, 2, FRAME);
        self.arrow_button(4, 6, true, lit.left);
        self.arrow_button(W as i32 - 34, 6, false, lit.right);
        let (px, py, pw, ph) = (40, 4, W as i32 - 80, 36);
        self.panel(px, py, pw, ph, FRAME, SKY_LOW);
        for j in 0..ph - 4 {
            let c = if j < 14 { SKY_TOP } else { SKY_LOW };
            self.fill(px + 2, py + 2 + j, pw - 4, 1, c);
        }
        // a line of round trees along the bottom of the picture
        let base = py + ph - 3;
        for k in 0..((pw - 4) / 11) {
            let tx = px + 6 + k * 11 + (k % 3) * 2;
            let r = 5 + (k * 7 % 3);
            self.ellipse(tx, base - r + 1, r, r, TREE);
            self.ellipse(tx - 1, base - r - 1, r - 2, r - 2, TREE_LIGHT);
        }
        self.fill(px + 2, base - 2, pw - 4, 2, TREE);
        // a few clouds
        for (cx, cy) in [(px + 40, py + 9), (px + pw - 60, py + 7)] {
            self.ellipse(cx, cy, 8, 3, WHITE);
            self.ellipse(cx + 7, cy - 1, 6, 3, WHITE);
        }
        let mut t: String = ds_text(title).chars().take(16).collect();
        if t.trim().is_empty() {
            t = "BOX 1".into();
        }
        let tw = Self::text_w(&t, 2);
        self.text_outlined(px + (pw - tw) / 2, py + (ph - 16) / 2 + 1, &t, WHITE, FRAME_DARK, 2);
    }
}

/// Which of the header's arrows are lit: the ones whose button is pressed.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Arrows {
    pub left: bool,
    pub right: bool,
}

/// Draw `view` at `ms` milliseconds (for the animation). `sprites[i]` is slot
/// i's sprite when the pack has one.
pub fn render_box(px: &mut [u16], view: &BoxView, sprites: &[Option<Sprite>], lit: Arrows, ms: u64) {
    let mut c = Canvas { px };
    c.header(&view.name, lit);
    let top = 46;
    c.wallpaper(top);
    let (cw, ch) = (W as i32 / COLS as i32, (H as i32 - top) / ROWS as i32);
    let ticks = ms * 60 / 1000;
    for (i, slot) in view.slots.iter().enumerate().take(COLS * ROWS) {
        let Some(slot) = slot else { continue };
        let (cx, cy) = ((i % COLS) as i32 * cw + cw / 2, top + (i / COLS) as i32 * ch + ch / 2);
        if slot.egg {
            c.egg(cx, cy);
            continue;
        }
        match sprites.get(i).and_then(Option::as_ref) {
            // each slot starts its loop a little later, so they don't all move together
            Some(s) => c.sprite(cx - s.w as i32 / 2, cy - s.h as i32 / 2, s.frame_at(ticks + i as u64 * 7), s.w, s.h),
            None => c.ball(cx, cy),
        }
    }
}

/// How long a box takes to slide in.
pub const SLIDE_MS: u64 = 240;

/// Turning to another box, `ms` after the press: the frame in `px` (the new
/// box, already drawn) pushes `old` (the frame of the box before) out of the
/// way. Going right it comes in from the right, going left from the left. The
/// title and its landscape slide along; the bar and its arrows stay. From
/// SLIDE_MS on it leaves the frame be.
pub fn slide(px: &mut [u16], old: &[u16], right: bool, ms: u64) {
    if ms >= SLIDE_MS {
        return;
    }
    let k = ease_out(ms as f32 / SLIDE_MS as f32);
    // the landscape inside its frame, then the box below the bar
    for (rows, x0, x1) in [(6..38, 42, W - 42), (46..H, 0, W)] {
        let w = x1 - x0;
        let gone = (k * w as f32) as usize; // how much of the old one has left
        let mut new = [0u16; W];
        for y in rows {
            let row = &mut px[y * W + x0..y * W + x1];
            let was = &old[y * W + x0..y * W + x1];
            new[..w].copy_from_slice(row);
            // a dark edge where the two meet
            if right {
                row[..w - gone].copy_from_slice(&was[gone..]);
                row[w - gone..].copy_from_slice(&new[..gone]);
                row[(w - gone).saturating_sub(2)..w - gone].fill(FRAME_DARK);
            } else {
                row[gone..].copy_from_slice(&was[..w - gone]);
                row[..gone].copy_from_slice(&new[w - gone..w]);
                row[gone..(gone + 2).min(w)].fill(FRAME_DARK);
            }
        }
    }
}

/// A message on the wallpaper (before any save, in setup, ...).
pub fn render_message(px: &mut [u16], title: &str, lines: &[String]) {
    let mut c = Canvas { px };
    c.header(title, Arrows::default());
    c.wallpaper(46);
    let (x, w) = (22, W as i32 - 44);
    let h = 24 + lines.len() as i32 * 14;
    let y = 46 + ((H as i32 - 46) - h) / 2;
    c.panel(x, y, w, h, FRAME, WHITE);
    for (k, line) in lines.iter().enumerate() {
        let t = ds_text(line);
        let tw = Canvas::text_w(&t, 1);
        c.text(x + (w - tw) / 2, y + 12 + k as i32 * 14, &t, INK, 1);
    }
}

// ---- the boot: the screen turns on like an old CRT set, onto the box (or
// the message) the PC shows. The caller draws the frame as usual, then
// `crt_on` turns it into what a warming tube would show at that moment.

/// How long the tube takes to warm up.
pub const BOOT_MS: u64 = 3000;

fn ease_out(t: f32) -> f32 {
    1.0 - (1.0 - t.clamp(0.0, 1.0)).powi(3)
}

fn smooth(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn unpack(p: u16) -> [f32; 3] {
    [((p >> 11) & 31) as f32 / 31.0, ((p >> 5) & 63) as f32 / 63.0, (p & 31) as f32 / 31.0]
}

fn pack(c: [f32; 3]) -> u16 {
    let q = |v: f32, m: f32| (v.clamp(0.0, 1.0) * m + 0.5) as u16;
    (q(c[0], 31.0) << 11) | (q(c[1], 63.0) << 5) | q(c[2], 31.0)
}

/// The glow of the electron beam: a cool white.
const BEAM: [f32; 3] = [0.86, 0.93, 1.0];

/// Turn the frame in `px` (already drawn) into the tube warming up at `ms`
/// after power on: black, a dot of light, a line across the middle, the
/// picture opening out of it washed out, then the colours slowly coming up
/// with a rolling bar and dark corners. From BOOT_MS on it leaves the frame be.
pub fn crt_on(px: &mut [u16], ms: u64) {
    if ms >= BOOT_MS {
        return;
    }
    let t = ms as f32;
    let (w, h) = (W as f32, H as f32);
    let (cx, cy) = (w / 2.0, h / 2.0);
    if t < 420.0 {
        // the dot, then the line: nothing of the picture yet
        let dot = ease_out(t / 180.0);
        let len = if t < 180.0 { 0.0 } else { ease_out((t - 180.0) / 240.0) * w / 2.0 };
        for y in 0..H {
            for x in 0..W {
                let (dx, dy) = ((x as f32 + 0.5 - cx).abs(), y as f32 + 0.5 - cy);
                let along = (dx - len).max(0.0);
                let d2 = along * along + dy * dy * 9.0;
                let r = 1.0 + 3.0 * dot;
                let core = (-d2 / (r * r)).exp() * dot;
                let halo = (-(along * along + dy * dy) / 400.0).exp() * 0.25 * dot;
                let k = (core + halo).min(1.0);
                px[y * W + x] = pack([BEAM[0] * k, BEAM[1] * k, BEAM[2] * k]);
            }
        }
        return;
    }
    let src = px.to_vec();
    // how much of the height the picture fills (it opens out of the line)
    let open = ease_out((t - 420.0) / 520.0);
    let band = (2.0 + open * (h - 2.0)).min(h);
    let top = cy - band / 2.0;
    // the warm-up, 0 to 1, after the picture is open
    let warm = smooth((t - 900.0) / (BOOT_MS as f32 - 900.0));
    let wash = (1.0 - open) * 0.85 + 0.35 * (1.0 - warm).powi(2);   // washed out at first
    let bright = 0.55 + 0.45 * warm;
    let sat = 0.25 + 0.75 * warm;
    let scan = 0.30 * (1.0 - warm);
    let vig = 0.75 * (1.0 - warm);
    // a brighter bar rolling down the screen, fading as the tube settles
    let roll_y = (t * 0.16) % (h + 60.0) - 30.0;
    let roll = 0.22 * (1.0 - warm);
    for y in 0..H {
        let fy = y as f32 + 0.5;
        if fy < top || fy > top + band {
            px[y * W..(y + 1) * W].fill(0);
            continue;
        }
        let sy = (((fy - top) / band) * h) as usize;
        let row = &src[sy.min(H - 1) * W..(sy.min(H - 1) + 1) * W];
        // the band's edges glow while it opens
        let edge = (1.0 - open) * (-((fy - top).min(top + band - fy)).powi(2) / 6.0).exp();
        let line = if y % 2 == 1 { 1.0 - scan } else { 1.0 };
        let rb = 1.0 + roll * (-(fy - roll_y).powi(2) / 300.0).exp();
        let ny = (fy - cy) / cy;
        for x in 0..W {
            let nx = (x as f32 + 0.5 - cx) / cx;
            let v = 1.0 - vig * (nx * nx * 0.55 + ny * ny * 0.45).min(1.0);
            let c = unpack(row[x]);
            let grey = c[0] * 0.30 + c[1] * 0.59 + c[2] * 0.11;
            let k = bright * line * rb * v;
            let mut o = [0.0; 3];
            for i in 0..3 {
                let s = grey + (c[i] - grey) * sat;
                o[i] = (s * k) * (1.0 - wash) + BEAM[i] * wash * v + BEAM[i] * edge;
            }
            px[y * W + x] = pack(o);
        }
    }
}

/// How long the tube takes to switch off.
pub const OFF_MS: u64 = 700;

/// The tube switching off, `ms` after the power button: the picture squeezes
/// into a bright line, the line shrinks to a dot, the dot fades.
pub fn crt_off(px: &mut [u16], ms: u64) {
    let t = ms as f32;
    let (w, h) = (W as f32, H as f32);
    let (cx, cy) = (w / 2.0, h / 2.0);
    if t < 260.0 {
        let k = ease_out(t / 260.0);
        let band = (h * (1.0 - k)).max(2.0);
        let top = cy - band / 2.0;
        let src = px.to_vec();
        for y in 0..H {
            let fy = y as f32 + 0.5;
            if fy < top || fy > top + band {
                px[y * W..(y + 1) * W].fill(0);
                continue;
            }
            let sy = ((((fy - top) / band) * h) as usize).min(H - 1);
            for x in 0..W {
                let c = unpack(src[sy * W + x]);
                let o = [0, 1, 2].map(|i| c[i] * (1.0 - k) + BEAM[i] * k);
                px[y * W + x] = pack(o);
            }
        }
        return;
    }
    // the line, then the dot, on black
    let len = if t < 480.0 { (1.0 - ease_out((t - 260.0) / 220.0)) * w / 2.0 } else { 0.0 };
    let fade = if t < 480.0 { 1.0 } else { 1.0 - ((t - 480.0) / (OFF_MS as f32 - 480.0)).clamp(0.0, 1.0) };
    for y in 0..H {
        for x in 0..W {
            let (dx, dy) = ((x as f32 + 0.5 - cx).abs(), y as f32 + 0.5 - cy);
            let along = (dx - len).max(0.0);
            let core = (-(along * along + dy * dy * 9.0) / 4.0).exp();
            let halo = (-(along * along + dy * dy) / 300.0).exp() * 0.3;
            let k = ((core + halo) * fade).min(1.0);
            px[y * W + x] = pack([BEAM[0] * k, BEAM[1] * k, BEAM[2] * k]);
        }
    }
}

/// The look of a CRT, on every frame: darker scanlines between the lines of
/// the picture, and the corners a little darker than the middle.
pub struct CrtFilter {
    k: Vec<u16>, // a gain per pixel, 256 = as it is
}

impl Default for CrtFilter {
    fn default() -> Self {
        Self::new()
    }
}

impl CrtFilter {
    pub fn new() -> Self {
        let mut k = Vec::with_capacity(W * H);
        for y in 0..H {
            let ny = (y as f32 + 0.5) / H as f32 * 2.0 - 1.0;
            // every other row is the dark gap between two scanlines
            let scan = if y % 2 == 1 { 0.72 } else { 1.0 };
            for x in 0..W {
                let nx = (x as f32 + 0.5) / W as f32 * 2.0 - 1.0;
                let r2 = (nx * nx + ny * ny) / 2.0;
                let vig = 1.0 - 0.28 * r2 * r2.sqrt();
                k.push((scan * vig * 256.0) as u16);
            }
        }
        CrtFilter { k }
    }

    pub fn apply(&self, px: &mut [u16]) {
        for (p, &k) in px.iter_mut().zip(&self.k) {
            let (r, g, b) = ((*p >> 11) as u32, ((*p >> 5) & 63) as u32, (*p & 31) as u32);
            let k = k as u32;
            *p = (((r * k) >> 8) << 11 | ((g * k) >> 8) << 5 | ((b * k) >> 8)) as u16;
        }
    }
}

/// A small panel along the bottom saying what the link is doing (while it
/// joins the Wi-Fi). Text ending in "..." gets moving dots.
pub fn status_strip(px: &mut [u16], status: &str, ms: u64) {
    if status.is_empty() {
        return;
    }
    let mut c = Canvas { px };
    let line = match status.strip_suffix("...") {
        Some(base) => format!("{}{:<3}", ds_text(base), ".".repeat(((ms / 400) % 4) as usize)),
        None => ds_text(status),
    };
    let (pw, ph) = (W as i32 - 80, 22);
    let (x, y) = (40, H as i32 - ph - 6);
    c.panel(x, y, pw, ph, FRAME, WHITE);
    let tw = Canvas::text_w(&line, 1);
    c.text(x + (pw - tw) / 2, y + 7, &line, INK, 1);
}

/// Words wrapped to lines of at most `max` pixels in the screen's font.
pub fn wrap(s: &str, max: i32) -> Vec<String> {
    let mut out = vec![];
    let mut line = String::new();
    for word in s.split_whitespace() {
        let cand = if line.is_empty() { word.to_string() } else { format!("{line} {word}") };
        if Canvas::text_w(&cand, 1) > max && !line.is_empty() {
            out.push(std::mem::replace(&mut line, word.to_string()));
        } else {
            line = cand;
        }
    }
    if !line.is_empty() {
        out.push(line);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn colours_convert() {
        assert_eq!(ds_to_565(0x8000 | 31), 0xF800);
        assert_eq!(ds_to_565(0x8000 | 31 << 5), 0x07E0);
        assert_eq!(ds_to_565(0x8000 | 31 << 10), 0x001F);
        assert_eq!(ds_to_565(0xFFFF), 0xFFFF);
    }

    #[test]
    fn sprites_parse_and_animate() {
        let mut b = vec![b'S', 2, 1, 3, 2, 3, 1, 0];
        for f in 0..3u16 {
            b.extend_from_slice(&(0x8000 | f).to_le_bytes());
            b.extend_from_slice(&0u16.to_le_bytes());
        }
        let s = parse_sprite(&b).unwrap();
        assert_eq!((s.w, s.h, s.frames.len()), (2, 1, 3));
        let first = |t| s.frame_at(t)[0] & 3;
        assert_eq!([first(0), first(1), first(2), first(4), first(5), first(6)], [0, 0, 1, 1, 2, 0]);
        assert!(parse_sprite(b"S\x02\x01\x03").is_none());
        assert!(parse_sprite(b"").is_none());
    }

    fn numbered(n: u16) -> Vec<BoxView> {
        (0..n)
            .map(|b| BoxView {
                name: format!("BOX {}", b + 1),
                trainer: String::new(),
                slots: (0..30).map(|i| Some(Slot { nat: b * 30 + i + 1, shiny: false, egg: false, nick: String::new() })).collect(),
            })
            .collect()
    }

    #[test]
    fn boxes_turn_both_ways_and_wrap() {
        let mut b = Boxes::new(numbered(24), 0);
        let name = |b: &Boxes| b.view().unwrap().name.clone();
        assert!(b.turn(1));
        assert_eq!((b.at(), name(&b)), (1, "BOX 2".into()));
        assert!(b.turn(-2));
        assert_eq!((b.at(), name(&b)), (23, "BOX 24".into()));
        assert!(b.turn(1));
        assert_eq!(b.at(), 0);
        // one box (what an older firmware saved), or none: nothing to turn to
        assert!(!Boxes::new(numbered(1), 0).turn(1));
        assert!(!Boxes::default().turn(-1));
        // a remembered box the save doesn't have
        assert_eq!(Boxes::new(numbered(1), 7).at(), 0);
    }

    #[test]
    fn boxes_load_sprites_bit_by_bit() {
        let mut b = Boxes::new(numbered(3), 1);
        assert!(b.loading());
        let mut left = 10;
        b.load(None, || {
            left -= 1;
            left >= 0
        });
        assert_eq!(b.todo.len(), 20);
        b.load(None, || true);
        assert!(!b.loading());
        // a trade changes one slot: the same box stays, only that slot loads again
        let mut views = numbered(3);
        views[1].slots[4] = None;
        b.set(views);
        assert_eq!((b.at(), b.todo.clone()), (1, vec![4]));
        // and a slot that hadn't loaded yet is still to do after a change elsewhere
        let mut views = b.views().to_vec();
        views[1].slots[9] = None;
        b.set(views);
        assert_eq!(b.todo, vec![4, 9]);
        b.turn(1);
        assert_eq!((b.todo.len(), b.sprites().len()), (30, 30));
    }

    #[test]
    fn boxes_slide_the_way_they_turn() {
        let (a, b) = (vec![1u16; W * H], vec![2u16; W * H]);
        let at = |right, ms| {
            let mut px = b.clone();
            slide(&mut px, &a, right, ms);
            px
        };
        let row = |px: &[u16], y: usize| px[y * W..(y + 1) * W].to_vec();
        let count = |r: &[u16], v| r.iter().filter(|&&p| p == v).count();
        for right in [true, false] {
            let mut seen = 0;
            for ms in (0..SLIDE_MS).step_by(10) {
                let r = row(&at(right, ms), 100);
                // the new box comes in from the side it's on, and only ever further
                let n = count(&r, 2);
                assert!(n >= seen && count(&r, 1) + n + 2 >= W);
                assert!(n == 0 || r[if right { W - 1 } else { 0 }] == 2);
                assert!(n == W || r[if right { 0 } else { W - 1 }] != 2);
                seen = n;
            }
            assert!(seen > W * 9 / 10);
            // the bar and the arrows stay, the title slides
            let px = at(right, 60);
            assert!(row(&px, 2).iter().all(|&p| p == 2));
            assert!(row(&px, 20)[..42].iter().chain(&row(&px, 20)[W - 42..]).all(|&p| p == 2));
            assert!(count(&row(&px, 20), 1) > 0);
            assert_eq!(at(right, SLIDE_MS), b);
        }
    }

    #[test]
    fn pressed_arrows_light_up() {
        let view = &numbered(1)[0];
        let mut px = vec![0u16; W * H];
        render_box(&mut px, view, &[], Arrows { left: true, right: false }, 0);
        let lit = |px: &[u16], x: usize| px[W * 10 + x] == BUTTON_LIT;
        assert!(lit(&px, 12) && !lit(&px, W - 26));
        render_box(&mut px, view, &[], Arrows { left: false, right: true }, 0);
        assert!(!lit(&px, 12) && lit(&px, W - 26));
    }

    #[test]
    fn draws_without_panicking() {
        let mut px = vec![0u16; W * H];
        let view = BoxView {
            name: "Café ♀ with a very long name".into(),
            trainer: "Rosé".into(),
            slots: (0..30).map(|i| (i % 4 != 3).then(|| Slot { nat: i as u16 + 1, shiny: false, egg: i == 5, nick: String::new() })).collect(),
        };
        render_box(&mut px, &view, &[], Arrows::default(), 12345);
        assert!(!px.contains(&BUTTON_LIT));
        assert!(px.iter().any(|&p| p == GRASS) && px.iter().any(|&p| p == EGG) && px.iter().any(|&p| p == BALL_RED));
        render_message(&mut px, "TamaPoke Link", &wrap("Open TamaPoke Link on the DSi to see your first box here.", 250));
        assert!(px.iter().any(|&p| p == INK));
        for ms in [0, 100, 200, 400, 600, 900, 1500, 2500, 2999] {
            render_message(&mut px, "TamaPoke Link", &[]);
            crt_on(&mut px, ms);
            status_strip(&mut px, "Joining the Wi-Fi...", ms);
        }
        // at first all black but the beam; at the end the picture as it was
        render_message(&mut px, "TamaPoke Link", &[]);
        let picture = px.clone();
        crt_on(&mut px, 0);
        assert!(px.iter().all(|&p| p == 0 || p & 0x001F != 0));
        px.copy_from_slice(&picture);
        crt_on(&mut px, BOOT_MS);
        assert_eq!(px, picture);
        for ms in [0, 100, 300, 500, 699] {
            px.copy_from_slice(&picture);
            crt_off(&mut px, ms);
        }
        // the filter keeps the picture, a little darker, the odd rows more so
        let f = CrtFilter::new();
        let mut white = vec![WHITE; W * H];
        f.apply(&mut white);
        assert!(white[W * 120 + 160] != 0 && white[W * 120 + 160] > white[W * 121 + 160]);
    }
}
