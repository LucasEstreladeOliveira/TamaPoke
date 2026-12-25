//! The core against values link/gen5.py, link/savefile.py and link/server.py
//! give for the same inputs (esp32/tests/gen_golden.py writes them).

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tamapoke_link_core::env::Env;
use tamapoke_link_core::savefile::{crc16, Save, SaveError, Where};
use tamapoke_link_core::tables::Tables;
use tamapoke_link_core::{gen5, logic, pyjson, text};

const FX: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../tests/fixtures/");

fn golden() -> Value {
    serde_json::from_slice(&std::fs::read(format!("{FX}golden.json")).expect("run esp32/tests/gen_golden.py")).unwrap()
}

fn save() -> Vec<u8> {
    std::fs::read(format!("{FX}test.sav")).unwrap()
}

fn tables() -> Tables {
    let rom: Value = serde_json::from_slice(&std::fs::read(format!("{FX}romdata-test.json")).unwrap()).unwrap();
    let nat: Value = serde_json::from_slice(&std::fs::read(format!("{FX}national.json")).unwrap()).unwrap();
    let f = Tables::file_from_json(&rom, &nat).unwrap();
    let bin = Tables::to_bin(&f);
    Tables::from_bin(&bin).unwrap()
}

fn ints<const N: usize>(v: &Value) -> [i64; N] {
    let a: Vec<i64> = v.as_array().unwrap().iter().map(|x| x.as_i64().unwrap()).collect();
    a.try_into().unwrap()
}

fn sha(b: &[u8]) -> String {
    hex::encode(Sha256::digest(b))
}

struct NoRandom;
impl Env for NoRandom {
    fn now(&mut self) -> f64 {
        0.0
    }
    fn today(&mut self) -> (i32, u32, u32) {
        (2026, 12, 17)
    }
    fn getrandbits(&mut self, _: u32) -> u32 {
        panic!("no random needed")
    }
    fn uuid4(&mut self) -> [u8; 16] {
        [0; 16]
    }
    fn save_state(&mut self, _: &[u8]) -> std::io::Result<()> {
        Ok(())
    }
    fn log(&mut self, _: &str) {}
}

#[test]
fn crc16_matches() {
    for c in golden()["crc16"].as_array().unwrap() {
        assert_eq!(crc16(&hex::decode(c[0].as_str().unwrap()).unwrap()) as u64, c[1].as_u64().unwrap());
    }
}

#[test]
fn growth_and_stats_match() {
    let g = golden();
    for (gr, levels) in g["exp"].as_array().unwrap().iter().enumerate() {
        for (i, e) in levels.as_array().unwrap().iter().enumerate() {
            assert_eq!(gen5::exp_for_level(gr as i64, i as i64 + 1), e.as_i64().unwrap(), "growth {gr} level {}", i + 1);
        }
    }
    for c in g["levelForExp"].as_array().unwrap() {
        assert_eq!(gen5::level_for_exp(c[0].as_i64().unwrap(), c[1].as_i64().unwrap()), c[2].as_i64().unwrap());
    }
    for c in g["stats"].as_array().unwrap() {
        let nature = c[4].as_u64().unwrap() as u8;
        let s = gen5::calc_stats(&ints(&c[0]), &ints(&c[1]), &ints(&c[2]), c[3].as_i64().unwrap(), nature).unwrap();
        assert_eq!(s, ints::<6>(&c[5]), "{c}");
        let e = gen5::nature_effect(nature).unwrap();
        assert_eq!(e.map(|(a, b)| json!([a, b])).unwrap_or(Value::Null), c[6]);
    }
}

#[test]
fn text_matches() {
    let g = golden();
    for c in g["text"].as_array().unwrap() {
        let s = c[0].as_str().unwrap();
        assert_eq!(hex::encode(gen5::write_text(s, 11, true)), c[1].as_str().unwrap());
        assert_eq!(hex::encode(gen5::write_text(s, 8, false)), c[2].as_str().unwrap());
        assert_eq!(gen5::read_text(&gen5::write_text(s, 11, true)), s.chars().take(10).collect::<String>());
    }
    for c in g["dsText"].as_array().unwrap() {
        assert_eq!(text::ds_text(c[0].as_str().unwrap()), c[1].as_str().unwrap(), "{}", c[0]);
    }
}

