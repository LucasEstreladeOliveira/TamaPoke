//! The Pokémon rules of `link/server.py`, ported function by function:
//! describe, visitor_payload, take, put, deposit, from_watch, inbox_preview and
//! the DSi's change cycle (ds_prepare / ds_commit / ds_settle / ds_patches).

use crate::env::{randbelow, uuid_str, Env};
use crate::gen5::{self, Plain};
use crate::pyjson::{self, PyError};
use crate::savefile::{Save, SaveError, Trainer, Where};
use crate::state::State;
use crate::tables::{Personal, Tables};
use base64::Engine as _;
use serde_json::{json, Map, Value};

pub const MET_LINK_TRADE: u16 = 30001;

/// A failed request: the status and the message the client sees (as
/// ApiError, SaveError and the Python errors the server catches).
#[derive(Debug, Clone, PartialEq)]
pub struct Fail {
    pub status: u16,
    pub msg: String,
}

impl Fail {
    pub fn new(status: u16, msg: impl Into<String>) -> Fail {
        Fail { status, msg: msg.into() }
    }
    pub fn api(msg: impl Into<String>) -> Fail {
        Fail::new(400, msg)
    }
}

impl From<SaveError> for Fail {
    fn from(e: SaveError) -> Fail {
        Fail::new(400, e.0)
    }
}

impl From<PyError> for Fail {
    fn from(e: PyError) -> Fail {
        Fail::new(400, e.0)
    }
}

pub type R<T> = Result<T, Fail>;

fn b64(b: &[u8]) -> String {
    base64::engine::general_purpose::STANDARD.encode(b)
}

/// `base64.b64decode(s)` (not strict: characters outside the alphabet are skipped).
pub fn b64decode(s: &str) -> R<Vec<u8>> {
    let clean: String = s.chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '/' | '=')).collect();
    let data = clean.trim_end_matches('=');
    if data.len() % 4 == 1 {
        return Err(Fail::api(format!(
            "Invalid base64-encoded string: number of data characters ({}) cannot be 1 more than a multiple of 4",
            data.len()
        )));
    }
    base64::engine::general_purpose::STANDARD_NO_PAD
        .decode(data)
        .map_err(|_| Fail::api("Incorrect padding"))
}

// ---- describing a Pokémon ---------------------------------------------------

#[derive(Debug, Clone)]
pub struct Desc {
    pub species: i64,
    pub species_name: String,
    pub nickname: String,
    pub nicknamed: bool,
    pub level: i64,
    pub exp: i64,
    pub shiny: bool,
    pub gender: &'static str,
    pub form: i64,
    pub egg: bool,
    pub nature: String,
    pub nature_up: i64,
    pub nature_down: i64,
    pub ability: String,
    pub item: String,
    pub moves: Vec<String>,
    pub move_info: Vec<(String, i64, i64, i64)>,
    pub ivs: [i64; 6],
    pub evs: [i64; 6],
    pub base: [i64; 6],
    pub stats: [i64; 6],
    pub growth: i64,
    pub ot: String,
    pub friendship: i64,
    pub can_send: bool,
    pub reason: String,
}

impl Desc {
    /// The dict describe() returns, in its key order (without "where").
    pub fn to_json(&self) -> Map<String, Value> {
        let six = |a: &[i64; 6]| json!(a.to_vec());
        let Value::Object(m) = json!({
            "species": self.species,
            "speciesName": self.species_name,
            "nickname": self.nickname,
            "nicknamed": self.nicknamed,
            "level": self.level,
            "exp": self.exp,
            "shiny": self.shiny,
            "gender": self.gender,
            "form": self.form,
            "egg": self.egg,
            "nature": self.nature,
            "natureUp": self.nature_up,
            "natureDown": self.nature_down,
            "ability": self.ability,
            "item": self.item,
            "moves": self.moves,
            "moveInfo": self.move_info.iter().map(|(n, t, pp, mx)| json!({"name": n, "type": t, "pp": pp, "maxPP": mx})).collect::<Vec<_>>(),
            "ivs": six(&self.ivs),
            "evs": six(&self.evs),
            "base": six(&self.base),
            "stats": six(&self.stats),
            "growth": self.growth,
            "ot": self.ot,
            "friendship": self.friendship,
            "canSend": self.can_send,
            "reason": self.reason,
        }) else { unreachable!() };
        m
    }
}

