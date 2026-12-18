//! The game tables (read once from the ROM on the Mac) and the watch's national
//! dex, as `Tables`, `load_national` and `later_forms` in `link/server.py`. On the
//! device they come from `tables.bin` in the data pack (postcard: compact, and
//! every lookup an index or a hash).

use crate::pyjson::PyError;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Personal {
    pub base: [i64; 6],
    pub gender: i64,
    pub friendship: i64,
    pub growth: i64,
    pub abilities: Vec<i64>,
    pub form_index: i64,
    pub forms: i64,
}

/// One species in the watch's dex (watch/Engine/dex_national.h).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct NationalEntry {
    pub n: u32,
    pub name: String,
    pub sprite: bool,
    pub evolves: u32,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct TablesFile {
    pub game_code: String,
    pub species: Vec<String>,
    /// (internal, national) in the cache's order: when two map to one national
    /// number the later one wins, as in Python's dict.
    pub to_national: Vec<(u32, u32)>,
    pub personal: Vec<Personal>,
    pub learnsets: Vec<Vec<(i64, i64)>>,
    pub moves: Vec<String>,
    pub move_pp: Vec<i64>,
    pub move_type: Vec<i64>,
    pub abilities: Vec<String>,
    pub items: Vec<String>,
    pub natures: Vec<String>,
    pub national: Vec<NationalEntry>,
    pub branches: Vec<(u32, Vec<u32>)>,
}

pub struct Tables {
    pub f: TablesFile,
    to_nat: HashMap<u32, u32>,
    from_nat: HashMap<u32, u32>,
    nat: HashMap<u32, usize>,
    branches: HashMap<u32, Vec<u32>>,
}

pub const TABLES_MAGIC: &[u8; 8] = b"TPTBL001";

fn err(m: impl Into<String>) -> PyError {
    PyError(m.into())
}

impl Tables {
    pub fn new(f: TablesFile) -> Tables {
        let to_nat: HashMap<u32, u32> = f.to_national.iter().copied().collect();
        let mut from_nat = HashMap::new();
        for &(i, n) in &f.to_national {
            from_nat.insert(n, i);
        }
        let nat = f.national.iter().enumerate().map(|(i, e)| (e.n, i)).collect();
        let branches = f.branches.iter().cloned().collect();
        Tables { f, to_nat, from_nat, nat, branches }
    }

    /// From the pack's tables.bin.
    pub fn from_bin(b: &[u8]) -> Result<Tables, String> {
        if b.len() < 8 || &b[..8] != TABLES_MAGIC {
            return Err("tables.bin isn't a TamaPoke tables file (rebuild the pack)".into());
        }
        let f: TablesFile = postcard::from_bytes(&b[8..]).map_err(|e| format!("tables.bin is damaged: {e}"))?;
        Ok(Tables::new(f))
    }

    pub fn to_bin(f: &TablesFile) -> Vec<u8> {
        let mut out = TABLES_MAGIC.to_vec();
        out.extend(postcard::to_allocvec(f).expect("tables serialise"));
        out
    }

