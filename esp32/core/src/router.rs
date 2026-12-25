//! Every route of `link/server.py` the DSi app and the watch app use, as one
//! pure function: `Link::handle(request, env) -> response`. No sockets here: the
//! device (or the Mac, for tests) does the HTTP and calls this.

use crate::screen;
use crate::bytes::hex;
use crate::env::{uuid_hex, Env};
use crate::gen5;
use crate::line;
use crate::logic::{self, Fail, R};
use crate::pak::Pak;
use crate::pyjson::{self, eq, truthy};
use crate::savefile::{Save, BOXES, BOX_SLOTS};
use crate::state::State;
use crate::tables::Tables;
use crate::text::{ds_line, ds_text};
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::Arc;

pub const DS_SAVE_MAX: usize = 2 * 1024 * 1024;
pub const WATCH_BODY_MAX: usize = 64 * 1024;
pub const WATCH_TEAM_MAX: usize = 6;

pub struct Request<'a> {
    pub method: &'a str,
    /// The request target: path and query.
    pub target: &'a str,
    /// The X-TamaPoke-Token header ("" if missing).
    pub token: &'a str,
    pub content_length: usize,
    /// The body; empty when it was over `max_body` and not read. The router
    /// takes it (a 1 MB save becomes the session's copy, not copied again).
    pub body: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Response {
    pub status: u16,
    pub content_type: &'static str,
    pub body: Vec<u8>,
}

const TEXT: &str = "text/plain; charset=ascii";
const JSON: &str = "application/json; charset=utf-8";
const BINARY: &str = "application/octet-stream";

impl Response {
    pub fn text(status: u16, lines: &[String]) -> Response {
        let mut s = lines.join("\n");
        s.push('\n');
        // .encode('ascii', 'replace')
        let body = s.chars().map(|c| if c.is_ascii() { c as u8 } else { b'?' }).collect();
        Response { status, content_type: TEXT, body }
    }
    pub fn json(status: u16, v: &Value) -> Response {
        Response { status, content_type: JSON, body: pyjson::dumps(v).into_bytes() }
    }
    pub fn error(status: u16, msg: &str) -> Response {
        Response::json(status, &json!({"error": msg}))
    }
}

/// What differs between the Mac and the device in what the apps are told.
pub struct Config {
    pub watch_token: String,
    pub ds_token: String,
    /// The DSi keeps at most this many saves open (3 on the Mac, 2 on the device).
    pub max_sessions: usize,
    pub ds_wrong_token: String,
    pub watch_wrong_token: String,
    pub no_tables: String,
    /// The DSi app matches "SESSION" at the start and sends its save again.
    pub session_lost: String,
}

impl Config {
    /// The Mac server's wording (for comparing answers with it).
    pub fn mac(watch_token: &str, ds_token: &str) -> Config {
        Config {
            watch_token: watch_token.into(),
            ds_token: ds_token.into(),
            max_sessions: 3,
            ds_wrong_token: "Wrong token: put the SD card in the Mac and run server.py --ds-setup".into(),
            watch_wrong_token: "wrong token: rebuild the watch app after --watch-config".into(),
            no_tables: "The ROM is needed once to read the game's tables: put \"Boundless Black 2 .nds\" next to the save (roms/nds) or choose it.".into(),
            session_lost: "SESSION: the Mac restarted, the save is sent again".into(),
        }
    }

    /// The device's wording: it is set up by tools/esp32_config.py.
    pub fn device(watch_token: &str, ds_token: &str) -> Config {
        Config {
            max_sessions: 2,
            ds_wrong_token: "Wrong token: put the SD card in the Mac and run tools/esp32_config.py".into(),
            session_lost: "SESSION: the link restarted, the save is sent again".into(),
            watch_wrong_token: "wrong token: rebuild the watch app after tools/esp32_config.py".into(),
            no_tables: "The link has no game tables: flash the data pack (tools/esp32_pack.py) once".into(),
            ..Config::mac(watch_token, ds_token)
        }
    }
}

/// The data pack: game tables, the Pokédex for both apps, maps and art.
#[derive(Default)]
pub struct Pack {
    pub tables: Option<Tables>,
    pub portraits: Option<Pak>,
    /// Shared with the device's screen, which reads it while a request is answered.
    pub sprites: Option<Arc<Pak>>,
    pub maps: Option<Pak>,
    pub dex_entries: Option<Pak>,
    pub dex_list: Option<PathBuf>,
    pub watch_dex: Option<(Value, PathBuf)>,
}

