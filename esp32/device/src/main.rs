//! TamaPoke Link on an ESP32-S3 (N16R8): the DSi app and the watch app trade
//! Pokémon through it with no computer on. The routes, the save handling and
//! the Pokémon logic are the core crate (tested on the Mac against
//! link/server.py); this is the hardware around it.
//!
//! Boot: mount flash, read settings, join the Wi-Fi (or open TamaPoke-Setup),
//! set the clock, load the pack and the state, then serve on port 8642.

mod audio;
mod clock;
mod keys;
mod lcd;
mod net;
mod setup;
mod store;

use anyhow::Result;
use clock::{Clock, DeviceEnv};
use esp_idf_svc::eventloop::EspSystemEventLoop;
use esp_idf_svc::hal::gpio::{PinDriver, Pull};
use esp_idf_svc::hal::peripherals::Peripherals;
use esp_idf_svc::mdns::EspMdns;
use esp_idf_svc::nvs::EspDefaultNvsPartition;
use esp_idf_svc::sntp::EspSntp;
use esp_idf_svc::sys;
use esp_idf_svc::wifi::{AccessPointConfiguration, AuthMethod, BlockingWifi, ClientConfiguration, Configuration, EspWifi};
use std::path::Path;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tamapoke_link_core::router::{Config, Link, Pack};
use tamapoke_link_core::screen::Boxes;
use tamapoke_link_core::state::State;

/// Hold BOOT this long to forget the Wi-Fi and go back to TamaPoke-Setup.
const RESET_HOLD: Duration = Duration::from_secs(10);
/// Give up joining the stored Wi-Fi after this long at boot, and open setup.
const JOIN_TIMEOUT: Duration = Duration::from_secs(60);

