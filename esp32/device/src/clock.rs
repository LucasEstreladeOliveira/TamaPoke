//! Time and randomness for the core: SNTP when the Wi-Fi has internet, else
//! the last time the device knew (kept in NVS) plus the time since boot.
//! Random numbers come from the hardware generator.

use std::sync::atomic::{AtomicI32, AtomicU32, Ordering};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use tamapoke_link_core::env::Env;

/// Anything before this is the chip's clock not set yet (2025-01-01).
const SANE: f64 = 1_735_689_600.0;
/// When the firmware was built: the fallback of last resort.
const BUILT: i64 = match i64::from_str_radix(env!("TP_BUILD_TIME"), 10) {
    Ok(t) => t,
    Err(_) => 0,
};

pub struct Clock {
    boot: Instant,
    /// Unix seconds at `boot`, from NVS, when SNTP hasn't answered (u32: the
    /// S3 has no 64-bit atomics, and u32 lasts until 2106).
    fallback: AtomicU32,
    /// Minutes east of UTC for "today" (the setup page takes the phone's).
    tz_min: AtomicI32,
}

impl Clock {
    pub fn new(stored: Option<i64>, tz_min: Option<i64>) -> Clock {
        Clock {
            boot: Instant::now(),
            fallback: AtomicU32::new(stored.unwrap_or(0).max(BUILT).clamp(0, u32::MAX as i64) as u32),
            tz_min: AtomicI32::new(tz_min.unwrap_or(0) as i32),
        }
    }

    pub fn synced(&self) -> bool {
        system_now() > SANE
    }

    pub fn now(&self) -> f64 {
        let t = system_now();
        if t > SANE {
            t
        } else {
            self.fallback.load(Ordering::Relaxed) as f64 + self.boot.elapsed().as_secs_f64()
        }
    }

    pub fn today(&self) -> (i32, u32, u32) {
        let local = self.now() as i64 + self.tz_min.load(Ordering::Relaxed) as i64 * 60;
        civil_from_days(local.div_euclid(86_400))
    }
}

fn system_now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0)
}

/// Days since 1970-01-01 to (year, month, day) (Howard Hinnant's algorithm).
pub fn civil_from_days(z: i64) -> (i32, u32, u32) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let y = (yoe + era * 400 + (m <= 2) as i64) as i32;
    (y, m, d)
}

pub fn random_u32() -> u32 {
    // SAFETY: no arguments; true random while the radio is on.
    unsafe { esp_idf_svc::sys::esp_random() }
}

/// The core's view of the device.
pub struct DeviceEnv {
    pub clock: std::sync::Arc<Clock>,
}

impl Env for DeviceEnv {
    fn now(&mut self) -> f64 {
        self.clock.now()
    }
    fn today(&mut self) -> (i32, u32, u32) {
        self.clock.today()
    }
    fn getrandbits(&mut self, k: u32) -> u32 {
        if k == 0 { 0 } else { random_u32() >> (32 - k.min(32)) }
    }
    fn uuid4(&mut self) -> [u8; 16] {
        let mut b = [0u8; 16];
        for c in b.chunks_mut(4) {
            c.copy_from_slice(&random_u32().to_le_bytes());
        }
        b[6] = (b[6] & 0x0f) | 0x40;
        b[8] = (b[8] & 0x3f) | 0x80;
        b
    }
    fn save_state(&mut self, json: &[u8]) -> std::io::Result<()> {
        crate::store::write_atomic(&std::path::Path::new(crate::store::STATE_DIR).join("state.json"), json)
    }
    fn log(&mut self, line: &str) {
        log::info!("DSi {line}");
    }
}