pub fn describe(plain: &Plain, t: &Tables) -> R<Desc> {
    let p = gen5::parse(plain);
    let per = t.personal(p.species as i64, p.form as i64)?;
    let nat = t.to_nat(p.species as u32).unwrap_or(0) as i64;
    let level = gen5::level_for_exp(per.growth, p.exp as i64);
    let effect = gen5::nature_effect(p.nature).map_err(PyError)?;
    let ab = p.ability as i64;
    let bump = ab < 256 && per.abilities.contains(&(ab + 256)) && !per.abilities.contains(&ab);
    let mut d = Desc {
        species: nat,
        species_name: t.national_name(nat).map(str::to_string).unwrap_or_else(|| t.name(&t.f.species, p.species as i64)),
        // the game abbreviates long names: show the real one unless nicknamed
        nickname: if p.nicknamed { p.nickname.clone() } else { t.national_name(nat).map(str::to_string).unwrap_or(p.nickname.clone()) },
        nicknamed: p.nicknamed,
        level,
        exp: p.exp as i64,
        shiny: p.shiny,
        gender: if p.genderless { "" } else if p.female { "F" } else { "M" },
        form: p.form as i64,
        egg: p.egg,
        nature: t.name(&t.f.natures, p.nature as i64),
        nature_up: effect.map(|e| e.0 as i64).unwrap_or(-1),
        nature_down: effect.map(|e| e.1 as i64).unwrap_or(-1),
        ability: t.name(&t.f.abilities, ab + if bump { 256 } else { 0 }),
        item: if p.item != 0 { t.name(&t.f.items, p.item as i64) } else { String::new() },
        moves: p.moves.iter().filter(|&&m| m != 0).map(|&m| t.name(&t.f.moves, m as i64)).collect(),
        move_info: p
            .moves
            .iter()
            .enumerate()
            .filter(|(_, &m)| m != 0)
            .map(|(i, &m)| t.move_info(m as i64, p.pp[i] as i64, p.pp_ups[i] as i64))
            .collect(),
        ivs: p.ivs,
        evs: p.evs,
        base: per.base,
        stats: gen5::calc_stats(&per.base, &p.ivs, &p.evs, level, p.nature).map_err(PyError)?,
        growth: per.growth,
        ot: p.ot.clone(),
        friendship: p.friendship as i64,
        can_send: false,
        reason: String::new(),
    };
    d.reason = if p.egg {
        "Eggs stay in the game."
    } else if nat == 0 {
        "Unknown species."
    } else if !t.has_sprite(nat as u32) {
        "No watch sprite exists for this species yet."
    } else {
        ""
    }
    .into();
    d.can_send = d.reason.is_empty();
    Ok(d)
}

/// What the watch stores for a Pokémon from the save (its raw bytes come back untouched).
pub fn visitor_payload(plain: &Plain, t: &Tables, vid: String) -> R<Map<String, Value>> {
    let d = describe(plain, t)?;
    let mut v = d.to_json();
    v.insert("id".into(), json!(vid));
    v.insert("raw".into(), json!(b64(plain)));
    let mut evo = Map::new();
    for n in t.later_forms(d.species as u32) {
        if let Some(i) = t.from_nat(n) {
            evo.insert(n.to_string(), json!(t.personal(i as i64, 0)?.base.to_vec()));
        }
    }
    v.insert("evoBase".into(), Value::Object(evo));
    Ok(v)
}

// ---- the save -----------------------------------------------------------------

/// `where` for a send: ["party", i] or ["box", b, s] (as ds_prepare parses "party:1").
pub fn parse_where(s: &str) -> Vec<Value> {
    let mut parts = s.split(':');
    let mut out = vec![json!(parts.next().unwrap_or(""))];
    for x in parts {
        let digits = x.trim_start_matches('-');
        if pyjson::isdigit(digits) {
            if let Ok(i) = pyjson::int_str(x) {
                out.push(json!(i));
            }
        }
    }
    out
}

