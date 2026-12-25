//! TamaPoke Link's core on a Mac: the same routes the ESP32 serves, for the
//! replay tests (a fixed clock and Python's random generator, so answers can be
//! compared with link/server.py byte for byte) and for running the DSi app on
//! the Mac against it. Also builds the data pack's tables.bin.
//!
//!   tamapoke-link-host serve --data DIR --pack DIR [--port 8642] [--sessions 2] [--wording mac|device]
//!                            [--fake-time T --date Y-M-D --seed N]
//!   tamapoke-link-host pack-tables ROMDATA.json NATIONAL.json OUT/tables.bin
//!   tamapoke-link-host verify-pack DIR

mod pyrandom;

use pyrandom::PyRandom;
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use tamapoke_link_core::env::Env;
use tamapoke_link_core::http;
use tamapoke_link_core::router::{Config, Link, Pack, Request};
use tamapoke_link_core::state::State;
use tamapoke_link_core::tables::Tables;

struct HostEnv {
    data: PathBuf,
    fake_time: Option<f64>,
    date: Option<(i32, u32, u32)>,
    rng: Option<PyRandom>,
    uuids: u128,
}

impl Env for HostEnv {
    fn now(&mut self) -> f64 {
        self.fake_time.unwrap_or_else(|| {
            std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs_f64()
        })
    }
    fn today(&mut self) -> (i32, u32, u32) {
        self.date.unwrap_or_else(|| {
            let out = std::process::Command::new("date").arg("+%Y %m %d").output().expect("date");
            let s = String::from_utf8_lossy(&out.stdout);
            let v: Vec<i64> = s.split_whitespace().filter_map(|x| x.parse().ok()).collect();
            (v[0] as i32, v[1] as u32, v[2] as u32)
        })
    }
    fn getrandbits(&mut self, k: u32) -> u32 {
        match &mut self.rng {
            Some(r) => r.getrandbits(k),
            None => {
                let mut b = [0u8; 4];
                getrandom::getrandom(&mut b).expect("random");
                u32::from_le_bytes(b) >> (32 - k)
            }
        }
    }
    fn uuid4(&mut self) -> [u8; 16] {
        if self.rng.is_some() {
            // tests: the n-th UUID is (n << 96) | n, as the Python harness makes them
            self.uuids += 1;
            ((self.uuids << 96) | self.uuids).to_be_bytes()
        } else {
            let mut b = [0u8; 16];
            getrandom::getrandom(&mut b).expect("random");
            b[6] = (b[6] & 0x0f) | 0x40;
            b[8] = (b[8] & 0x3f) | 0x80;
            b
        }
    }
    fn save_state(&mut self, json: &[u8]) -> std::io::Result<()> {
        let path = self.data.join("state.json");
        let tmp = self.data.join("state.json.tmp");
        std::fs::write(&tmp, json)?;
        std::fs::rename(tmp, path)
    }
    fn log(&mut self, line: &str) {
        eprintln!("DSi {line}");
    }
}

fn serve_one(stream: TcpStream, link: Arc<Mutex<(Link, HostEnv)>>) -> std::io::Result<()> {
    stream.set_read_timeout(Some(std::time::Duration::from_secs(30)))?;
    let inc = http::read_request(&stream, Link::max_body)?;
    let resp = {
        let mut g = link.lock().unwrap();
        let (link, env) = &mut *g;
        let req = Request { method: &inc.method, target: &inc.target, token: &inc.token, content_length: inc.content_length, body: inc.body };
        link.handle(req, env)
    };
    http::write_response(&stream, &resp, &[])
}

fn arg(args: &[String], k: &str) -> Option<String> {
    args.iter().position(|a| a == k).and_then(|i| args.get(i + 1)).cloned()
}