impl Pack {
    /// Whatever of the pack is in `dir` (missing parts answer with an error).
    pub fn open(dir: &Path) -> (Pack, Vec<String>) {
        let mut notes = vec![];
        let mut pack = Pack::default();
        match std::fs::read(dir.join("tables.bin")).map_err(|e| e.to_string()).and_then(|b| Tables::from_bin(&b)) {
            Ok(t) => pack.tables = Some(t),
            Err(e) => notes.push(format!("tables: {e}")),
        }
        let pak = |name: &str, notes: &mut Vec<String>| match Pak::open(&dir.join(name)) {
            Ok(p) => Some(p),
            Err(e) => {
                notes.push(format!("{name}: {e}"));
                None
            }
        };
        pack.portraits = pak("portraits.pak", &mut notes);
        pack.sprites = pak("sprites.pak", &mut notes).map(Arc::new);
        pack.maps = pak("maps.pak", &mut notes);
        pack.dex_entries = pak("dex-entries.pak", &mut notes);
        let list = dir.join("dex-list.txt");
        if list.exists() {
            pack.dex_list = Some(list);
        }
        let wd = dir.join("watch-dex.json");
        let version = std::fs::read(dir.join("manifest.json"))
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .and_then(|m| m.get("dexVersion").cloned());
        if let (true, Some(v)) = (wd.exists(), version) {
            pack.watch_dex = Some((v, wd));
        }
        (pack, notes)
    }

    /// Check the pack against its manifest.json: every file there with its
    /// size, and with `hashes` its SHA-256 too (seconds for the whole pack on
    /// the chip, so the device does it once per new pack). Gives the problems
    /// found ([] when all is well) and the manifest's "built" stamp.
    pub fn verify(dir: &Path, hashes: bool) -> (Vec<String>, Option<String>) {
        let m: Value = match std::fs::read(dir.join("manifest.json")).map_err(|e| e.to_string())
            .and_then(|b| serde_json::from_slice(&b).map_err(|e| e.to_string()))
        {
            Ok(m) => m,
            Err(e) => return (vec![format!("manifest.json: {e}")], None),
        };
        let built = m.get("built").map(|b| b.to_string());
        let mut bad = vec![];
        for (name, want) in m.get("files").and_then(Value::as_object).into_iter().flatten() {
            let path = dir.join(name);
            let size = std::fs::metadata(&path).map(|md| md.len()).ok();
            if size != want.get("size").and_then(Value::as_u64) {
                bad.push(format!("{name}: missing or the wrong size"));
                continue;
            }
            if hashes {
                use sha2::{Digest, Sha256};
                use std::io::Read;
                let mut h = Sha256::new();
                let ok = std::fs::File::open(&path).and_then(|mut f| {
                    let mut buf = vec![0u8; 16 * 1024];
                    loop {
                        let n = f.read(&mut buf)?;
                        if n == 0 {
                            break Ok(());
                        }
                        h.update(&buf[..n]);
                    }
                });
                let got: String = h.finalize().iter().map(|b| format!("{b:02x}")).collect();
                if ok.is_err() || Some(got.as_str()) != want.get("sha256").and_then(Value::as_str) {
                    bad.push(format!("{name}: damaged (checksum differs)"));
                }
            }
        }
        (bad, built)
    }

    /// Leave out what `verify` found damaged, so those routes say so instead of
    /// serving garbage.
    pub fn drop_bad(&mut self, bad: &[String]) {
        for b in bad {
            match b.split(':').next().unwrap_or("") {
                "tables.bin" => self.tables = None,
                "portraits.pak" => self.portraits = None,
                "sprites.pak" => self.sprites = None,
                "maps.pak" => self.maps = None,
                "dex-entries.pak" => self.dex_entries = None,
                "dex-list.txt" => self.dex_list = None,
                "watch-dex.json" | "manifest.json" => self.watch_dex = None,
                _ => {}
            }
        }
    }
}

pub struct Session {
    pub id: String,
    pub name: String,
    pub data: Vec<u8>,
    pub next: Option<(String, Vec<u8>)>,
    pub at: f64,
}

pub struct Link {
    pub st: State,
    pub sessions: Vec<Session>,
    pub pack: Pack,
    pub cfg: Config,
    /// The boxes of the save the DSi last opened or changed, for the device's
    /// screen; `shown_version` goes up each time they change.
    pub shown: Option<Vec<screen::BoxView>>,
    pub shown_version: u32,
}

/// Constant-time comparison of a token.
fn same_token(a: &str, b: &str) -> bool {
    let (a, b) = (a.as_bytes(), b.as_bytes());
    let mut diff = (a.len() != b.len()) as u8;
    for i in 0..a.len().max(b.len()) {
        diff |= a.get(i).copied().unwrap_or(0) ^ b.get(i).copied().unwrap_or(1);
    }
    diff == 0 && !b.is_empty()
}