/// Take a Pokémon out of a save (in memory) for the watch.
pub fn take(sv: &mut Save, where_: &[Value], t: &Tables) -> R<Plain> {
    let kind = where_.first().and_then(Value::as_str).unwrap_or("");
    if !matches!(kind, "party" | "box") {
        return Err(Fail::api("which Pokémon?"));
    }
    let idx: Vec<i64> = where_[1..].iter().filter_map(Value::as_i64).collect();
    let w = match (kind, idx.as_slice()) {
        ("party", [i, ..]) => Where::Party(*i),
        ("box", [b, s, ..]) => Where::Box(*b, *s),
        _ => return Err(Fail::api("which Pokémon?")),
    };
    let Some(plain) = sv.get(w)? else {
        return Err(SaveError("That slot is empty now (was the save changed in the game?).".into()).into());
    };
    let info = describe(&plain, t)?;
    if !info.can_send {
        return Err(SaveError(info.reason).into());
    }
    match w {
        Where::Party(i) => {
            sv.take_party(i)?;
        }
        Where::Box(b, s) => {
            sv.take_box(b, s)?;
        }
    }
    Ok(plain)
}

/// Put a Pokémon in the first free box slot of a save (in memory).
pub fn put(sv: &mut Save, plain: &[u8], prefer_box: Option<i64>) -> R<(usize, usize)> {
    let Some((b, s)) = sv.first_empty(prefer_box) else {
        return Err(SaveError("Every box is full.".into()).into());
    };
    sv.put_box(plain, b, s)?;
    Ok((b, s))
}

/// Put Pokémon from the watch into a save (in memory) -> [(inbox index, (box, slot))].
pub fn deposit(
    sv: &mut Save,
    st: &State,
    ids: &[Option<String>],
    prefer_box: Option<i64>,
    t: &Tables,
    env: &mut dyn Env,
) -> R<Vec<(Value, (usize, usize))>> {
    let trainer = sv.trainer();
    let mut done = vec![];
    for item in st.items("inbox") {
        let id = item.get("id").and_then(Value::as_str).map(str::to_string);
        if !ids.contains(&id) {
            continue;
        }
        let pkg = pyjson::obj(item.get("pkg"));
        let plain = from_watch(&pkg, t, &trainer, env)?;
        let Some(spot) = sv.first_empty(prefer_box) else { break };
        sv.put_box(&plain, spot.0, spot.1)?;
        done.push((item.clone(), spot));
    }
    if done.is_empty() {
        return Err(Fail::api("nothing to put away (or the boxes are full)"));
    }
    Ok(done)
}

fn preview_name(item: &Value) -> String {
    let pv = item.get("preview");
    let nick = pv.and_then(|p| p.get("nick"));
    if pyjson::truthy(nick) { pyjson::to_str(nick.unwrap()) } else { fstr(pv.and_then(|p| p.get("speciesName"))) }
}

/// What an f-string shows for a value (None shows as "None").
fn fstr(v: Option<&Value>) -> String {
    pyjson::to_str(v.unwrap_or(&Value::Null))
}

/// Bookkeeping once Pokémon from the watch are written to a save.
pub fn deposited(st: &mut State, done: &[(Value, (usize, usize))], where_: &str, now: f64) {
    for (item, (b, _)) in done {
        let id = item.get("id").cloned().unwrap_or(Value::Null);
        st.list("inbox").retain(|i| !pyjson::eq(i.get("id"), Some(&id)));
        let dep = st.list("deposited");
        dep.insert(0, id);
        dep.truncate(300);
        st.note(format!("{} is in box {}{}", preview_name(item), b + 1, where_), now);
    }
}

// ---- Pokémon coming back from the watch -----------------------------------------

/// The ability for a slot (0, 1, 2 = hidden), avoiding ones the hack numbers
/// above 255 when the record can't hold them (it keeps one byte).
pub fn pick_ability(per: &Personal, slot: usize) -> R<(i64, bool)> {
    let get = |k: usize| per.abilities.get(k).copied().ok_or_else(|| Fail::api("list index out of range"));
    let mut order = vec![slot];
    order.extend([0usize, 1].into_iter().filter(|&k| k != slot));
    for k in order {
        let a = get(k)?;
        if a != 0 && a < 256 {
            return Ok((a, k == 2));
        }
    }
    Ok((get(slot)? & 0xFF, slot == 2))
}

