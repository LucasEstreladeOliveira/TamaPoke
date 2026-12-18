//! First-time setup and the token page.
//!
//! With no Wi-Fi stored (first boot, or after holding BOOT for 10 s) the device
//! opens the access point TamaPoke-Setup; its page at http://192.168.71.1/
//! takes the network name and password. On the home Wi-Fi, a short press of
//! BOOT opens /setup and /setup.json (read by tools/esp32_config.py) for 5
//! minutes: they show the tokens, so they're closed the rest of the time.

use crate::net::{page, Shared, PORT};
use crate::store::{self, Settings};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tamapoke_link_core::http::Incoming;
use tamapoke_link_core::router::{parse_qs, Response};

pub const AP_SSID: &str = "TamaPoke-Setup";
const WINDOW: Duration = Duration::from_secs(5 * 60);

pub struct Setup {
    /// The access point is up (no home Wi-Fi yet): setup is always open.
    pub ap_mode: bool,
    pub settings: Mutex<Settings>,
    pub watch_token: String,
    pub ds_token: String,
    /// The device's address on the home Wi-Fi ("" in access-point mode).
    pub ip: Mutex<String>,
    /// Networks seen at boot, for the form's suggestions.
    pub networks: Mutex<Vec<String>>,
    pub pack_note: Mutex<String>,
    boot: Instant,
    /// Seconds after boot until which setup is open (no 64-bit atomics on the S3).
    open_until_s: AtomicU32,
    pub restart: AtomicBool,
}

impl Setup {
    pub fn new(ap_mode: bool, settings: Settings, watch_token: String, ds_token: String) -> Setup {
        Setup {
            ap_mode,
            settings: Mutex::new(settings),
            watch_token,
            ds_token,
            ip: Mutex::new(String::new()),
            networks: Mutex::new(vec![]),
            pack_note: Mutex::new(String::new()),
            boot: Instant::now(),
            open_until_s: AtomicU32::new(0),
            restart: AtomicBool::new(false),
        }
    }

    /// A short press of BOOT.
    pub fn open_window(&self) {
        let until = (self.boot.elapsed() + WINDOW).as_secs() as u32;
        self.open_until_s.store(until, Ordering::Release);
    }

    pub fn is_open(&self) -> bool {
        self.ap_mode || (self.boot.elapsed().as_secs() as u32) < self.open_until_s.load(Ordering::Acquire)
    }

    fn minutes_left(&self) -> u32 {
        let left = self.open_until_s.load(Ordering::Acquire).saturating_sub(self.boot.elapsed().as_secs() as u32);
        left.div_ceil(60)
    }
}

pub fn handles(path: &str) -> bool {
    matches!(path, "/" | "/setup" | "/setup.json" | "/generate_204" | "/hotspot-detect.html")
}

