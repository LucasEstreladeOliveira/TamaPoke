//! Gen 5 Pokémon records (PK5), as `link/gen5.py`: decrypt, read, change and
//! encrypt. A boxed Pokémon is 136 bytes: an 8-byte header (PID, checksum) and
//! four 32-byte blocks, shuffled by the PID and encrypted with the checksum.
//! Party slots add 84 battle bytes the game recomputes; only 136 bytes travel.

use crate::bytes::{put_u16, put_u32, u16_at, u32_at};

pub const SIZE: usize = 136;
pub const PARTY_SIZE: usize = 220;

const ORDERS: [&[u8; 4]; 24] = [
    b"ABCD", b"ABDC", b"ACBD", b"ACDB", b"ADBC", b"ADCB", b"BACD", b"BADC", b"BCAD", b"BCDA", b"BDAC", b"BDCA",
    b"CABD", b"CADB", b"CBAD", b"CBDA", b"CDAB", b"CDBA", b"DABC", b"DACB", b"DBAC", b"DBCA", b"DCAB", b"DCBA",
];

/// Where each display stat (HP, Atk, Def, SpA, SpD, Spe) sits in the game's
/// order (HP, Atk, Def, Spe, SpA, SpD).
pub const GAME_ORDER: [usize; 6] = [0, 1, 2, 4, 5, 3];

pub type Plain = [u8; SIZE];

fn crypt(data: &[u8], mut seed: u32) -> Vec<u8> {
    let mut out = data.to_vec();
    let mut i = 0;
    while i + 1 < data.len() {
        seed = seed.wrapping_mul(0x41C6_4E6D).wrapping_add(0x6073);
        put_u16(&mut out, i, u16_at(data, i) ^ (seed >> 16) as u16);
        i += 2;
    }
    out
}

pub fn checksum(plain: &[u8]) -> u16 {
    (0..64).fold(0u32, |s, k| s + u16_at(plain, 8 + 2 * k) as u32) as u16
}

fn order(pid: u32) -> &'static [u8; 4] {
    ORDERS[(((pid & 0x3E000) >> 13) % 24) as usize]
}

/// Stored (encrypted, shuffled) bytes -> plain bytes, and whether the checksum holds.
/// `raw` must hold at least 136 bytes.
pub fn decrypt(raw: &[u8]) -> (Plain, bool) {
    let pid = u32_at(raw, 0);
    let chk = u16_at(raw, 6);
    let body = crypt(&raw[8..SIZE], chk as u32);
    let ord = order(pid);
    let mut plain = [0u8; SIZE];
    plain[..8].copy_from_slice(&raw[..8]);
    for (i, &c) in ord.iter().enumerate() {
        let dest = (c - b'A') as usize;
        plain[8 + 32 * dest..8 + 32 * (dest + 1)].copy_from_slice(&body[32 * i..32 * (i + 1)]);
    }
    let ok = checksum(&plain) == chk;
    (plain, ok)
}

/// Plain bytes -> stored bytes (fixes the checksum).
pub fn encrypt(plain: &[u8]) -> Plain {
    let mut p = [0u8; SIZE];
    p.copy_from_slice(&plain[..SIZE]);
    let c = checksum(&p);
    put_u16(&mut p, 6, c);
    let pid = u32_at(&p, 0);
    let chk = u16_at(&p, 6);
    let mut body = Vec::with_capacity(128);
    for &c in order(pid) {
        let k = (c - b'A') as usize;
        body.extend_from_slice(&p[8 + 32 * k..8 + 32 * (k + 1)]);
    }
    let enc = crypt(&body, chk as u32);
    let mut out = [0u8; SIZE];
    out[..8].copy_from_slice(&p[..8]);
    out[8..].copy_from_slice(&enc);
    out
}

/// Empty slots hold an encrypted all-zero record (or nothing at all).
pub fn is_empty(raw: &[u8]) -> bool {
    if raw.iter().take(SIZE).all(|&b| b == 0) {
        return true;
    }
    if raw.len() < SIZE {
        return true; // past the end of the file: nothing there (Python would fail on it)
    }
    u16_at(&decrypt(raw).0, 8) == 0
}

pub fn empty_box_slot() -> Plain {
    encrypt(&[0u8; SIZE])
}

pub fn empty_party_slot() -> Vec<u8> {
    let mut v = encrypt(&[0u8; SIZE]).to_vec();
    v.extend(crypt(&[0u8; PARTY_SIZE - SIZE], 0));
    v
}

// ---- text -------------------------------------------------------------------

const MALE: u16 = 0x246D;
const FEMALE: u16 = 0x246E;

pub fn read_text(b: &[u8]) -> String {
    let mut s = String::new();
    let mut i = 0;
    while i + 1 < b.len() {
        let c = u16_at(b, i);
        if c == 0xFFFF || c == 0 {
            break;
        }
        s.push(match c {
            MALE => '♂',
            FEMALE => '♀',
            _ => char::from_u32(c as u32).unwrap_or('\u{FFFD}'),
        });
        i += 2;
    }
    s
}