fn byte(v: i64) -> R<u8> {
    u8::try_from(v).map_err(|_| Fail::api("byte must be in range(0, 256)"))
}

/// A Pokémon the watch sent -> plain PK5 bytes for the save.
pub fn from_watch(pkg: &Map<String, Value>, t: &Tables, trainer: &Trainer, env: &mut dyn Env) -> R<Plain> {
    let nat = pyjson::int(Some(pkg.get("species").ok_or_else(|| Fail::api("'species'"))?))?;
    let Some(internal) = u32::try_from(nat).ok().and_then(|n| t.from_nat(n)) else {
        return Err(SaveError(format!("The game has no species #{nat}.")).into());
    };
    let internal = internal as i64;
    let level = pyjson::int(Some(pkg.get("level").unwrap_or(&json!(5))))?.clamp(1, 100);
    let nick_v = pkg.get("nick");
    let nick = if pyjson::truthy(nick_v) { pyjson::to_str(nick_v.unwrap()).trim().to_string() } else { String::new() };
    let rom_name = t.name(&t.f.species, internal);

    if pyjson::truthy(pkg.get("raw")) {
        // it came from this save: give it back with its progress
        let raw = b64decode(&pyjson::to_str(&pkg["raw"]))?;
        if raw.len() < gen5::SIZE {
            return Err(Fail::api("damaged Pokémon data"));
        }
        let mut plain: Plain = raw[..gen5::SIZE].try_into().unwrap();
        let p = gen5::parse(&plain);
        let old_per = t.personal(p.species as i64, p.form as i64)?;
        let old_level = gen5::level_for_exp(old_per.growth, p.exp as i64);
        if p.species as i64 != internal {
            plain = gen5::set_species(&plain, internal as u16, &rom_name, 0);
            let per = t.personal(internal, 0)?;
            let slot = if p.hidden_ability { 2 } else { ((p.pid >> 16) & 1) as usize };
            let (ability, _) = pick_ability(per, slot)?;
            plain = gen5::set_ability(&plain, ability as u32);
        }
        let per = t.personal(internal, gen5::parse(&plain).form as i64)?;
        if level > old_level {
            plain = gen5::set_exp(&plain, gen5::exp_for_level(per.growth, level) as u32);
        } else if gen5::level_for_exp(per.growth, p.exp as i64) != old_level {
            // the growth rate changed with the species
            plain = gen5::set_exp(&plain, gen5::exp_for_level(per.growth, old_level) as u32);
        }
        if !nick.is_empty() && nick != gen5::parse(&plain).nickname && Some(nick.as_str()) != t.national_name(nat) {
            plain = gen5::set_nickname(&plain, &nick);
        }
        return Ok(plain);
    }

    // raised on the watch, or caught in a wild battle there: a new Pokémon, met
    // through a link trade, OT is you. A caught one is in the ball it was caught
    // with and has a wild one's random IVs; a raised one's come from its genes.
    let caught = pyjson::truthy(pkg.get("caught"));
    let per = t.personal(internal, 0)?;
    let mut pid = env.getrandbits(32);
    if pyjson::truthy(pkg.get("shiny")) {
        let low = pid & 0xFFFF;
        let high = (trainer.tid as u32 ^ trainer.sid as u32 ^ low ^ randbelow(env, 8)) & 0xFFFF;
        pid = (high << 16) | low;
    }
    let ratio = per.gender;
    let genderless = ratio == 255;
    let female = ratio == 254 || (0 < ratio && ratio < 254 && ((pid & 0xFF) as i64) < ratio);
    let genes: Vec<Value> = match pkg.get("genes") {
        Some(g) if pyjson::truthy(Some(g)) => g.as_array().cloned().unwrap_or_default(),
        _ => vec![json!(100), json!(100), json!(100)],
    };
    let mut from_gene = vec![];
    for g in &genes {
        from_gene.push(((pyjson::int(Some(g))? - 90) * 31).div_euclid(20).clamp(0, 31));
    }
    if from_gene.len() < 3 {
        return Err(Fail::api("list index out of range"));
    }
    let mut ivs = [0i64; 6];
    ivs[0] = randbelow(env, 32) as i64;
    ivs[1] = from_gene[0];
    ivs[2] = from_gene[1];
    ivs[3] = randbelow(env, 32) as i64;
    ivs[4] = randbelow(env, 32) as i64;
    ivs[5] = from_gene[2];
    if caught {
        for iv in ivs.iter_mut() {
            *iv = randbelow(env, 32) as i64;
        }
    }
    let ball = if caught {
        let b = pkg.get("ball");
        (if pyjson::truthy(b) { pyjson::int(b)? } else { 4 }).clamp(1, 25)
    } else {
        4
    };
    let (ability, hidden) = pick_ability(per, ((pid >> 16) & 1) as usize)?;
    let mut learned: Vec<i64> = vec![];
    let learnset = usize::try_from(internal).ok().and_then(|i| t.f.learnsets.get(i)).ok_or_else(|| Fail::api("list index out of range"))?;
    for &(mv, lv) in learnset {
        if lv <= level && mv != 0 {
            learned.retain(|&x| x != mv);
            learned.push(mv);
        }
    }
    let mut moves: Vec<u16> = learned[learned.len().saturating_sub(4)..].iter().map(|&m| m as u16).collect();
    if moves.is_empty() {
        moves = vec![33];
    }
    let (y, m, d) = env.today();
    let nature = randbelow(env, 25) as u8;
    let bond = pyjson::int(Some(pkg.get("bond").unwrap_or(&json!(0))))?;
    let pps: Vec<u8> = moves.iter().map(|&m| t.f.move_pp.get(m as usize).copied().unwrap_or(10) as u8).collect();
    let name = if nick.is_empty() { rom_name.clone() } else { nick.clone() };
    let mut plain = gen5::build(&gen5::NewMon {
        pid,
        species: internal as u16,
        name: &name,
        level_exp: gen5::exp_for_level(per.growth, level) as u32,
        tid: trainer.tid,
        sid: trainer.sid,
        ot: &trainer.name,
        ot_female: trainer.female,
        language: if trainer.language != 0 { trainer.language } else { 2 },
        origin: if trainer.game != 0 { trainer.game } else { 23 },
        ivs,
        nature,
        ability: ability as u32,
        hidden,
        friendship: byte((per.friendship + bond).min(255))?,
        moves: &moves,
        pps: &pps,
        female,
        genderless,
        met_level: level as u8,
        met_place: MET_LINK_TRADE,
        met_date: [(y - 2000) as u8, m as u8, d as u8],
        ball: ball as u8,
    });
    if !nick.is_empty() {
        plain = gen5::set_nickname(&plain, &nick);
    }
    Ok(plain)
}

