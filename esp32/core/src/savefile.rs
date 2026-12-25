//! A Pokémon Boundless Black 2 save, as `link/savefile.py`: party, boxes and
//! trainer, read and changed in memory. Every change keeps the block checksums,
//! the game's second copy and the Boundless seal valid, or the game calls the
//! save corrupted. The messages are the Python ones, word for word.

use crate::bytes::{put_u16, put_u32, slice, u16_at, u32_at};
use crate::gen5;
use sha2::{Digest, Sha256};

pub const MAIN_LEN: usize = 0x362C4;
pub const MIRROR_OFF: usize = 0xC5000;
pub const GAME_SIZE: usize = MIRROR_OFF + MAIN_LEN;
pub const EXT_SLOTS: [usize; 2] = [0x80000, 0xA0000];
pub const NATIVE_TAG: &[u8] = b"B2DEX-native-v2\0";
/// (index, size, offset) of the 90 blocks the game checks, in order (from savefile.BLOCKS).
pub const BLOCKS: [(u32, usize, usize); 90] = [(0, 0x3e0, 0x0), (1, 0xff0, 0x400), (2, 0xff0, 0x1400), (3, 0xff0, 0x2400), (4, 0xff0, 0x3400), (5, 0xff0, 0x4400), (6, 0xff0, 0x5400), (7, 0xff0, 0x6400), (8, 0xff0, 0x7400), (9, 0xff0, 0x8400), (10, 0xff0, 0x9400), (11, 0xff0, 0xa400), (12, 0xff0, 0xb400), (13, 0xff0, 0xc400), (14, 0xff0, 0xd400), (15, 0xff0, 0xe400), (16, 0xff0, 0xf400), (17, 0xff0, 0x10400), (18, 0xff0, 0x11400), (19, 0xff0, 0x12400), (20, 0xff0, 0x13400), (21, 0xff0, 0x14400), (22, 0xff0, 0x15400), (23, 0xff0, 0x16400), (24, 0xff0, 0x17400), (25, 0x9ec, 0x18400), (26, 0x534, 0x18e00), (27, 0xb0, 0x19400), (28, 0xa8, 0x19500), (29, 0x1338, 0x19600), (30, 0x7c4, 0x1aa00), (31, 0xd54, 0x1b200), (32, 0x94, 0x1c000), (33, 0x658, 0x1c100), (34, 0xa94, 0x1c800), (35, 0x1ac, 0x1d300), (36, 0x3ec, 0x1d500), (37, 0x5c, 0x1d900), (38, 0x1e0, 0x1da00), (39, 0xa8, 0x1dc00), (40, 0x460, 0x1dd00), (41, 0x1400, 0x1e200), (42, 0x2a4, 0x1f700), (43, 0xe0, 0x1fa00), (44, 0x34c, 0x1fb00), (45, 0x4e0, 0x1ff00), (46, 0xf8, 0x20400), (47, 0x2fc, 0x20500), (48, 0x94, 0x20800), (49, 0x35c, 0x20900), (50, 0x1d4, 0x20d00), (51, 0x1e0, 0x20f00), (52, 0xf0, 0x21100), (53, 0x1b4, 0x21200), (54, 0x4dc, 0x21400), (55, 0x34, 0x21900), (56, 0x3c, 0x21a00), (57, 0x1ac, 0x21b00), (58, 0xb90, 0x21d00), (59, 0xac, 0x22900), (60, 0x850, 0x22a00), (61, 0x284, 0x23300), (62, 0x10, 0x23600), (63, 0xa8, 0x23700), (64, 0x16c, 0x23800), (65, 0x80, 0x23a00), (66, 0xfc, 0x23b00), (67, 0x16a8, 0x23c00), (68, 0x498, 0x25300), (69, 0x60, 0x25800), (70, 0xfc, 0x25900), (71, 0x3e4, 0x25a00), (72, 0xf0, 0x25e00), (73, 0xff0, 0x25f00), (74, 0xff0, 0x26f00), (75, 0xff0, 0x27f00), (76, 0xff0, 0x28f00), (77, 0xff0, 0x29f00), (78, 0xff0, 0x2af00), (79, 0xff0, 0x2bf00), (80, 0xff0, 0x2cf00), (81, 0xff0, 0x2df00), (82, 0xff0, 0x2ef00), (83, 0xff0, 0x2ff00), (84, 0xff0, 0x30f00), (85, 0xff0, 0x31f00), (86, 0xff0, 0x32f00), (87, 0xff0, 0x33f00), (88, 0xff0, 0x34f00), (89, 0x290, 0x35f00)];
pub const BOXES: usize = 24;
pub const BOX_SLOTS: usize = 30;
pub const BOX_OFF: usize = 0x400;
pub const BOX_STRIDE: usize = 0x1000;
pub const BOX_LEN: usize = 0xFF0;
pub const PARTY_OFF: usize = 0x18E00;
pub const PARTY_LEN: usize = 0x534;
pub const PARTY_BLOCK: usize = 26;
pub const TRAINER_OFF: usize = 0x19400;
pub const TABLE_OFF: usize = 0x36200;
pub const TABLE_LEN: usize = 0xB4;
pub const TABLE_CHK: usize = 0x362C2;
pub const COUNTER_OFF: usize = 0x362B4;