/// UTF-16 with a 0xFFFF terminator, padded with zeros. Nicknames also end the
/// field with 0xFFFF (pad_end), the way the game writes them.
pub fn write_text(s: &str, chars: usize, pad_end: bool) -> Vec<u8> {
    let s: Vec<char> = s.chars().take(chars - 1).collect();
    let mut out = vec![0u8; chars * 2];
    for (i, &ch) in s.iter().enumerate() {
        let v = match ch {
            '♂' => MALE,
            '♀' => FEMALE,
            _ => (ch as u32 & 0xFFFF) as u16,
        };
        put_u16(&mut out, 2 * i, v);
    }
    put_u16(&mut out, 2 * s.len(), 0xFFFF);
    if pad_end {
        put_u16(&mut out, 2 * (chars - 1), 0xFFFF);
    }
    out
}

// ---- growth and stats -------------------------------------------------------

/// Minimum EXP for level n (growth: 0 medium fast, 1 erratic, 2 fluctuating,
/// 3 medium slow, 4 fast, 5 slow). Integer floor division, as in Python.
pub fn exp_for_level(growth: i64, n: i64) -> i64 {
    if n <= 1 {
        return 0;
    }
    let n3 = n * n * n;
    let fd = |a: i64, b: i64| a.div_euclid(b);
    match growth {
        1 => {
            if n <= 50 {
                fd(n3 * (100 - n), 50)
            } else if n <= 68 {
                fd(n3 * (150 - n), 100)
            } else if n <= 98 {
                fd(n3 * fd(1911 - 10 * n, 3), 500)
            } else {
                fd(n3 * (160 - n), 100)
            }
        }
        2 => {
            if n <= 15 {
                fd(n3 * (fd(n + 1, 3) + 24), 50)
            } else if n <= 36 {
                fd(n3 * (n + 14), 50)
            } else {
                fd(n3 * (fd(n, 2) + 32), 50)
            }
        }
        3 => fd(6 * n3, 5) - 15 * n * n + 100 * n - 140,
        4 => fd(4 * n3, 5),
        5 => fd(5 * n3, 4),
        _ => n3,
    }
}

pub fn level_for_exp(growth: i64, exp: i64) -> i64 {
    let mut lv = 1;
    while lv < 100 && exp >= exp_for_level(growth, lv + 1) {
        lv += 1;
    }
    lv
}

fn game_index(v: usize) -> Result<usize, String> {
    GAME_ORDER.iter().position(|&g| g == v).ok_or_else(|| format!("{v} is not in list"))
}

/// All in display order (HP, Atk, Def, SpA, SpD, Spe). The nature multiplies as
/// a 64-bit float and truncates, exactly as Python does.
pub fn calc_stats(base: &[i64; 6], ivs: &[i64; 6], evs: &[i64; 6], level: i64, nature: u8) -> Result<[i64; 6], String> {
    let (up, down) = ((nature / 5) as usize, (nature % 5) as usize);
    let mut mult = [1.0f64; 6];
    if up != down {
        mult[game_index(up + 1)?] = 1.1;
        mult[game_index(down + 1)?] = 0.9;
    }
    let mut out = [0i64; 6];
    for i in 0..6 {
        let core = (2 * base[i] + ivs[i] + evs[i].div_euclid(4)) * level;
        let core = core.div_euclid(100);
        out[i] = if i == 0 {
            if base[0] == 1 { 1 } else { core + level + 10 } // Shedinja
        } else {
            ((core + 5) as f64 * mult[i]) as i64
        };
    }
    Ok(out)
}

/// (raised, lowered) as display-order stat indexes, or None for a neutral nature.
pub fn nature_effect(nature: u8) -> Result<Option<(usize, usize)>, String> {
    let (up, down) = ((nature / 5) as usize, (nature % 5) as usize);
    if up == down {
        return Ok(None);
    }
    Ok(Some((game_index(up + 1)?, game_index(down + 1)?)))
}

// ---- reading ----------------------------------------------------------------

#[derive(Debug, Clone, PartialEq)]
pub struct Parsed {
    pub pid: u32,
    pub species: u16,
    pub item: u16,
    pub tid: u16,
    pub sid: u16,
    pub exp: u32,
    pub friendship: u8,
    pub ability: u8,
    pub hidden_ability: bool,
    pub evs: [i64; 6],
    pub ivs: [i64; 6],
    pub moves: [u16; 4],
    pub pp: [u8; 4],
    pub pp_ups: [u8; 4],
    pub egg: bool,
    pub nicknamed: bool,
    pub female: bool,
    pub genderless: bool,
    pub form: u8,
    pub nature: u8,
    pub nickname: String,
    pub ot: String,
    pub ot_female: bool,
    pub ball: u8,
    pub shiny: bool,
}