pub fn inbox_preview(pkg: &Map<String, Value>, t: &Tables) -> R<Value> {
    let nat = pyjson::int(Some(pkg.get("species").unwrap_or(&json!(0))))?;
    let nick = pkg.get("nick");
    Ok(json!({
        "species": nat,
        "speciesName": t.national_name(nat).unwrap_or("?"),
        "level": pyjson::int(Some(pkg.get("level").unwrap_or(&json!(1))))?,
        "shiny": pyjson::truthy(pkg.get("shiny")),
        "nick": if pyjson::truthy(nick) { nick.unwrap().clone() } else { json!("") },
        "fromSave": pyjson::truthy(pkg.get("raw")),
        "caught": pyjson::truthy(pkg.get("caught")),
    }))
}

// ---- the DSi's change cycle -----------------------------------------------------

/// The ranges where new differs from old -> [(offset, bytes)], close ranges merged.
pub fn ds_patches(old: &[u8], new: &[u8]) -> R<Vec<(usize, Vec<u8>)>> {
    if old.len() != new.len() {
        return Err(Fail::api("the save changed size"));
    }
    let (step, n) = (512, old.len());
    let mut out: Vec<(usize, usize)> = vec![];
    let mut i = 0;
    while i < n {
        let j = (i + step).min(n);
        if old[i..j] == new[i..j] {
            i += step;
            continue;
        }
        let mut a = i;
        while old[a] == new[a] {
            a += 1;
        }
        let mut b = j;
        while old[b - 1] == new[b - 1] {
            b -= 1;
        }
        match out.last_mut() {
            Some(last) if a - last.1 <= 32 => last.1 = b,
            _ => out.push((a, b)),
        }
        i = j;
    }
    Ok(out.into_iter().map(|(a, b)| (a, new[a..b].to_vec())).collect())
}