#[test]
fn records_match() {
    let g = golden();
    let t = tables();
    assert_eq!(hex::encode(gen5::empty_box_slot()), g["emptyBox"].as_str().unwrap());
    assert_eq!(hex::encode(gen5::empty_party_slot()), g["emptyParty"].as_str().unwrap());
    let sv = Save::new(save()).unwrap();
    for m in g["mons"].as_array().unwrap() {
        let raw = hex::decode(m["raw"].as_str().unwrap()).unwrap();
        let (plain, ok) = gen5::decrypt(&raw);
        assert!(ok);
        assert_eq!(hex::encode(plain), m["plain"].as_str().unwrap());
        assert_eq!(hex::encode(gen5::encrypt(&plain)), m["encrypted"].as_str().unwrap());
        let w = &m["where"];
        let at = if w[0] == "party" {
            Where::Party(w[1].as_i64().unwrap())
        } else {
            Where::Box(w[1].as_i64().unwrap(), w[2].as_i64().unwrap())
        };
        assert_eq!(sv.get(at).unwrap(), Some(plain));
        let p = gen5::parse(&plain);
        let gp = &m["parse"];
        assert_eq!(p.pid as u64, gp["pid"].as_u64().unwrap());
        assert_eq!(p.nickname, gp["nickname"].as_str().unwrap());
        assert_eq!(p.ot, gp["ot"].as_str().unwrap());
        assert_eq!(p.shiny, gp["shiny"].as_bool().unwrap());
        assert_eq!(p.ivs, ints::<6>(&gp["ivs"]));
        assert_eq!(p.evs, ints::<6>(&gp["evs"]));
        let d = logic::describe(&plain, &t).unwrap();
        assert_eq!(pyjson::dumps(&Value::Object(d.to_json())), pyjson::dumps(&m["describe"]), "describe {w}");
        let v = logic::visitor_payload(&plain, &t, "vid".into()).unwrap();
        assert_eq!(pyjson::dumps(&Value::Object(v)), pyjson::dumps(&m["visitor"]), "visitor {w}");
    }
    let tr = sv.trainer();
    assert_eq!((tr.name.as_str(), tr.tid, tr.sid), (g["trainer"]["name"].as_str().unwrap(), 1234, 5678));
    assert_eq!(json!(sv.box_names()), g["boxNames"]);
}

#[test]
fn seal_and_validation_match() {
    let g = golden();
    let s = save();
    let sv = Save::new(s.clone()).unwrap();
    assert_eq!(hex::encode(sv.native_hash()), g["hashes"]["native"].as_str().unwrap());
    let slot = sv.ext_slot().unwrap();
    assert_eq!(slot as u64, g["hashes"]["slot"].as_u64().unwrap());
    assert_eq!(hex::encode(sv.ext_hash(slot)), g["hashes"]["ext"].as_str().unwrap());
    for c in g["validate"].as_array().unwrap() {
        let mut d = s.clone();
        d[c[1].as_u64().unwrap() as usize] ^= 1;
        let got = Save::new(d).err().map(|e| e.0);
        assert_eq!(got.as_deref(), c[2].as_str(), "{}", c[0]);
    }
    assert_eq!(Save::new(s[..0xF0000].to_vec()).err().unwrap().0, g["tooSmall"].as_str().unwrap());
}

type Op<'a> = &'a dyn Fn(&mut Save) -> Result<Value, SaveError>;

#[test]
fn slot_operations_match() {
    let g = golden();
    let s = save();
    let box00 = Save::new(s.clone()).unwrap().get(Where::Box(0, 0)).unwrap().unwrap();
    let run = |name: &str, f: Op| {
        let mut sv = Save::new(s.clone()).unwrap();
        let want = &g["ops"][name];
        match f(&mut sv) {
            Ok(out) => {
                let sealed = sv.sealed().unwrap();
                assert_eq!(sha(&sealed), want["ok"].as_str().unwrap_or("(an error)"), "{name}");
                assert_eq!(out, want["out"], "{name}");
            }
            Err(e) => assert_eq!(Some(e.0.as_str()), want["err"].as_str(), "{name}"),
        }
    };
    let h = |p: Option<gen5::Plain>| p.map(|p| json!(hex::encode(p))).unwrap_or(Value::Null);
    run("take_party 0", &|sv| sv.take_party(0).map(h));
    run("take_party 3", &|sv| sv.take_party(3).map(h));
    run("take_party 9", &|sv| sv.take_party(9).map(h));
    run("take_box 0 0", &|sv| sv.take_box(0, 0).map(|p| json!(hex::encode(p))));
    run("take_box 0 1", &|sv| sv.take_box(0, 1).map(|p| json!(hex::encode(p))));
    run("take_box 24 0", &|sv| sv.take_box(24, 0).map(|p| json!(hex::encode(p))));
    run("put_box 3 4", &|sv| sv.put_box(&box00, 3, 4).map(|_| Value::Null));
    run("put_box 0 0", &|sv| sv.put_box(&box00, 0, 0).map(|_| Value::Null));
    run("first_empty", &|sv| Ok(json!(sv.first_empty(None))));
    run("first_empty 5", &|sv| Ok(json!(sv.first_empty(Some(5)))));
    run("first_empty -1", &|sv| Ok(json!(sv.first_empty(Some(-1)))));
    let mut lone = Save::new(std::fs::read(format!("{FX}lone.sav")).unwrap()).unwrap();
    assert_eq!(lone.take_party(1).err().unwrap().0, g["loneTake"].as_str().unwrap());
    let full = Save::new(std::fs::read(format!("{FX}full.sav")).unwrap()).unwrap();
    assert_eq!(json!(full.first_empty(Some(3))), g["fullFirstEmpty"]);
}