static CRC_TABLE: [u16; 256] = {
    let mut t = [0u16; 256];
    let mut i = 0;
    while i < 256 {
        let mut c = (i as u16) << 8;
        let mut k = 0;
        while k < 8 {
            c = if c & 0x8000 != 0 { (c << 1) ^ 0x1021 } else { c << 1 };
            k += 1;
        }
        t[i] = c;
        i += 1;
    }
    t
};

/// CRC-16/CCITT: initial 0xFFFF, polynomial 0x1021, no reflection.
pub fn crc16(data: &[u8]) -> u16 {
    data.iter().fold(0xFFFFu16, |c, &x| (c << 8) ^ CRC_TABLE[((c >> 8) as u8 ^ x) as usize])
}

#[derive(Debug, Clone, PartialEq)]
pub struct SaveError(pub String);

impl std::fmt::Display for SaveError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}

fn err<T>(m: &str) -> Result<T, SaveError> {
    Err(SaveError(m.to_string()))
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Where {
    Party(i64),
    Box(i64, i64),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Trainer {
    pub name: String,
    pub tid: u16,
    pub sid: u16,
    pub language: u8,
    pub game: u8,
    pub female: bool,
}

pub struct Save {
    pub data: Vec<u8>,
}

impl Save {
    /// A save as the DSi app sent it: checked first.
    pub fn new(data: Vec<u8>) -> Result<Save, SaveError> {
        let sv = Save { data };
        sv.validate()?;
        Ok(sv)
    }

    // ---- structure ----------------------------------------------------------

    fn block_ok(&self, off: usize, length: usize, index: usize) -> bool {
        let c = crc16(&self.data[off..off + length]);
        c == u16_at(&self.data, off + length + 2) && c == u16_at(&self.data, TABLE_OFF + 2 * index)
    }

    pub fn native_hash(&self) -> [u8; 32] {
        let mut h = Sha256::new();
        h.update(NATIVE_TAG);
        for &(i, size, off) in BLOCKS.iter() {
            h.update(i.to_le_bytes());
            h.update((size as u32).to_le_bytes());
            h.update(&self.data[off..off + size]);
        }
        h.update(&self.data[TABLE_OFF..MAIN_LEN]);
        h.finalize().into()
    }

    pub fn ext_hash(&self, base: usize) -> [u8; 32] {
        let mut hdr = slice(&self.data, base, base + 0x80).to_vec();
        hdr.resize(0x80, 0);
        hdr[0x54..0x74].fill(0);
        let length = u32_at(&hdr, 0xC) as usize;
        let mut h = Sha256::new();
        h.update(&hdr);
        h.update(slice(&self.data, base + 0x80, (base + 0x80).saturating_add(length)));
        h.finalize().into()
    }

    /// The Boundless seal that covers the current data (the newest slot).
    pub fn ext_slot(&self) -> Option<usize> {
        let counter = u32_at(&self.data, COUNTER_OFF);
        EXT_SLOTS.into_iter().find(|&b| &self.data[b..b + 8] == b"B2DEXEXT" && u32_at(&self.data, b + 0x14) == counter)
    }

    pub fn validate(&self) -> Result<(), SaveError> {
        if self.data.len() < GAME_SIZE {
            return err("this file is too small to be a Boundless Black 2 save");
        }
        let mut bad: Vec<String> = BLOCKS
            .iter()
            .filter(|&&(i, size, off)| !self.block_ok(off, size, i as usize))
            .map(|&(i, _, _)| i.to_string())
            .collect();
        if crc16(&self.data[TABLE_OFF..TABLE_OFF + TABLE_LEN]) != u16_at(&self.data, TABLE_CHK) {
            bad.push("'table'".into());
        }
        if !bad.is_empty() {
            return Err(SaveError(format!(
                "this does not look like a Boundless Black 2 save (checksums differ in blocks [{}])",
                bad.join(", ")
            )));
        }
        if self.data[..MAIN_LEN] != self.data[MIRROR_OFF..MIRROR_OFF + MAIN_LEN] {
            return err("the save's two copies don't match. Load it in the game and save once, then try again");
        }
        let ok = match self.ext_slot() {
            Some(e) => self.data[e + 0x34..e + 0x54] == self.native_hash() && self.data[e + 0x54..e + 0x74] == self.ext_hash(e),
            None => false,
        };
        if !ok {
            return err("the save's Boundless seal doesn't match its data (the game would call it corrupted). Load it in the game and save once, then try again");
        }
        Ok(())
    }

    /// After a change: second copy, then the Boundless seal over the new data.
    fn seal(&mut self) -> Result<(), SaveError> {
        self.data.copy_within(0..MAIN_LEN, MIRROR_OFF);
        let Some(e) = self.ext_slot() else {
            return err("couldn't find the save's Boundless seal; nothing was written");
        };
        let n = self.native_hash();
        self.data[e + 0x34..e + 0x54].copy_from_slice(&n);
        let x = self.ext_hash(e);
        self.data[e + 0x54..e + 0x74].copy_from_slice(&x);
        Ok(())
    }

    pub fn fix_block(&mut self, off: usize, length: usize, index: usize) {
        let c = crc16(&self.data[off..off + length]);
        put_u16(&mut self.data, off + length + 2, c);
        put_u16(&mut self.data, TABLE_OFF + 2 * index, c);
        let t = crc16(&self.data[TABLE_OFF..TABLE_OFF + TABLE_LEN]);
        put_u16(&mut self.data, TABLE_CHK, t);
    }

    // ---- trainer ------------------------------------------------------------

    pub fn trainer(&self) -> Trainer {
        let d = &self.data;
        Trainer {
            name: gen5::read_text(&d[TRAINER_OFF + 4..TRAINER_OFF + 0x14]),
            tid: u16_at(d, TRAINER_OFF + 0x14),
            sid: u16_at(d, TRAINER_OFF + 0x16),
            language: d[TRAINER_OFF + 0x1E],
            game: d[TRAINER_OFF + 0x1F],
            female: d[TRAINER_OFF + 0x21] == 1,
        }
    }

    // ---- reading ------------------------------------------------------------

    pub fn box_names(&self) -> Vec<String> {
        (0..BOXES)
            .map(|i| {
                let n = gen5::read_text(&self.data[4 + 0x28 * i..4 + 0x28 * i + 0x14]);
                if n.is_empty() { format!("BOX {}", i + 1) } else { n }
            })
            .collect()
    }

    /// The number of the wallpaper box `i` has in the game (0 = Forest, ...).
    pub fn box_wallpaper(&self, i: usize) -> u8 {
        self.data[4 + 0x28 * BOXES + i]
    }

    fn box_off(box_: i64, slot: i64) -> Result<usize, SaveError> {
        if !((0..BOXES as i64).contains(&box_) && (0..BOX_SLOTS as i64).contains(&slot)) {
            return err("no such box slot");
        }
        Ok(BOX_OFF + box_ as usize * BOX_STRIDE + slot as usize * gen5::SIZE)
    }

    pub fn party_count(&self) -> usize {
        let n = u32_at(&self.data, PARTY_OFF + 4);
        if n <= 6 { n as usize } else { 0 }
    }

    /// A party slot's 136 bytes (empty when the index points outside the file).
    pub fn party_raw(&self, i: i64) -> &[u8] {
        let off = PARTY_OFF as i64 + 8 + i * gen5::PARTY_SIZE as i64;
        if off < 0 {
            return &[];
        }
        slice(&self.data, off as usize, off as usize + gen5::SIZE)
    }

    pub fn box_raw(&self, box_: i64, slot: i64) -> Result<&[u8], SaveError> {
        let off = Self::box_off(box_, slot)?;
        Ok(&self.data[off..off + gen5::SIZE])
    }

    /// The plain bytes of the Pokémon there, or None.
    pub fn get(&self, w: Where) -> Result<Option<gen5::Plain>, SaveError> {
        let raw = match w {
            Where::Party(i) => self.party_raw(i),
            Where::Box(b, s) => self.box_raw(b, s)?,
        };
        if gen5::is_empty(raw) {
            return Ok(None);
        }
        let (plain, ok) = gen5::decrypt(raw);
        if !ok || u16_at(&plain, 8) == 0 {
            return Ok(None);
        }
        Ok(Some(plain))
    }

    // ---- changing -----------------------------------------------------------

    pub fn take_party(&mut self, i: i64) -> Result<Option<gen5::Plain>, SaveError> {
        let n = self.party_count() as i64;
        if !(0..n).contains(&i) {
            return err("no Pokémon there");
        }
        let mut keeps = false;
        for k in (0..n).filter(|&k| k != i) {
            if let Some(p) = self.get(Where::Party(k))? {
                if !gen5::parse(&p).egg {
                    keeps = true;
                }
            }
        }
        if !keeps {
            return err("your party needs to keep at least one Pokémon that isn't an egg");
        }
        let plain = self.get(Where::Party(i))?;
        let base = PARTY_OFF + 8;
        let (i, n) = (i as usize, n as usize);
        for k in i..n - 1 {
            // close the gap, as the game does
            let src = base + (k + 1) * gen5::PARTY_SIZE;
            self.data.copy_within(src..src + gen5::PARTY_SIZE, base + k * gen5::PARTY_SIZE);
        }
        let last = base + (n - 1) * gen5::PARTY_SIZE;
        self.data[last..last + gen5::PARTY_SIZE].copy_from_slice(&gen5::empty_party_slot());
        put_u32(&mut self.data, PARTY_OFF + 4, (n - 1) as u32);
        self.fix_block(PARTY_OFF, PARTY_LEN, PARTY_BLOCK);
        Ok(plain)
    }

    pub fn take_box(&mut self, box_: i64, slot: i64) -> Result<gen5::Plain, SaveError> {
        let Some(plain) = self.get(Where::Box(box_, slot))? else {
            return err("no Pokémon there");
        };
        let off = Self::box_off(box_, slot)?;
        self.data[off..off + gen5::SIZE].copy_from_slice(&gen5::empty_box_slot());
        let b = box_ as usize;
        self.fix_block(BOX_OFF + b * BOX_STRIDE, BOX_LEN, 1 + b);
        Ok(plain)
    }

    pub fn first_empty(&self, prefer_box: Option<i64>) -> Option<(usize, usize)> {
        let mut order: Vec<usize> = (0..BOXES).collect();
        if let Some(p) = prefer_box {
            if (0..BOXES as i64).contains(&p) {
                order.retain(|&b| b != p as usize);
                order.insert(0, p as usize);
            }
        }
        for b in order {
            for s in 0..BOX_SLOTS {
                let off = BOX_OFF + b * BOX_STRIDE + s * gen5::SIZE;
                if gen5::is_empty(&self.data[off..off + gen5::SIZE]) {
                    return Some((b, s));
                }
            }
        }
        None
    }

    pub fn put_box(&mut self, plain: &[u8], box_: usize, slot: usize) -> Result<(), SaveError> {
        if !gen5::is_empty(self.box_raw(box_ as i64, slot as i64)?) {
            return err("that box slot is taken");
        }
        let off = Self::box_off(box_ as i64, slot as i64)?;
        self.data[off..off + gen5::SIZE].copy_from_slice(&gen5::encrypt(plain));
        self.fix_block(BOX_OFF + box_ * BOX_STRIDE, BOX_LEN, 1 + box_);
        Ok(())
    }

    // ---- writing ------------------------------------------------------------

    /// The whole file after the changes: both copies and the seal updated, checked.
    pub fn sealed(mut self) -> Result<Vec<u8>, SaveError> {
        self.seal()?;
        self.validate()?;
        Ok(self.data)
    }
}