/// Outbox / inbox ids a pending DSi op is moving.
pub fn ds_reserved(st: &State) -> Vec<Value> {
    let mut out: Vec<Value> = vec![];
    for p in st.items("dsPending") {
        let pl = p.get("payload");
        if let Some(ids) = pl.and_then(|x| x.get("ids")).and_then(Value::as_array) {
            out.extend(ids.iter().cloned());
        }
        if let Some(o) = pl.and_then(|x| x.get("outboxId")) {
            if pyjson::truthy(Some(o)) {
                out.push(o.clone());
            }
        }
    }
    out
}

pub fn held(reserved: &[Value], id: Option<&Value>) -> bool {
    reserved.iter().any(|r| pyjson::eq(Some(r), id))
}

/// Record what a pending op moved, now that the DSi has written it.
pub fn ds_commit(st: &mut State, p: &Value, now: f64) {
    let pl = p.get("payload").cloned().unwrap_or(Value::Null);
    let where_ = " (on the DSi)";
    match p.get("kind").and_then(Value::as_str) {
        Some("send") => {
            let v = pl.get("visitor").cloned().unwrap_or(Value::Null);
            let nick = fstr(v.get("nickname"));
            st.list("outbox").push(v);
            st.note(format!("{nick} left the save for the watch{where_}"), now);
        }
        Some("cancel") => {
            let id = pl.get("outboxId").cloned();
            st.list("outbox").retain(|o| !pyjson::eq(o.get("id"), id.as_ref()));
            let b = pl.get("spot").and_then(|s| s.get(0)).and_then(Value::as_i64).unwrap_or(0);
            st.note(format!("{} went back to box {}{where_}", fstr(pl.get("name")), b + 1), now);
        }
        Some("deposit") => {
            let inbox: Vec<Value> = st.items("inbox").to_vec();
            let ids = pl.get("ids").and_then(Value::as_array).cloned().unwrap_or_default();
            let spots = pl.get("spots").and_then(Value::as_array).cloned().unwrap_or_default();
            let mut done = vec![];
            for (id, spot) in ids.iter().zip(spots.iter()) {
                if let Some(item) = inbox.iter().rev().find(|i| pyjson::eq(i.get("id"), Some(id))) {
                    let b = spot.get(0).and_then(Value::as_u64).unwrap_or(0) as usize;
                    let s = spot.get(1).and_then(Value::as_u64).unwrap_or(0) as usize;
                    done.push((item.clone(), (b, s)));
                }
            }
            deposited(st, &done, where_, now);
        }
        _ => {}
    }
    let op = p.get("op").cloned();
    st.list("dsPending").retain(|q| !pyjson::eq(q.get("op"), op.as_ref()));
}

/// Settle pending ops: commit the one the DSi wrote, drop the rest.
pub fn ds_settle(st: &mut State, upload_hash: Option<&str>, op: Option<&str>, written: bool, now: f64) {
    for p in st.items("dsPending").to_vec() {
        let pop = p.get("op").and_then(Value::as_str);
        let post = p.get("post").and_then(Value::as_str);
        if (op.is_some() && pop == op && written) || (upload_hash.is_some_and(|h| !h.is_empty()) && post == upload_hash) {
            ds_commit(st, &p, now);
        } else if op.is_none() || pop == op {
            st.list("dsPending").retain(|q| !pyjson::eq(q.get("op"), p.get("op")));
        }
    }
}

/// The visitor's id, as Python's str(uuid4()).
pub fn new_visitor_id(env: &mut dyn Env) -> String {
    uuid_str(&env.uuid4())
}