fn main() -> Result<()> {
    sys::link_patches();
    esp_idf_svc::log::EspLogger::initialize_default();
    log::info!("TamaPoke Link starting; {}", memory());

    store::mount(c"state", c"/state", true)?;
    let pack_mounted = store::mount(c"pack", c"/pack", false);

    let peripherals = Peripherals::take()?;
    let sysloop = EspSystemEventLoop::take()?;
    let nvs = EspDefaultNvsPartition::take()?;
    let mut settings = store::Settings::new(nvs.clone())?;
    let watch_token = settings.token(store::WATCH_TOKEN)?;
    let ds_token = settings.token(store::DS_TOKEN)?;
    let clock = Arc::new(Clock::new(settings.get_i64(store::TIME), settings.get_i64(store::TZ)));
    let wifi_creds = settings.get(store::SSID).filter(|s| !s.is_empty()).map(|s| (s, settings.get(store::PASS).unwrap_or_default()));

    let pins = peripherals.pins;
    let button = PinDriver::input(pins.gpio0, Pull::Up)?;
    // the round button on the keyboard: hold it to switch off, press it to switch on
    let power = PinDriver::input(pins.gpio7, Pull::Up)?;
    if unsafe { sys::esp_sleep_get_wakeup_cause() } == sys::esp_sleep_source_t_ESP_SLEEP_WAKEUP_EXT0 {
        log::info!("switched on with the power button");
    }

    // --- the link itself (first: the screen turns on onto the box it showed last)
    let pack_note = load_pack_note(&pack_mounted, &mut settings);
    let (mut pack, notes) = Pack::open(Path::new(store::PACK_DIR));
    for n in &notes {
        log::warn!("pack: {n}");
    }
    pack.drop_bad(&pack_note.1);
    let st = std::fs::read(Path::new(store::STATE_DIR).join("state.json")).map(|b| State::load(&b)).unwrap_or_default();
    let mut link = Link::new(st, pack, Config::device(&watch_token, &ds_token));
    let saved = lcd::load_saved();
    if let Some((v, _)) = &saved {
        // the boxes the screen had before the restart, until the DSi opens a save again
        link.shown = Some(v.clone());
        link.shown_version = 1;
    }

    let sprites = link.pack.sprites.clone();
    let mut boxes = saved.map(|(v, at)| Boxes::new(v, at)).unwrap_or_default();
    boxes.load(sprites.as_deref(), || true); // all there when the tube opens onto it

    // --- the screen and the sound: the tube warms up while the Wi-Fi joins
    let status: lcd::Status = Arc::new(Mutex::new(String::new()));
    let ready: Arc<OnceLock<Arc<net::Shared>>> = Arc::new(OnceLock::new());
    match lcd::Lcd::new(peripherals.spi2, pins.gpio12, pins.gpio11, pins.gpio10, pins.gpio9, pins.gpio14, pins.gpio13) {
        Ok(screen) => {
            let screen = lcd::run(screen, status.clone(), ready.clone(), boxes, sprites)?;
            // the two grey buttons: the box to the left, the box to the right
            keys::watch(PinDriver::input(pins.gpio15, Pull::Up)?, PinDriver::input(pins.gpio16, Pull::Up)?, screen)?;
        }
        Err(e) => log::warn!("no screen ({e}): the link works without it"),
    }
    if pack_mounted.is_ok() {
        audio::play_boot_sound(peripherals.i2s0, pins.gpio4, pins.gpio6, pins.gpio5);
    }
    let say = |s: &str| *status.lock().unwrap() = s.to_string();

    // --- Wi-Fi: the home network, or our own access point for setup
    let mut wifi = BlockingWifi::wrap(EspWifi::new(peripherals.modem, sysloop.clone(), Some(nvs))?, sysloop)?;
    let joined = match &wifi_creds {
        Some((ssid, pass)) => {
            say("Joining the Wi-Fi...");
            join(&mut wifi, ssid, pass)
        }
        None => false,
    };
    let ap_mode = !joined;
    let mut networks = vec![];
    if ap_mode {
        say("Opening the setup Wi-Fi...");
        networks = open_access_point(&mut wifi)?;
    }

    let setup = Arc::new(setup::Setup::new(ap_mode, settings, watch_token.clone(), ds_token.clone()));
    *setup.pack_note.lock().unwrap() = pack_note.0;
    *setup.networks.lock().unwrap() = networks;
    let shared = net::Shared::new(link, DeviceEnv { clock: clock.clone() }, setup.clone());

    net::serve(net::PORT, shared.clone())?;
    let _sntp;
    let _mdns;
    if ap_mode {
        net::serve(80, shared.clone())?;
        let ip = wifi.wifi().ap_netif().get_ip_info()?.ip;
        log::info!("No Wi-Fi set up: join the Wi-Fi \"{}\" with a phone and open http://{ip}/", setup::AP_SSID);
    } else {
        let ip = wifi.wifi().sta_netif().get_ip_info()?.ip.to_string();
        *setup.ip.lock().unwrap() = ip.clone();
        net::discovery(net::PORT)?;
        _mdns = mdns();
        _sntp = EspSntp::new_default().ok();
        // the tokens go to the serial console at every boot, as the spec asks
        log::info!("TamaPoke Link is at http://{ip}:{} (tamapoke.local)", net::PORT);
        log::info!("watch token: {watch_token}");
        log::info!("DSi token:   {ds_token}");
        log::info!("Reserve {ip} for this device in your router. Press BOOT once to open http://{ip}:{}/setup for 5 minutes.", net::PORT);
    }
    say(&if ap_mode { format!("Setup: join {}", setup::AP_SSID) } else { format!("Ready at {}", setup.ip.lock().unwrap()) });
    let _ = ready.set(shared.clone());
    log::info!("ready; {}", memory());

    // --- the main loop: power button, BOOT button, Wi-Fi watchdog, clock keeping
    let mut pressed_at: Option<Instant> = None;
    let mut power_at: Option<Instant> = None;
    let mut last_wifi_check = Instant::now();
    let mut last_time_save = Instant::now() - Duration::from_secs(3000);
    let mut was_synced = false;
    let mut lost_since: Option<Instant> = None;
    loop {
        std::thread::sleep(Duration::from_millis(50));
        if setup.restart.load(Ordering::Acquire) {
            std::thread::sleep(Duration::from_millis(1500)); // let the answer go out
            restart();
        }
        match (power.is_low(), power_at) {
            (true, None) => power_at = Some(Instant::now()),
            (true, Some(t)) if t.elapsed() >= POWER_HOLD => switch_off(&power, &shared, &setup, &clock),
            (false, Some(_)) => power_at = None,
            _ => {}
        }
        match (button.is_low(), pressed_at) {
            (true, None) => pressed_at = Some(Instant::now()),
            (true, Some(t)) if t.elapsed() >= RESET_HOLD => {
                log::warn!("BOOT held for 10 s: forgetting the Wi-Fi and opening {}", setup::AP_SSID);
                let mut st = setup.settings.lock().unwrap();
                let _ = st.remove(store::SSID);
                let _ = st.remove(store::PASS);
                drop(st);
                restart();
            }
            (false, Some(t)) => {
                pressed_at = None;
                if t.elapsed() >= Duration::from_millis(40) && !ap_mode {
                    setup.open_window();
                    let ip = setup.ip.lock().unwrap().clone();
                    log::info!("setup open for 5 minutes at http://{ip}:{}/setup", net::PORT);
                    log::info!("watch token: {watch_token}");
                    log::info!("DSi token:   {ds_token}");
                }
            }
            _ => {}
        }
        if ap_mode {
            continue;
        }
        // keep the clock for boots without internet (once an hour, and at the first sync)
        let synced = clock.synced();
        if synced && (!was_synced || last_time_save.elapsed() >= Duration::from_secs(3600)) {
            let _ = setup.settings.lock().unwrap().set_i64(store::TIME, clock.now() as i64);
            if !was_synced {
                let (y, m, d) = clock.today();
                log::info!("clock set from the internet: {y:04}-{m:02}-{d:02}");
            }
            last_time_save = Instant::now();
        }
        was_synced = synced;
        // rejoin when the router comes back
        if last_wifi_check.elapsed() >= Duration::from_secs(5) {
            last_wifi_check = Instant::now();
            if !wifi.is_connected().unwrap_or(false) {
                let since = *lost_since.get_or_insert_with(Instant::now);
                log::warn!("Wi-Fi lost for {} s; rejoining", since.elapsed().as_secs());
                let _ = wifi.wifi_mut().connect();
            } else if let Some(since) = lost_since.take() {
                log::info!("Wi-Fi back after {} s", since.elapsed().as_secs());
                if let Ok(info) = wifi.wifi().sta_netif().get_ip_info() {
                    let ip = info.ip.to_string();
                    if *setup.ip.lock().unwrap() != ip {
                        log::warn!("the address changed to {ip}: reserve one in the router, or run tools/esp32_config.py again");
                        *setup.ip.lock().unwrap() = ip;
                    }
                }
            }
        }
    }
}

