//! Flash: two LittleFS partitions (state, pack) and NVS for settings.

use anyhow::{bail, Result};
use esp_idf_svc::nvs::{EspDefaultNvsPartition, EspNvs, NvsDefault};
use esp_idf_svc::sys;
use std::ffi::CStr;
use std::path::Path;

pub const STATE_DIR: &str = "/state";
pub const PACK_DIR: &str = "/pack";

/// Mount a LittleFS partition at `base`. The state partition is formatted
/// the first time; the pack partition never is (it comes from the Mac).
pub fn mount(label: &CStr, base: &CStr, format_if_needed: bool) -> Result<()> {
    // SAFETY: the config struct is plain data; both strings are 'static.
    let err = unsafe {
        let mut conf: sys::littlefs::esp_vfs_littlefs_conf_t = core::mem::zeroed();
        conf.base_path = base.as_ptr();
        conf.partition_label = label.as_ptr();
        conf.set_format_if_mount_failed(format_if_needed as u8);
        sys::littlefs::esp_vfs_littlefs_register(&conf)
    };
    if err != 0 {
        bail!("mounting {label:?} failed (error {err})");
    }
    Ok(())
}

/// (used, total) bytes of a mounted LittleFS partition.
pub fn usage(label: &CStr) -> Option<(usize, usize)> {
    let (mut total, mut used) = (0usize, 0usize);
    // SAFETY: plain out-parameters.
    let err = unsafe { sys::littlefs::esp_littlefs_info(label.as_ptr(), &mut total, &mut used) };
    (err == 0).then_some((used, total))
}

/// Write a file so a power cut leaves either the old or the new one:
/// LittleFS renames atomically.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    let tmp = path.with_extension("tmp");
    {
        let mut f = std::fs::File::create(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
    }
    std::fs::rename(&tmp, path)
}

/// Settings in NVS: Wi-Fi, the two tokens, the clock fallback, the time zone,
/// and which pack was last checked in full.
pub struct Settings {
    nvs: EspNvs<NvsDefault>,
}

pub const SSID: &str = "ssid";
pub const PASS: &str = "pass";
pub const WATCH_TOKEN: &str = "watch_tok";
pub const DS_TOKEN: &str = "ds_tok";
pub const TIME: &str = "time";
pub const TZ: &str = "tz_min";
pub const PACK_OK: &str = "pack_ok";

impl Settings {
    pub fn new(part: EspDefaultNvsPartition) -> Result<Settings> {
        Ok(Settings { nvs: EspNvs::new(part, "tamapoke", true)? })
    }

    pub fn get(&self, key: &str) -> Option<String> {
        let mut buf = [0u8; 256];
        self.nvs.get_str(key, &mut buf).ok().flatten().map(str::to_string)
    }

    pub fn set(&mut self, key: &str, value: &str) -> Result<()> {
        self.nvs.set_str(key, value)?;
        Ok(())
    }

    pub fn remove(&mut self, key: &str) -> Result<()> {
        self.nvs.remove(key)?;
        Ok(())
    }

    pub fn get_i64(&self, key: &str) -> Option<i64> {
        self.nvs.get_i64(key).ok().flatten()
    }

    pub fn set_i64(&mut self, key: &str, value: i64) -> Result<()> {
        self.nvs.set_i64(key, value)?;
        Ok(())
    }

    /// The token stored under `key`, made the first time like Python's
    /// `secrets.token_urlsafe(18)` from the hardware random source.
    pub fn token(&mut self, key: &str) -> Result<String> {
        if let Some(t) = self.get(key).filter(|t| !t.is_empty()) {
            return Ok(t);
        }
        const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let mut b = [0u8; 18];
        // SAFETY: fills the buffer; Wi-Fi or the bootloader's entropy source is on by now.
        unsafe { sys::esp_fill_random(b.as_mut_ptr().cast(), b.len()) };
        let t: String = b
            .chunks(3)
            .flat_map(|c| {
                let n = (c[0] as u32) << 16 | (c[1] as u32) << 8 | c[2] as u32;
                (0..4).rev().map(move |k| A[((n >> (6 * k)) & 63) as usize] as char)
            })
            .collect();
        self.set(key, &t)?;
        Ok(t)
    }
}