#[test]
fn from_watch_with_raw_matches() {
    let g = golden();
    let t = tables();
    let tr = Save::new(save()).unwrap().trainer();
    for c in g["fromWatchRaw"].as_array().unwrap() {
        let pkg = c[0].as_object().unwrap();
        let plain = logic::from_watch(pkg, &t, &tr, &mut NoRandom).unwrap();
        assert_eq!(hex::encode(plain), c[1].as_str().unwrap(), "{}", c[0]);
    }
}

#[test]
fn patches_match() {
    let g = golden();
    let a = save();
    let mut b = a.clone();
    for (off, n) in [(10usize, 3usize), (40, 1), (600, 20), (5000, 600), (0x80000, 32), (a.len() - 2, 2)] {
        for k in 0..n {
            b[off + k] ^= 0x5A;
        }
    }
    assert_eq!(sha(&b), g["patchedSha"].as_str().unwrap());
    let got: Vec<Value> = logic::ds_patches(&a, &b).unwrap().into_iter().map(|(o, d)| json!([o, hex::encode(d)])).collect();
    assert_eq!(Value::Array(got), g["patches"]);
}

#[test]
fn tables_round_trip() {
    let t = tables();
    assert_eq!(t.national_name(25), Some("Pikachu"));
    assert_eq!(t.from_nat(25), Some(653)); // the later mapping wins, as in Python
    assert!(Tables::from_bin(b"nonsense").is_err());
}

#[test]
fn pack_verify_finds_damage() {
    let dir = std::env::temp_dir().join(format!("tp-verify-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("a.bin"), b"hello").unwrap();
    std::fs::write(dir.join("b.bin"), b"world").unwrap();
    let sha_hello = sha(b"hello");
    let m = json!({"built": "x", "files": {"a.bin": {"size": 5, "sha256": sha_hello}, "b.bin": {"size": 5, "sha256": sha_hello},
                   "c.bin": {"size": 1, "sha256": ""}}});
    std::fs::write(dir.join("manifest.json"), m.to_string()).unwrap();
    use tamapoke_link_core::router::Pack;
    let (bad, built) = Pack::verify(&dir, false);
    assert_eq!((bad.len(), built.as_deref()), (1, Some("\"x\"")));
    let (bad, _) = Pack::verify(&dir, true);
    assert_eq!(bad, vec!["b.bin: damaged (checksum differs)".to_string(), "c.bin: missing or the wrong size".to_string()]);
    std::fs::remove_dir_all(dir).unwrap();
}

#[test]
fn box_views_read_every_box() {
    use tamapoke_link_core::screen::box_views;
    let sv = Save::new(save()).unwrap();
    let t = tables();
    let views = box_views(&sv, Some(&t));
    assert_eq!(views.iter().map(|v| v.name.clone()).collect::<Vec<_>>(), sv.box_names());
    assert_eq!(views.len(), 24);
    let g = golden();
    // every Pokémon golden.json lists in a box is on that box's screen, the other slots are empty
    let mut want = vec![vec![None; 30]; 24];
    for m in g["mons"].as_array().unwrap() {
        let w = &m["where"];
        if w[0] == "box" {
            want[w[1].as_u64().unwrap() as usize][w[2].as_u64().unwrap() as usize] =
                Some((m["describe"]["species"].as_u64().unwrap() as u16, m["parse"]["shiny"].as_bool().unwrap()));
        }
    }
    let got: Vec<Vec<_>> = views.iter().map(|v| v.slots.iter().map(|s| s.as_ref().map(|s| (s.nat, s.shiny))).collect()).collect();
    assert_eq!(got, want);
    assert!(want[0].iter().filter(|w| w.is_some()).count() >= 4);
}