/// Hold the power button this long to switch off.
const POWER_HOLD: Duration = Duration::from_secs(2);

/// Switch off: the screen goes out like a CRT, then the board sleeps (Wi-Fi,
/// screen, everything) until the power button is pressed again, which starts
/// it up afresh. USB still powers it: it's asleep, not unplugged.
fn switch_off(power: &PinDriver<'_, esp_idf_svc::hal::gpio::Input>, shared: &Arc<net::Shared>, setup: &setup::Setup, clock: &Clock) -> ! {
    log::info!("power button held: switching off");
    lcd::POWER_OFF.store(true, Ordering::Release);
    let t = Instant::now();
    while !lcd::DARK.load(Ordering::Acquire) && t.elapsed() < Duration::from_secs(2) {
        std::thread::sleep(Duration::from_millis(20));
    }
    // a held button would wake it again at once
    let t = Instant::now();
    while power.is_low() && t.elapsed() < Duration::from_secs(30) {
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(100));
    if clock.synced() {
        let _ = setup.settings.lock().unwrap().set_i64(store::TIME, clock.now() as i64);
    }
    // wait for any request being answered: the state is written under this lock
    let _link = shared.link.lock().unwrap_or_else(|p| p.into_inner());
    log::info!("asleep: press the power button to switch on");
    unsafe {
        sys::rtc_gpio_pullup_en(POWER_PIN);
        sys::rtc_gpio_pulldown_dis(POWER_PIN);
        sys::esp_sleep_enable_ext0_wakeup(POWER_PIN, 0);
        sys::esp_deep_sleep_start()
    }
}

const POWER_PIN: i32 = 7;

fn join(wifi: &mut BlockingWifi<EspWifi<'static>>, ssid: &str, pass: &str) -> bool {
    let conf = ClientConfiguration {
        ssid: match ssid.try_into() { Ok(s) => s, Err(_) => return false },
        password: match pass.try_into() { Ok(p) => p, Err(_) => return false },
        auth_method: if pass.is_empty() { AuthMethod::None } else { AuthMethod::WPA2Personal },
        ..Default::default()
    };
    if wifi.set_configuration(&Configuration::Client(conf)).is_err() || wifi.start().is_err() {
        return false;
    }
    log::info!("joining the Wi-Fi {ssid:?}");
    let started = Instant::now();
    while started.elapsed() < JOIN_TIMEOUT {
        if wifi.connect().is_ok() && wifi.wait_netif_up().is_ok() {
            return true;
        }
        log::warn!("couldn't join {ssid:?} yet; trying again");
        std::thread::sleep(Duration::from_secs(2));
    }
    log::error!("couldn't join {ssid:?} for a minute: opening {} to change it", setup::AP_SSID);
    let _ = wifi.stop();
    false
}