fn token(data: &PathBuf, name: &str) -> String {
    let p = data.join(name);
    if !p.exists() {
        let mut b = [0u8; 18];
        getrandom::getrandom(&mut b).expect("random");
        const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let s: String = b.chunks(3).flat_map(|c| {
            let n = (c[0] as u32) << 16 | (c[1] as u32) << 8 | c[2] as u32;
            (0..4).rev().map(move |k| A[((n >> (6 * k)) & 63) as usize] as char)
        }).collect();
        std::fs::write(&p, s).expect("write token");
    }
    std::fs::read_to_string(p).expect("token").trim().to_string()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("pack-tables") if args.len() == 5 => {
            let rom: serde_json::Value = serde_json::from_slice(&std::fs::read(&args[2]).expect("romdata")).expect("romdata JSON");
            let nat: serde_json::Value = serde_json::from_slice(&std::fs::read(&args[3]).expect("national")).expect("national JSON");
            let f = Tables::file_from_json(&rom, &nat).unwrap_or_else(|e| panic!("{e}"));
            let bin = Tables::to_bin(&f);
            Tables::from_bin(&bin).expect("round trip");
            std::fs::write(&args[4], &bin).expect("write tables.bin");
            println!("{}: {} bytes", args[4], bin.len());
        }
        Some("verify-pack") if args.len() == 3 => {
            let (bad, built) = Pack::verify(std::path::Path::new(&args[2]), true);
            println!("pack built {}: {}", built.unwrap_or_default(), if bad.is_empty() { "all files check out".into() } else { bad.join("; ") });
            std::process::exit(if bad.is_empty() { 0 } else { 1 });
        }
        Some("render") if args.len() >= 4 => {
            // tamapoke-link-host render PACK OUT [--save FILE [--box N] | --demo | --message] [--boot | --off | --turn] [--no-crt] [--frames N]
            // writes OUT-000.ppm, ... (one frame every 50 ms) of the device's screen
            use tamapoke_link_core::screen;
            let (pack, _) = Pack::open(std::path::Path::new(&args[2]));
            let frames: usize = arg(&args, "--frames").map(|n| n.parse().expect("--frames N")).unwrap_or(1);
            let boot = args.iter().any(|a| a == "--boot");
            let at = arg(&args, "--box").map(|n| n.parse::<usize>().ok().filter(|n| *n > 0).expect("--box N") - 1).unwrap_or(0);
            let turn = args.iter().any(|a| a == "--turn");
            let views = if let Some(f) = arg(&args, "--save") {
                let sv = tamapoke_link_core::savefile::Save::new(std::fs::read(f).expect("save")).unwrap_or_else(|e| panic!("{}", e.0));
                screen::box_views(&sv, pack.tables.as_ref())
            } else if boot || args.iter().any(|a| a == "--demo") {
                // #1 to #30, like the game's Pokédex grid
                let slots = (1..=30u16).map(|n| Some(screen::Slot { nat: n, shiny: false, egg: false, nick: String::new() })).collect();
                let mut views = vec![screen::BoxView { name: "Box 1".into(), trainer: String::new(), slots }];
                if turn {
                    let slots = (31..=60u16).map(|n| Some(screen::Slot { nat: n, shiny: false, egg: false, nick: String::new() })).collect();
                    views.push(screen::BoxView { name: "Box 2".into(), trainer: String::new(), slots });
                }
                views
            } else {
                vec![]
            };
            let mut boxes = screen::Boxes::new(views, at);
            boxes.load(pack.sprites.as_deref(), || true);
            let mut px = vec![0u16; screen::W * screen::H];
            // as the device shows it: with the CRT look (--no-crt for the plain picture)
            let crt = (!args.iter().any(|a| a == "--no-crt")).then(screen::CrtFilter::new);
            let off = args.iter().any(|a| a == "--off");
            let mut old = px.clone();
            for k in 0..frames {
                // --turn: the right button pressed after 1.2 s, the left one 2 s later (frames 40 ms apart)
                let presses = [(30, 1), (80, -1)];
                let last = presses.iter().rev().find(|p| turn && k >= p.0);
                let ms = k as u64 * if turn { 40 } else { 50 };
                let mut lit = screen::Arrows::default();
                if let Some(&(at, by)) = last {
                    if k == at {
                        screen::render_box(&mut old, boxes.view().expect("a box"), boxes.sprites(), lit, ms);
                        boxes.turn(by);
                    } else if (k - at) as u64 * 40 > screen::SLIDE_MS {
                        let mut n = 4; // about what the device loads per frame
                        boxes.load(pack.sprites.as_deref(), || {
                            n -= 1;
                            n >= 0
                        });
                    }
                    lit = screen::Arrows { left: by < 0 && k < at + 5, right: by > 0 && k < at + 5 };
                }
                match boxes.view() {
                    Some(v) => {
                        screen::render_box(&mut px, v, boxes.sprites(), lit, ms);
                        if let Some(&(at, by)) = last {
                            screen::slide(&mut px, &old, by > 0, (k - at) as u64 * 40);
                        }
                    }
                    None => screen::render_message(&mut px, "TamaPoke Link", &screen::wrap(
                        "Open TamaPoke Link on the DSi: your boxes show here. Link at 192.168.1.50:8642", 250)),
                }
                if boot {
                    // --boot: the tube warming up onto the box, the Wi-Fi joined after 3.5 s
                    // (the status is part of the picture, so it warms up with it)
                    let ms = k as u64 * 50;
                    if ms < 3500 {
                        screen::status_strip(&mut px, "Joining the Wi-Fi...", ms);
                    }
                    screen::crt_on(&mut px, ms);
                }
                if off {
                    // --off: the power button held, the tube switching off
                    screen::crt_off(&mut px, k as u64 * 50);
                }
                if let Some(f) = &crt {
                    f.apply(&mut px);
                }
                let mut out = format!("P6\n{} {}\n255\n", screen::W, screen::H).into_bytes();
                for p in &px {
                    let (r, g, b) = ((p >> 11) & 31, (p >> 5) & 63, p & 31);
                    out.extend([(r << 3 | r >> 2) as u8, (g << 2 | g >> 4) as u8, (b << 3 | b >> 2) as u8]);
                }
                std::fs::write(format!("{}-{k:03}.ppm", args[3]), out).expect("write frame");
            }
        }
        Some("serve") => {
            let data = PathBuf::from(arg(&args, "--data").expect("--data DIR"));
            let pack_dir = PathBuf::from(arg(&args, "--pack").expect("--pack DIR"));
            let port: u16 = arg(&args, "--port").map(|p| p.parse().expect("port")).unwrap_or(8642);
            std::fs::create_dir_all(&data).expect("data dir");
            let (wt, dt) = (token(&data, "watch-token"), token(&data, "ds-token"));
            let mut cfg = if arg(&args, "--wording").as_deref() == Some("device") { Config::device(&wt, &dt) } else { Config::mac(&wt, &dt) };
            if let Some(n) = arg(&args, "--sessions") {
                cfg.max_sessions = n.parse().expect("--sessions N");
            }
            let st = std::fs::read(data.join("state.json")).map(|b| State::load(&b)).unwrap_or_default();
            let (pack, notes) = Pack::open(&pack_dir);
            for n in notes {
                eprintln!("pack: {n}");
            }
            let fake_time = arg(&args, "--fake-time").map(|t| t.parse().expect("--fake-time"));
            let date = arg(&args, "--date").map(|d| {
                let v: Vec<i64> = d.split('-').map(|x| x.parse().expect("--date Y-M-D")).collect();
                (v[0] as i32, v[1] as u32, v[2] as u32)
            });
            let rng = arg(&args, "--seed").map(|s| PyRandom::seed(s.parse().expect("--seed N")));
            let env = HostEnv { data, fake_time, date, rng, uuids: 0 };
            let link = Arc::new(Mutex::new((Link::new(st, pack, cfg), env)));
            if let Ok(sock) = UdpSocket::bind(("0.0.0.0", port)) {
                std::thread::spawn(move || {
                    let mut buf = [0u8; 64];
                    while let Ok((n, from)) = sock.recv_from(&mut buf) {
                        if let Some(reply) = http::discovery_reply(&buf[..n], port) {
                            let _ = sock.send_to(&reply, from);
                        }
                    }
                });
            }
            let listener = TcpListener::bind(("0.0.0.0", port)).expect("port in use?");
            eprintln!("TamaPoke Link (core on the Mac) on port {port}");
            for stream in listener.incoming().flatten() {
                let link = link.clone();
                std::thread::spawn(move || {
                    let _ = serve_one(stream, link);
                });
            }
        }
        _ => {
            eprintln!("usage: tamapoke-link-host serve --data DIR --pack DIR [--port N] | pack-tables ROMDATA NATIONAL OUT");
            std::process::exit(2);
        }
    }
}