pub fn route(inc: &Incoming, path: &str, shared: &Shared) -> Response {
    let s = &shared.setup;
    match (inc.method.as_str(), path) {
        ("GET", "/setup.json") => {
            if !s.is_open() {
                return closed_json();
            }
            let ip = s.ip.lock().unwrap().clone();
            let v = serde_json::json!({"ip": if ip.is_empty() { None } else { Some(ip) }, "port": PORT,
                                       "host": "tamapoke.local", "watchToken": s.watch_token, "dsToken": s.ds_token});
            page(200, "application/json; charset=utf-8", v.to_string())
        }
        ("POST", "/setup") => {
            if !s.is_open() {
                return page(403, "text/html; charset=utf-8", html("Setup is closed", "<p>Press the BOOT button once, then reload this page within 5 minutes.</p>"));
            }
            let form = parse_qs(&String::from_utf8_lossy(&inc.body));
            let get = |k: &str| form.get(k).and_then(|v| v.as_str()).unwrap_or("").to_string();
            let (ssid, pass) = (get("ssid"), get("pass"));
            if ssid.is_empty() || ssid.len() > 32 || pass.len() > 64 || (!pass.is_empty() && pass.len() < 8) {
                return page(400, "text/html; charset=utf-8", html("Check the Wi-Fi details",
                    "<p>The network name takes 1 to 32 characters, the password 8 to 64 (or none for an open network).</p><p><a href=\"/setup\">Back</a></p>"));
            }
            let saved = {
                let mut st = s.settings.lock().unwrap();
                let tz = get("tz").parse::<i64>().ok().filter(|m| m.abs() <= 14 * 60);
                st.set(store::SSID, &ssid).and_then(|_| st.set(store::PASS, &pass))
                    .and_then(|_| tz.map_or(Ok(()), |m| st.set_i64(store::TZ, m)))
            };
            if let Err(e) = saved {
                return page(500, "text/html; charset=utf-8", html("Couldn't save", &format!("<p>{}</p>", esc(&e.to_string()))));
            }
            log::info!("setup: Wi-Fi set to {ssid:?}; restarting");
            s.restart.store(true, Ordering::Release);
            page(200, "text/html; charset=utf-8", html("Saved", &format!(
                "<p>TamaPoke Link restarts now and joins <b>{}</b>.</p><p>Join that network again with this phone, \
                 then find the link at <b>http://tamapoke.local:{PORT}/setup</b> (press BOOT once first) for its \
                 address and tokens. If it can't join, it comes back as {AP_SSID} after a minute.</p>", esc(&ssid))))
        }
        ("GET", "/") if !s.ap_mode => page(404, "application/json; charset=utf-8", r#"{"error": "not found"}"#),
        ("GET", _) => page(200, "text/html; charset=utf-8", setup_page(shared)),
        _ => page(405, "application/json; charset=utf-8", r#"{"error": "use GET"}"#),
    }
}

fn closed_json() -> Response {
    page(403, "application/json; charset=utf-8", r#"{"error": "Setup is closed: press the BOOT button once, then try again within 5 minutes."}"#)
}

fn setup_page(shared: &Shared) -> String {
    let s = &shared.setup;
    let ip = s.ip.lock().unwrap().clone();
    let (clock_ok, today) = {
        let g = shared.link.lock().unwrap_or_else(|p| p.into_inner());
        (g.1.clock.synced(), g.1.clock.today())
    };
    let mut body = String::new();
    body += &format!("<table><tr><th>Address</th><td>{}</td></tr>", if s.ap_mode { "not on your Wi-Fi yet".into() } else { format!("{ip} (tamapoke.local), port {PORT}") });
    body += &format!("<tr><th>Date</th><td>{:04}-{:02}-{:02} {}</td></tr>", today.0, today.1, today.2,
                     if clock_ok { "(from the internet)" } else { "(no internet time: the last date it knew)" });
    body += &format!("<tr><th>Data pack</th><td>{}</td></tr>", esc(&s.pack_note.lock().unwrap()));
    body += &format!("<tr><th>Memory</th><td>{}</td></tr></table>", esc(&crate::memory()));
    if !s.is_open() {
        body += "<p>Press the BOOT button once to show the tokens and the Wi-Fi form here for 5 minutes.</p>";
        return html("TamaPoke Link", &body);
    }
    if !s.ap_mode {
        body += &format!("<p class=note>Open for {} more minute(s).</p>", s.minutes_left());
        body += &format!("<h2>Tokens</h2><table><tr><th>Watch</th><td><code>{}</code></td></tr><tr><th>DSi</th><td><code>{}</code></td></tr></table>",
                         esc(&s.watch_token), esc(&s.ds_token));
        body += &format!("<p>On the Mac: <code>python3 tools/esp32_config.py --device {ip}</code> writes both apps' settings.</p>");
        body += "<p>Reserve this address for the link in your router: the DSi app is set up with it.</p>";
    }
    let current = s.settings.lock().unwrap().get(store::SSID).unwrap_or_default();
    let options: String = s.networks.lock().unwrap().iter().map(|n| format!("<option value=\"{}\">", esc(n))).collect();
    body += &format!(
        "<h2>Wi-Fi</h2><form method=post action=/setup>\
         <label>Network (2.4 GHz, the one the DSi joins)<input name=ssid list=nets required maxlength=32 value=\"{}\"></label>\
         <datalist id=nets>{options}</datalist>\
         <label>Password<input name=pass type=password maxlength=64></label>\
         <input type=hidden name=tz id=tz>\
         <button>Save and restart</button></form>\
         <script>document.getElementById('tz').value=-new Date().getTimezoneOffset()</script>",
        esc(&current)
    );
    html("TamaPoke Link setup", &body)
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

fn html(title: &str, body: &str) -> String {
    format!(
        "<!doctype html><html><head><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1\">\
         <title>{t}</title><style>body{{font:16px system-ui,sans-serif;max-width:34em;margin:1.5em auto;padding:0 1em;color:#111}}\
         h1{{font-size:1.4em}}h2{{font-size:1.1em;margin-top:1.6em}}th{{text-align:left;padding-right:1em;vertical-align:top}}\
         td,th{{padding:.25em 0}}code{{background:#eee;padding:.1em .3em;word-break:break-all}}label{{display:block;margin:.8em 0}}\
         input{{display:block;width:100%;font:inherit;padding:.4em;margin-top:.2em;box-sizing:border-box}}\
         button{{font:inherit;padding:.5em 1em;margin-top:.5em}}.note{{color:#555}}</style></head>\
         <body><h1>{t}</h1>{body}</body></html>",
        t = esc(title)
    )
}