/// Open TamaPoke-Setup (with a scan first, for the form's suggestions).
fn open_access_point(wifi: &mut BlockingWifi<EspWifi<'static>>) -> Result<Vec<String>> {
    let mut seen = vec![];
    if wifi.set_configuration(&Configuration::Client(ClientConfiguration::default())).is_ok() && wifi.start().is_ok() {
        if let Ok(aps) = wifi.scan() {
            for ap in aps {
                let s = ap.ssid.to_string();
                if !s.is_empty() && !seen.contains(&s) {
                    seen.push(s);
                }
            }
        }
        let _ = wifi.stop();
    }
    let ap = AccessPointConfiguration {
        ssid: setup::AP_SSID.try_into().unwrap(),
        auth_method: AuthMethod::None,
        channel: 6,
        max_connections: 4,
        ..Default::default()
    };
    wifi.set_configuration(&Configuration::AccessPoint(ap))?;
    wifi.start()?;
    wifi.wait_netif_up()?;
    Ok(seen)
}

fn mdns() -> Option<EspMdns> {
    let mut m = EspMdns::take().ok()?;
    m.set_hostname("tamapoke").ok()?;
    m.set_instance_name("TamaPoke Link").ok()?;
    let _ = m.add_service(None, "_http", "_tcp", net::PORT, &[("path", "/setup")]);
    Some(m)
}

/// Check the pack against its manifest (in full once per new pack; sizes at
/// every boot). Gives the line for the setup page and the damaged files.
fn load_pack_note(mounted: &Result<()>, settings: &mut store::Settings) -> (String, Vec<String>) {
    if let Err(e) = mounted {
        log::error!("no data pack ({e}): flash it with tools/esp32_pack.py --flash");
        return ("none: flash it with tools/esp32_pack.py --flash".into(), vec![]);
    }
    let dir = Path::new(store::PACK_DIR);
    let (mut bad, built) = Pack::verify(dir, false);
    let built = built.unwrap_or_default();
    if bad.is_empty() && settings.get(store::PACK_OK).as_deref() != Some(built.as_str()) {
        let t = Instant::now();
        log::info!("checking the new data pack...");
        bad = Pack::verify(dir, true).0;
        log::info!("checked in {} ms", t.elapsed().as_millis());
        if bad.is_empty() {
            let _ = settings.set(store::PACK_OK, &built);
        }
    }
    let used = store::usage(c"pack").map(|(u, t)| format!(", {:.1} of {:.1} MB", u as f64 / 1e6, t as f64 / 1e6)).unwrap_or_default();
    if bad.is_empty() {
        log::info!("data pack built {built}: ok{used}");
        (format!("built {}{used}", built.trim_matches('"')), bad)
    } else {
        for b in &bad {
            log::error!("data pack: {b}");
        }
        (format!("damaged ({}): flash it again with tools/esp32_pack.py --flash", bad.join("; ")), bad)
    }
}

/// Free memory, for the log and the setup page.
pub fn memory() -> String {
    // SAFETY: read-only heap statistics.
    let (int_free, ps_free, ps_low, ps_total) = unsafe {
        (
            sys::heap_caps_get_free_size(sys::MALLOC_CAP_INTERNAL),
            sys::heap_caps_get_free_size(sys::MALLOC_CAP_SPIRAM),
            sys::heap_caps_get_minimum_free_size(sys::MALLOC_CAP_SPIRAM),
            sys::heap_caps_get_total_size(sys::MALLOC_CAP_SPIRAM),
        )
    };
    format!(
        "internal RAM {} KB free, PSRAM {} KB free of {} KB (peak use {} KB)",
        int_free / 1024,
        ps_free / 1024,
        ps_total / 1024,
        (ps_total - ps_low) / 1024
    )
}

fn restart() -> ! {
    // SAFETY: never returns.
    unsafe { sys::esp_restart() };
    #[allow(unreachable_code)]
    loop {}
}