/// `{k: v[-1] for k, v in urllib.parse.parse_qs(query).items()}` (blank values dropped).
pub fn parse_qs(query: &str) -> Map<String, Value> {
    fn unquote(s: &str) -> String {
        let s = s.replace('+', " ");
        let b = s.as_bytes();
        let mut out = Vec::with_capacity(b.len());
        let mut i = 0;
        while i < b.len() {
            if b[i] == b'%' && i + 2 < b.len() {
                if let (Some(h), Some(l)) = ((b[i + 1] as char).to_digit(16), (b[i + 2] as char).to_digit(16)) {
                    out.push((h * 16 + l) as u8);
                    i += 3;
                    continue;
                }
            }
            out.push(b[i]);
            i += 1;
        }
        String::from_utf8_lossy(&out).into_owned()
    }
    let mut q = Map::new();
    for part in query.split('&') {
        let Some((k, v)) = part.split_once('=') else { continue };
        if v.is_empty() {
            continue;
        }
        q.insert(unquote(k), json!(unquote(v)));
    }
    q
}

fn qs<'a>(q: &'a Map<String, Value>, k: &str) -> Option<&'a str> {
    q.get(k).and_then(Value::as_str)
}

fn thousands(n: usize) -> String {
    let s = n.to_string();
    let mut out = String::new();
    for (i, c) in s.chars().enumerate() {
        if i > 0 && (s.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(c);
    }
    out
}

const ART: [&str; 4] = ["/api/ds/portrait", "/api/ds/sprite", "/api/ds/map", "/api/ds/dex"];

impl Link {
    pub fn new(st: State, pack: Pack, cfg: Config) -> Link {
        Link { st, sessions: vec![], pack, cfg, shown: None, shown_version: 0 }
    }

    fn show(&mut self, sv: &Save) {
        let views = screen::box_views(sv, self.pack.tables.as_ref());
        if self.shown.as_ref() != Some(&views) {
            self.shown = Some(views);
            self.shown_version = self.shown_version.wrapping_add(1);
        }
    }

    /// The most the HTTP layer should read of a request's body (more: don't read it).
    pub fn max_body(target: &str) -> usize {
        if target.starts_with("/api/ds/") { DS_SAVE_MAX } else { WATCH_BODY_MAX }
    }

    fn save(&mut self, env: &mut dyn Env) -> R<()> {
        env.save_state(&self.st.to_bytes()).map_err(|e| Fail::api(e.to_string()))
    }

    fn tables(&self) -> R<&Tables> {
        self.pack.tables.as_ref().ok_or_else(|| Fail::api(self.cfg.no_tables.clone()))
    }

    pub fn handle(&mut self, mut req: Request, env: &mut dyn Env) -> Response {
        let path = req.target.split('?').next().unwrap_or("");
        match req.method {
            "GET" if path.starts_with("/api/watch/") => Response::error(405, "use POST"),
            "POST" if path.starts_with("/api/ds/") => self.ds(path, &mut req, env),
            "POST" if path.starts_with("/api/watch/") => self.watch(path, &req, env),
            _ => Response::error(404, "not found"),
        }
    }

    // ---- the DSi app ------------------------------------------------------------

    fn ds(&mut self, path: &str, req: &mut Request, env: &mut dyn Env) -> Response {
        if !same_token(req.token, &self.cfg.ds_token) {
            return Response::text(401, &[format!("ERR\t{}", self.cfg.ds_wrong_token)]);
        }
        let q = parse_qs(req.target.split_once('?').map(|x| x.1).unwrap_or(""));
        let n = req.content_length;
        let art = ART.contains(&path);
        if !art {
            env.log(&format!("{}{}", &path[8..], if n > 0 { format!(" (receiving {} bytes)", thousands(n)) } else { String::new() }));
        }
        if n > DS_SAVE_MAX {
            return Response::text(413, &["ERR\tThat file is too big to be a save".into()]);
        }
        let fail = |e: Fail| Response::text(e.status, &[format!("ERR\t{}", ds_text(&e.msg))]);
        match path {
            "/api/ds/portrait" | "/api/ds/sprite" | "/api/ds/map" => {
                return match self.ds_art(path, &q) {
                    Ok(b) => Response { status: 200, content_type: BINARY, body: b },
                    Err(e) => fail(e),
                };
            }
            "/api/ds/dex" => {
                return match self.ds_dex(&q) {
                    Ok(body) => {
                        env.log(&format!("dex {} -> ok", qs(&q, "k").unwrap_or("list")));
                        Response { status: 200, content_type: TEXT, body }
                    }
                    Err(e) => fail(e),
                };
            }
            _ => {}
        }
        let body = std::mem::take(&mut req.body);
        let out = match path {
            "/api/ds/hello" => Ok([vec!["OK\tTamaPoke Link".to_string()], self.link_lines(env)].concat()),
            "/api/ds/open" => self.ds_open(&q, body, env),
            "/api/ds/link" => self.ds_link(&q, env),
            "/api/ds/prepare" => self.ds_prepare_route(&q, env),
            "/api/ds/commit" => self.ds_commit_route(&q, env),
            "/api/ds/abort" => self.ds_abort(&q, env),
            "/api/ds/settle" => self.ds_settle_route(&q, env),
            "/api/ds/recall" => self.ds_recall(&q, env),
            _ => return Response::text(404, &["ERR\tnot found".into()]),
        };
        let (status, lines) = match out {
            Ok(lines) => (200, lines),
            Err(e) => (e.status, vec![format!("ERR\t{}", ds_text(&e.msg))]),
        };
        let first: String = lines[0].chars().take(80).collect();
        env.log(&format!("{} -> {}", &path[8..], if status != 200 { first.as_str() } else { "ok" }));
        Response::text(status, &lines)
    }

    fn ds_art(&self, path: &str, q: &Map<String, Value>) -> R<Vec<u8>> {
        let missing = |what: &str| Fail::new(503, format!("The link has no {what} yet: flash the data pack again."));
        if path == "/api/ds/map" {
            let r = qs(q, "r").unwrap_or("");
            if r != "U" && r != "J" {
                return Err(Fail::new(404, "No such map."));
            }
            let pak = self.pack.maps.as_ref().ok_or_else(|| missing("maps"))?;
            return pak.get(r).map_err(|e| Fail::api(e.to_string()))?.ok_or_else(|| missing("maps"));
        }
        let n = pyjson::int(Some(q.get("n").unwrap_or(&json!(0))))?;
        if !(1..=1025).contains(&n) {
            return Ok(vec![]); // SpriteCollab has nothing there (what the Mac answers)
        }
        let key = format!("{n:04}{}", if qs(q, "shiny") == Some("1") { "s" } else { "" });
        let (pak, what) = if path == "/api/ds/portrait" { (self.pack.portraits.as_ref(), "portraits") } else { (self.pack.sprites.as_deref(), "sprites") };
        let pak = pak.ok_or_else(|| missing(what))?;
        pak.get(&key).map_err(|e| Fail::api(e.to_string()))?.ok_or_else(|| missing(&format!("{what} for #{n}")))
    }

    fn ds_dex(&self, q: &Map<String, Value>) -> R<Vec<u8>> {
        let none = || Fail::new(503, "The Pokedex isn't on the link yet: flash the data pack again.");
        match qs(q, "k") {
            Some(k) => {
                let pak = self.pack.dex_entries.as_ref().ok_or_else(none)?;
                pak.get(k).map_err(|e| Fail::api(e.to_string()))?.ok_or_else(|| Fail::new(404, "That Pokemon isn't in the Pokedex."))
            }
            None => std::fs::read(self.pack.dex_list.as_ref().ok_or_else(none)?).map_err(|e| Fail::api(e.to_string())),
        }
    }

    fn session(&mut self, sid: Option<&str>, now: f64) -> R<usize> {
        let sid = sid.unwrap_or("");
        let i = self
            .sessions
            .iter()
            .position(|s| s.id == sid)
            .ok_or_else(|| Fail::new(409, self.cfg.session_lost.clone()))?;
        self.sessions[i].at = now;
        Ok(i)
    }

    fn ds_open(&mut self, q: &Map<String, Value>, body: Vec<u8>, env: &mut dyn Env) -> R<Vec<String>> {
        let h = hex(&Sha256::digest(&body));
        let now = env.now();
        let op = qs(q, "op").filter(|s| !s.is_empty());
        logic::ds_settle(&mut self.st, Some(&h), op, qs(q, "written") == Some("1"), now);
        self.save(env)?;
        let sv = Save::new(body)?;
        let raw = qs(q, "name").filter(|s| !s.is_empty()).unwrap_or("save.sav");
        let name = raw.rsplit('/').next().unwrap_or("").to_string();
        let sid = uuid_hex(&env.uuid4())[..12].to_string();
        // keep the newest ones: the DSi has one save open at a time
        let keep = self.cfg.max_sessions.saturating_sub(1);
        let mut order: Vec<usize> = (0..self.sessions.len()).collect();
        order.sort_by(|&a, &b| self.sessions[a].at.partial_cmp(&self.sessions[b].at).unwrap());
        let drop: Vec<String> = order[..order.len().saturating_sub(keep)].iter().map(|&i| self.sessions[i].id.clone()).collect();
        self.sessions.retain(|s| !drop.contains(&s.id));
        let trainer = sv.trainer();
        self.show(&sv);
        let lines = self.save_lines(&sv); // as Python: the session is kept even if this fails
        self.sessions.push(Session { id: sid.clone(), name: name.clone(), data: sv.data, next: None, at: now });
        self.st.d.insert("ds".into(), json!({"at": pyjson::float(now), "save": name, "trainer": trainer.name}));
        self.save(env)?;
        Ok([vec![format!("OK\t{sid}")], lines?, self.link_lines(env)].concat())
    }

    fn ds_link(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let now = env.now();
        if let Some(s) = self.sessions.iter_mut().find(|s| Some(s.id.as_str()) == qs(q, "s")) {
            s.at = now;
            let mut ds = pyjson::obj(self.st.d.get("ds"));
            ds.insert("at".into(), pyjson::float(now));
            self.st.d.insert("ds".into(), Value::Object(ds));
        }
        Ok([vec!["OK".to_string()], self.link_lines(env)].concat())
    }

    fn ds_prepare_route(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let now = env.now();
        let i = self.session(qs(q, "s"), now)?;
        let (op, new) = self.ds_prepare(i, qs(q, "kind"), q, env)?;
        let patches = logic::ds_patches(&self.sessions[i].data, &new)?;
        let mut out = vec![format!("OK\t{op}\t{:08x}\t{}\t{}", crc32fast::hash(&new), new.len(), patches.len())];
        out.extend(patches.iter().map(|(off, d)| format!("X\t{off:x}\t{}", hex(d))));
        self.sessions[i].next = Some((op, new));
        Ok(out)
    }

    /// Make a change on a copy of the session's save -> (op id, new bytes).
    fn ds_prepare(&mut self, i: usize, kind: Option<&str>, q: &Map<String, Value>, env: &mut dyn Env) -> R<(String, Vec<u8>)> {
        let mut sv = Save::new(self.sessions[i].data.clone())?;
        let held = logic::ds_reserved(&self.st);
        let payload = match kind {
            Some("send") => {
                let where_ = logic::parse_where(qs(q, "where").unwrap_or(""));
                if !matches!(where_[0].as_str(), Some("party" | "box")) {
                    return Err(Fail::api("which Pokémon?"));
                }
                let t = self.tables()?;
                let plain = logic::take(&mut sv, &where_, t)?;
                let vid = logic::new_visitor_id(env);
                let mut v = logic::visitor_payload(&plain, t, vid)?;
                v.insert("from".into(), Value::Array(where_));
                json!({"visitor": v})
            }
            Some("cancel") => {
                let id = q.get("id");
                let o = self
                    .st
                    .items("outbox")
                    .iter()
                    .find(|o| eq(o.get("id"), id))
                    .cloned()
                    .ok_or_else(|| Fail::api("It already went to the watch."))?;
                if logic::held(&held, o.get("id")) {
                    return Err(Fail::api("It is being put back already."));
                }
                let from = o.get("from").and_then(Value::as_array);
                let prefer = match from {
                    Some(f) if !f.is_empty() && f[0] == "box" => Some(pyjson::int(f.get(1))?),
                    _ => None,
                };
                let raw = logic::b64decode(&pyjson::to_str(o.get("raw").unwrap_or(&Value::Null)))?;
                let (b, s) = logic::put(&mut sv, &raw, prefer)?;
                json!({"outboxId": o["id"], "name": o.get("nickname").cloned().unwrap_or(Value::Null), "spot": [b, s]})
            }
            Some("deposit") => {
                let ids: Vec<Value> = if qs(q, "all") == Some("1") {
                    self.st.items("inbox").iter().map(|i| i.get("id").cloned().unwrap_or(Value::Null)).collect()
                } else {
                    vec![q.get("id").cloned().unwrap_or(Value::Null)]
                };
                let ids: Vec<Option<String>> =
                    ids.into_iter().filter(|x| !logic::held(&held, Some(x))).map(|x| x.as_str().map(str::to_string)).collect();
                let b = qs(q, "box").unwrap_or("");
                let prefer = if pyjson::isdigit(b) { Some(pyjson::int_str(b)?) } else { None };
                let t = self.tables()?;
                let done = logic::deposit(&mut sv, &self.st, &ids, prefer, t, env)?;
                json!({
                    "ids": done.iter().map(|(item, _)| item["id"].clone()).collect::<Vec<_>>(),
                    "spots": done.iter().map(|(_, (b, s))| json!([b, s])).collect::<Vec<_>>(),
                })
            }
            _ => return Err(Fail::api("unknown change")),
        };
        let new = sv.sealed()?;
        let op = uuid_hex(&env.uuid4())[..12].to_string();
        // one change at a time per DSi: a newer prepare replaces one that was never written
        let sid = self.sessions[i].id.clone();
        self.st.list("dsPending").retain(|p| p.get("session").and_then(Value::as_str) != Some(sid.as_str()));
        let name = self.sessions[i].name.clone();
        let post = hex(&Sha256::digest(&new));
        let now = env.now();
        self.st.list("dsPending").push(json!({
            "op": op, "kind": kind, "session": sid, "name": name, "post": post, "at": pyjson::float(now), "payload": payload,
        }));
        self.sessions[i].next = None;
        self.save(env)?;
        Ok((op, new))
    }

    fn ds_commit_route(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let now = env.now();
        let i = self.session(qs(q, "s"), now)?;
        let op = qs(q, "op");
        let p = self.st.items("dsPending").iter().find(|p| p.get("op").and_then(Value::as_str) == op && op.is_some()).cloned();
        let new = match &self.sessions[i].next {
            Some((o, _)) if Some(o.as_str()) == op => self.sessions[i].next.take().map(|x| x.1),
            _ => None,
        };
        let (Some(p), Some(new)) = (p, new) else {
            return Err(Fail::new(409, "That change was already settled."));
        };
        logic::ds_commit(&mut self.st, &p, now);
        self.sessions[i].data = new;
        self.save(env)?;
        // checked again, in place
        let sv = Save { data: std::mem::take(&mut self.sessions[i].data) };
        let lines = sv.validate().map_err(Fail::from).and_then(|_| self.save_lines(&sv));
        if lines.is_ok() {
            self.show(&sv);
        }
        self.sessions[i].data = sv.data;
        Ok([vec!["OK".to_string()], lines?, self.link_lines(env)].concat())
    }

    fn ds_abort(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let op = q.get("op").cloned();
        self.st.list("dsPending").retain(|p| !eq(p.get("op"), op.as_ref()));
        for s in &mut self.sessions {
            if s.next.as_ref().is_some_and(|(o, _)| op.as_ref().and_then(Value::as_str) == Some(o.as_str())) {
                s.next = None;
            }
        }
        self.save(env)?;
        Ok([vec!["OK".to_string()], self.link_lines(env)].concat())
    }

    fn ds_settle_route(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let now = env.now();
        logic::ds_settle(&mut self.st, None, qs(q, "op"), qs(q, "written") == Some("1"), now);
        self.save(env)?;
        Ok(vec!["OK".into()])
    }

    fn ds_recall(&mut self, q: &Map<String, Value>, env: &mut dyn Env) -> R<Vec<String>> {
        let slot = json!(pyjson::int(Some(q.get("slot").unwrap_or(&json!(-1))))?);
        if qs(q, "cancel") == Some("1") {
            self.st.list("recalls").retain(|r| !eq(r.get("slot"), Some(&slot)));
        } else {
            let team: Vec<Value> = self.watch_team();
            let pet = team.iter().find(|p| eq(p.get("slot"), Some(&slot)));
            let Some(pet) = pet.filter(|p| !truthy(p.get("isEgg"))) else {
                return Err(Fail::api("no Pokémon in that watch slot"));
            };
            let species = pet.get("species").cloned().ok_or_else(|| Fail::api("'species'"))?;
            let name = pet.get("name").cloned().unwrap_or(Value::Null);
            let recalls = self.st.list("recalls");
            recalls.retain(|r| !eq(r.get("slot"), Some(&slot)));
            recalls.push(json!({"slot": slot, "species": species, "name": name}));
        }
        self.save(env)?;
        Ok([vec!["OK".to_string()], self.link_lines(env)].concat())
    }

    fn watch_team(&self) -> Vec<Value> {
        self.st.d.get("watch").and_then(|w| w.get("team")).and_then(Value::as_array).cloned().unwrap_or_default()
    }

    // ---- the DSi's text records ---------------------------------------------------

    fn ds_mon(d: &logic::Desc) -> String {
        let joined = |a: &[i64; 6]| a.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(",");
        let moves = d
            .move_info
            .iter()
            .map(|(n, t, pp, mx)| format!("{}^{t}^{pp}^{mx}", ds_text(n)))
            .collect::<Vec<_>>()
            .join("|");
        line!(
            d.species, d.species_name, d.nickname, d.level, d.shiny as i32, if d.gender.is_empty() { "-" } else { d.gender },
            d.egg as i32, d.can_send as i32, d.reason, d.nature, d.nature_up, d.nature_down, d.ability, d.item, d.ot,
            d.exp, moves, joined(&d.base), joined(&d.ivs), joined(&d.evs), joined(&d.stats)
        )
    }

    pub fn save_lines(&self, sv: &Save) -> R<Vec<String>> {
        let t = self.tables()?;
        let mut party = vec![];
        for i in 0..sv.party_count() {
            party.push(match sv.get(crate::savefile::Where::Party(i as i64))? {
                Some(p) => Some(logic::describe(&p, t)?),
                None => None,
            });
        }
        if party.iter().flatten().filter(|p| !p.egg).count() <= 1 {
            for p in party.iter_mut().flatten() {
                if p.can_send {
                    p.can_send = false;
                    p.reason = "Your party needs at least one Pokémon.".into();
                }
            }
        }
        let mut boxes = vec![];
        for b in 0..BOXES {
            let mut row = vec![];
            for s in 0..BOX_SLOTS {
                row.push(match sv.get(crate::savefile::Where::Box(b as i64, s as i64))? {
                    Some(p) => Some(logic::describe(&p, t)?),
                    None => None,
                });
            }
            boxes.push(row);
        }
        let tr = sv.trainer();
        let mut lines = vec![line!("T", tr.name, format!("{:05}", tr.tid))];
        for (i, p) in party.iter().enumerate() {
            if let Some(p) = p {
                lines.push(format!("P\t{}\t{}", ds_line(&[i.to_string()]), Self::ds_mon(p)));
            }
        }
        for (b, name) in sv.box_names().iter().enumerate() {
            lines.push(line!("N", b, name));
            for (s, p) in boxes[b].iter().enumerate() {
                if let Some(p) = p {
                    lines.push(format!("B\t{}\t{}", line!(b, s), Self::ds_mon(p)));
                }
            }
        }
        Ok(lines)
    }

    pub fn link_lines(&self, env: &mut dyn Env) -> Vec<String> {
        let now = env.now();
        let w = self.st.d.get("watch").filter(|w| truthy(Some(w)));
        let held = logic::ds_reserved(&self.st);
        let recalled: Vec<Value> = self.st.items("recalls").iter().map(|r| r.get("slot").cloned().unwrap_or(Value::Null)).collect();
        let ago = |v: Option<&Value>| (now - v.and_then(Value::as_f64).unwrap_or(0.0)) as i64;
        let t = |v: Option<&Value>| pyjson::text_of(v);
        let or_empty = |v: Option<&Value>| if truthy(v) { t(v) } else { String::new() };
        let mut lines = vec![line!("S", w.map(|w| ago(w.get("at"))).unwrap_or(-1))];
        for p in w.and_then(|w| w.get("team")).and_then(Value::as_array).into_iter().flatten() {
            let slot = p.get("slot").cloned().unwrap_or(json!(0));
            lines.push(line!(
                "M", t(Some(&slot)), t(Some(p.get("species").unwrap_or(&json!(0)))), or_empty(p.get("name")),
                or_empty(p.get("speciesName")), t(Some(p.get("level").unwrap_or(&json!(0)))), truthy(p.get("shiny")) as i32,
                truthy(p.get("isEgg")) as i32, truthy(p.get("fromSave")) as i32,
                recalled.iter().any(|r| eq(Some(r), p.get("slot"))) as i32
            ));
        }
        for o in self.st.items("outbox") {
            lines.push(line!(
                "O", t(o.get("id")), t(o.get("nickname")), t(o.get("speciesName")), t(o.get("level")),
                truthy(o.get("shiny")) as i32, logic::held(&held, o.get("id")) as i32, t(o.get("species"))
            ));
        }
        for i in self.st.items("inbox") {
            let pv = i.get("preview");
            let g = |k: &str| pv.and_then(|p| p.get(k));
            let name = if truthy(g("nick")) { t(g("nick")) } else { t(g("speciesName")) };
            lines.push(line!(
                "I", t(i.get("id")), name, t(g("speciesName")), t(g("level")), truthy(g("shiny")) as i32,
                truthy(g("fromSave")) as i32, logic::held(&held, i.get("id")) as i32, t(g("species"))
            ));
        }
        for e in self.st.items("log").iter().take(12) {
            lines.push(line!("L", ago(e.get("at")), t(e.get("text"))));
        }
        lines
    }

    // ---- the watch app ------------------------------------------------------------

    fn watch(&mut self, path: &str, req: &Request, env: &mut dyn Env) -> Response {
        if !same_token(req.token, &self.cfg.watch_token) {
            return Response::error(401, &self.cfg.watch_wrong_token.clone());
        }
        if !matches!(path, "/api/watch/dex" | "/api/watch/sync" | "/api/watch/ack" | "/api/watch/deposit") {
            return Response::error(404, "not found");
        }
        let body = match Self::json_body(req) {
            Ok(b) => b,
            Err(e) => return Response::error(e.status, &e.msg),
        };
        let out = match path {
            "/api/watch/dex" => return self.watch_dex(&body),
            "/api/watch/sync" => self.watch_sync(&body, env),
            "/api/watch/ack" => self.watch_ack(&body, env),
            _ => self.watch_deposit(&body, env),
        };
        match out {
            Ok(v) => Response::json(200, &v),
            Err(e) => Response::error(e.status, &e.msg),
        }
    }

    fn json_body(req: &Request) -> R<Map<String, Value>> {
        if req.content_length > WATCH_BODY_MAX {
            return Err(Fail::new(413, "too large"));
        }
        if req.body.is_empty() {
            return Ok(Map::new());
        }
        match serde_json::from_slice::<Value>(&req.body) {
            Ok(Value::Object(m)) => Ok(m),
            _ => Err(Fail::api("bad JSON")),
        }
    }

    fn watch_dex(&self, body: &Map<String, Value>) -> Response {
        let Some((version, path)) = &self.pack.watch_dex else {
            return Response::error(503, "The Pokedex isn't on the link yet: flash the data pack again.");
        };
        if eq(body.get("have"), Some(version)) {
            return Response::json(200, &json!({"version": version, "same": true}));
        }
        match std::fs::read(path) {
            Ok(b) => Response { status: 200, content_type: JSON, body: b },
            Err(e) => Response::error(400, &e.to_string()),
        }
    }

    fn team(&self, raw: Option<&Value>) -> R<Vec<Value>> {
        let t = self.tables()?;
        let mut team: Vec<Value> = match raw {
            Some(Value::Array(a)) => a.iter().filter(|p| p.is_object()).take(WATCH_TEAM_MAX).cloned().collect(),
            _ => vec![],
        };
        for p in team.iter_mut() {
            let name = if truthy(p.get("isEgg")) {
                "Egg".to_string()
            } else {
                let s = p.get("species").filter(|s| truthy(Some(s))).cloned().unwrap_or(json!(0));
                t.national_name(pyjson::int(Some(&s))?).unwrap_or("?").to_string()
            };
            p.as_object_mut().unwrap().insert("speciesName".into(), json!(name));
        }
        Ok(team)
    }

    fn watch_sync(&mut self, body: &Map<String, Value>, env: &mut dyn Env) -> R<Value> {
        let team = self.team(body.get("team").filter(|v| truthy(Some(v))))?;
        let have: Vec<Value> = body.get("have").and_then(Value::as_array).cloned().unwrap_or_default();
        let now = env.now();
        self.st.d.insert("watch".into(), json!({"team": team, "at": pyjson::float(now)}));
        self.arrived(&have, now);
        // a recall is done once that pet isn't in its slot any more
        self.st.list("recalls").retain(|r| {
            team.iter().any(|p| eq(p.get("slot"), r.get("slot")) && eq(p.get("species"), r.get("species")))
        });
        self.save(env)?;
        let held = logic::ds_reserved(&self.st);
        let outbox: Vec<Value> = self.st.items("outbox").iter().filter(|o| !logic::held(&held, o.get("id"))).cloned().collect();
        Ok(json!({"outbox": outbox, "recalls": self.st.items("recalls")}))
    }

    fn arrived(&mut self, ids: &[Value], now: f64) {
        let arrived: Vec<Value> =
            self.st.items("outbox").iter().filter(|o| ids.iter().any(|h| eq(o.get("id"), Some(h)))).cloned().collect();
        for o in arrived {
            let box_ = self.st.list("outbox");
            if let Some(k) = box_.iter().position(|x| *x == o) {
                box_.remove(k);
            }
            self.st.note(format!("{} arrived on the watch", pyjson::to_str(o.get("nickname").unwrap_or(&Value::Null))), now);
        }
    }

    fn watch_ack(&mut self, body: &Map<String, Value>, env: &mut dyn Env) -> R<Value> {
        let now = env.now();
        if let Some(team @ Value::Array(_)) = body.get("team") {
            let team = self.team(Some(team))?;
            self.st.d.insert("watch".into(), json!({"team": team, "at": pyjson::float(now)}));
        }
        let ids: Vec<Value> = body.get("ids").and_then(Value::as_array).cloned().unwrap_or_default();
        self.arrived(&ids, now);
        self.save(env)?;
        Ok(json!({"ok": true}))
    }

    fn watch_deposit(&mut self, body: &Map<String, Value>, env: &mut dyn Env) -> R<Value> {
        let id = body.get("id").filter(|v| truthy(Some(v)));
        let pid = id.map(pyjson::to_str).unwrap_or_default();
        if pid.is_empty() {
            return Err(Fail::api("missing id"));
        }
        let pidv = json!(pid);
        if self.st.items("deposited").iter().any(|d| eq(Some(d), Some(&pidv)))
            || self.st.items("inbox").iter().any(|i| eq(i.get("id"), Some(&pidv)))
        {
            return Ok(json!({"ok": true})); // a retry: already here
        }
        if !truthy(body.get("species")) {
            return Err(Fail::api("missing species"));
        }
        if truthy(body.get("raw")) {
            let plain = logic::b64decode(&pyjson::to_str(&body["raw"]))?;
            if plain.len() != gen5::SIZE || gen5::checksum(&plain) != u16::from_le_bytes([plain[6], plain[7]]) {
                return Err(Fail::api("damaged Pokémon data"));
            }
        }
        let preview = logic::inbox_preview(body, self.tables()?)?;
        let now = env.now();
        let caught = truthy(body.get("caught"));
        let name = if truthy(preview.get("nick")) { pyjson::to_str(&preview["nick"]) } else { pyjson::to_str(&preview["speciesName"]) };
        self.st.list("inbox").push(json!({"id": pid, "at": pyjson::float(now), "pkg": body, "preview": preview}));
        let slot = body.get("slot").cloned();
        self.st.list("recalls").retain(|r| !eq(r.get("slot"), slot.as_ref()));
        self.st.note(if caught { format!("{name} was caught on the watch") } else { format!("{name} came from the watch") }, now);
        self.save(env)?;
        Ok(json!({"ok": true}))
    }
}