    /// From the ROM cache (romdata-*.json, version 2) and the national dex
    /// (national.json, written by the pack script from load_national()).
    pub fn file_from_json(rom: &Value, national: &Value) -> Result<TablesFile, String> {
        let strs = |k: &str| -> Result<Vec<String>, String> {
            rom.get(k)
                .and_then(Value::as_array)
                .ok_or(format!("the ROM tables have no {k}"))?
                .iter()
                .map(|v| v.as_str().map(str::to_string).ok_or(format!("{k}: not a name")))
                .collect()
        };
        let ints = |v: &Value| -> Vec<i64> { v.as_array().map(|a| a.iter().filter_map(Value::as_i64).collect()).unwrap_or_default() };
        if rom.get("version").and_then(Value::as_i64) != Some(2) {
            return Err("the ROM tables are not version 2 (open the Mac's link page once to read the ROM again)".into());
        }
        let mut to_national = vec![];
        for (k, v) in rom.get("toNational").and_then(Value::as_object).ok_or("no toNational")? {
            to_national.push((k.parse().map_err(|_| "toNational key")?, v.as_u64().ok_or("toNational value")? as u32));
        }
        let mut personal = vec![];
        for p in rom.get("personal").and_then(Value::as_array).ok_or("no personal")? {
            let i = |k: &str| p.get(k).and_then(Value::as_i64).unwrap_or(0);
            let b = ints(p.get("base").unwrap_or(&Value::Null));
            if b.len() != 6 {
                return Err("personal: base stats".into());
            }
            personal.push(Personal {
                base: [b[0], b[1], b[2], b[3], b[4], b[5]],
                gender: i("gender"),
                friendship: i("friendship"),
                growth: i("growth"),
                abilities: ints(p.get("abilities").unwrap_or(&Value::Null)),
                form_index: i("formIndex"),
                forms: i("forms"),
            });
        }
        let learnsets = rom
            .get("learnsets")
            .and_then(Value::as_array)
            .ok_or("no learnsets")?
            .iter()
            .map(|ls| ls.as_array().map(|a| a.iter().map(|x| { let v = ints(x); (v[0], v[1]) }).collect()).unwrap_or_default())
            .collect();
        let mut nat = vec![];
        for e in national.get("national").and_then(Value::as_array).ok_or("national.json: no national")? {
            nat.push(NationalEntry {
                n: e[0].as_u64().ok_or("national number")? as u32,
                name: e[1].as_str().ok_or("national name")?.to_string(),
                sprite: e[2].as_i64() == Some(1),
                evolves: e[3].as_u64().unwrap_or(0) as u32,
            });
        }
        let mut branches = vec![];
        for b in national.get("branches").and_then(Value::as_array).ok_or("national.json: no branches")? {
            branches.push((b[0].as_u64().unwrap_or(0) as u32, ints(&b[1]).into_iter().map(|x| x as u32).collect()));
        }
        Ok(TablesFile {
            game_code: rom.get("gameCode").and_then(Value::as_str).unwrap_or("").into(),
            species: strs("species")?,
            to_national,
            personal,
            learnsets,
            moves: strs("moves")?,
            move_pp: ints(rom.get("movePP").unwrap_or(&Value::Null)),
            move_type: ints(rom.get("moveType").unwrap_or(&Value::Null)),
            abilities: strs("abilities")?,
            items: strs("items")?,
            natures: strs("natures")?,
            national: nat,
            branches,
        })
    }

    pub fn to_nat(&self, internal: u32) -> Option<u32> {
        self.to_nat.get(&internal).copied()
    }

    pub fn from_nat(&self, nat: u32) -> Option<u32> {
        self.from_nat.get(&nat).copied()
    }

    /// NATIONAL.get(n): the species' name in the watch's dex.
    pub fn national_name(&self, n: i64) -> Option<&str> {
        u32::try_from(n).ok().and_then(|n| self.nat.get(&n)).map(|&i| self.f.national[i].name.as_str())
    }

    pub fn has_sprite(&self, n: u32) -> bool {
        self.nat.get(&n).is_some_and(|&i| self.f.national[i].sprite)
    }

    /// `name(list, i)`: the entry, or "#i".
    pub fn name(&self, list: &[String], i: i64) -> String {
        usize::try_from(i).ok().and_then(|k| list.get(k)).cloned().unwrap_or_else(|| format!("#{i}"))
    }

    pub fn personal(&self, species: i64, form: i64) -> Result<&Personal, PyError> {
        let get = |i: i64| usize::try_from(i).ok().and_then(|k| self.f.personal.get(k)).ok_or_else(|| err("list index out of range"));
        let per = get(species)?;
        if form != 0 && per.forms > 1 && per.form_index != 0 {
            return get(per.form_index + form - 1);
        }
        Ok(per)
    }

    /// A known move: name, type (-1 if unknown), PP left and the most it can have.
    pub fn move_info(&self, mv: i64, pp: i64, ups: i64) -> (String, i64, i64, i64) {
        let top = usize::try_from(mv).ok().and_then(|k| self.f.move_pp.get(k)).copied().unwrap_or(0);
        let ty = usize::try_from(mv).ok().and_then(|k| self.f.move_type.get(k)).copied().unwrap_or(-1);
        (self.name(&self.f.moves, mv), ty, pp, (top * (5 + ups)).div_euclid(5))
    }

    /// Every species this one can still evolve into on the watch.
    pub fn later_forms(&self, nat: u32) -> Vec<u32> {
        let (mut out, mut todo) = (vec![], vec![nat]);
        while let Some(n) = todo.pop() {
            let next: Vec<u32> = match self.branches.get(&n) {
                Some(b) if !b.is_empty() => b.clone(),
                _ => match self.nat.get(&n).map(|&i| self.f.national[i].evolves) {
                    Some(e) if e != 0 => vec![e],
                    _ => vec![],
                },
            };
            for x in next {
                if !out.contains(&x) {
                    out.push(x);
                    todo.push(x);
                }
            }
        }
        out
    }
}