pub fn parse(p: &[u8]) -> Parsed {
    let pid = u32_at(p, 0);
    let (tid, sid) = (u16_at(p, 0x0C), u16_at(p, 0x0E));
    let ivword = u32_at(p, 0x38);
    let mut evs = [0i64; 6];
    let mut ivs = [0i64; 6];
    for (i, &g) in GAME_ORDER.iter().enumerate() {
        evs[i] = p[0x18 + g] as i64;
        ivs[i] = ((ivword >> (5 * g)) & 31) as i64;
    }
    let flags = p[0x40];
    let xor = tid as u32 ^ sid as u32 ^ (pid >> 16) ^ (pid & 0xFFFF);
    Parsed {
        pid,
        species: u16_at(p, 8),
        item: u16_at(p, 0x0A),
        tid,
        sid,
        exp: u32_at(p, 0x10),
        friendship: p[0x14],
        ability: p[0x15],
        hidden_ability: p[0x42] & 1 != 0,
        evs,
        ivs,
        moves: [u16_at(p, 0x28), u16_at(p, 0x2A), u16_at(p, 0x2C), u16_at(p, 0x2E)],
        pp: [p[0x30], p[0x31], p[0x32], p[0x33]],
        pp_ups: [p[0x34], p[0x35], p[0x36], p[0x37]],
        egg: ivword & (1 << 30) != 0,
        nicknamed: ivword & (1 << 31) != 0,
        female: flags & 2 != 0,
        genderless: flags & 4 != 0,
        form: flags >> 3,
        nature: p[0x41],
        nickname: read_text(&p[0x48..0x5E]),
        ot: read_text(&p[0x68..0x78]),
        ot_female: p[0x84] & 0x80 != 0,
        ball: p[0x83],
        shiny: xor < 8,
    }
}

// ---- changing ---------------------------------------------------------------

pub fn set_species(plain: &Plain, species: u16, name: &str, form: u8) -> Plain {
    let mut p = *plain;
    put_u16(&mut p, 8, species);
    p[0x40] = (p[0x40] & 0x07) | ((form & 0x1F) << 3);
    if u32_at(&p, 0x38) & (1 << 31) == 0 {
        // not nicknamed: the name follows the species
        p[0x48..0x5E].copy_from_slice(&write_text(name, 11, true));
    }
    p
}

pub fn set_exp(plain: &Plain, exp: u32) -> Plain {
    let mut p = *plain;
    put_u32(&mut p, 0x10, exp);
    p
}

pub fn set_ability(plain: &Plain, ability: u32) -> Plain {
    let mut p = *plain;
    p[0x15] = (ability & 0xFF) as u8;
    p
}

pub fn set_nickname(plain: &Plain, name: &str) -> Plain {
    let mut p = *plain;
    p[0x48..0x5E].copy_from_slice(&write_text(name, 11, true));
    let iv = u32_at(&p, 0x38);
    put_u32(&mut p, 0x38, iv | (1 << 31));
    p
}

pub struct NewMon<'a> {
    pub pid: u32,
    pub species: u16,
    pub name: &'a str,
    pub level_exp: u32,
    pub tid: u16,
    pub sid: u16,
    pub ot: &'a str,
    pub ot_female: bool,
    pub language: u8,
    pub origin: u8,
    pub ivs: [i64; 6],
    pub nature: u8,
    pub ability: u32,
    pub hidden: bool,
    pub friendship: u8,
    pub moves: &'a [u16],
    pub pps: &'a [u8],
    pub female: bool,
    pub genderless: bool,
    pub met_level: u8,
    pub met_place: u16,
    pub met_date: [u8; 3],
    pub ball: u8,
}

/// A new Pokémon, as the game would make one (ivs in display order).
pub fn build(m: &NewMon) -> Plain {
    let mut p = [0u8; SIZE];
    put_u32(&mut p, 0, m.pid);
    put_u16(&mut p, 8, m.species);
    put_u16(&mut p, 0x0C, m.tid);
    put_u16(&mut p, 0x0E, m.sid);
    put_u32(&mut p, 0x10, m.level_exp);
    p[0x14] = m.friendship;
    p[0x15] = (m.ability & 0xFF) as u8;
    p[0x17] = m.language;
    for (k, &mv) in m.moves.iter().take(4).enumerate() {
        put_u16(&mut p, 0x28 + 2 * k, mv);
        p[0x30 + k] = m.pps[k];
    }
    let mut ivs_game = [0u32; 6];
    for (i, &g) in GAME_ORDER.iter().enumerate() {
        ivs_game[g] = (m.ivs[i] & 31) as u32;
    }
    let ivword = ivs_game.iter().enumerate().fold(0u32, |w, (k, &v)| w + (v << (5 * k)));
    put_u32(&mut p, 0x38, ivword);
    p[0x40] = (if m.female { 2 } else { 0 }) | (if m.genderless { 4 } else { 0 });
    p[0x41] = m.nature;
    p[0x42] = m.hidden as u8;
    p[0x48..0x5E].copy_from_slice(&write_text(m.name, 11, true));
    p[0x5F] = m.origin;
    p[0x68..0x78].copy_from_slice(&write_text(m.ot, 8, false));
    p[0x7B..0x7E].copy_from_slice(&m.met_date);
    put_u16(&mut p, 0x80, m.met_place);
    p[0x83] = m.ball;
    p[0x84] = (m.met_level & 0x7F) | if m.ot_female { 0x80 } else { 0 };
    let c = checksum(&p);
    put_u16(&mut p, 6, c);
    p
}
