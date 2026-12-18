//! The boot sound: the game's PC turning on, read from your own ROM by
//! tools/esp32_pack.py into the pack as boot.pcm (16-bit mono, 22,050 Hz),
//! played through a MAX98357A I2S amplifier into a small speaker.
//!
//! Wiring (amplifier -> ESP32-S3):
//!   VIN -> 5V, GND -> GND, BCLK -> GPIO4, LRC -> GPIO5, DIN -> GPIO6
//!   (GAIN and SD left unconnected: 9 dB, both channels mixed)
//!   speaker + and - -> the amplifier's + and - (not to ground)

use esp_idf_svc::hal::delay::BLOCK;
use esp_idf_svc::hal::gpio::{InputPin, OutputPin};
use esp_idf_svc::hal::i2s::{config, I2s, I2sDriver};
use std::path::Path;

pub const RATE: u32 = 22_050;
/// Out of 256: the small speaker is loud enough at about half.
const VOLUME: i32 = 140;

/// Play the boot sound once, in a thread of its own, if the pack has it and
/// the amplifier answers. Without either the link boots in silence.
pub fn play_boot_sound(
    i2s: impl I2s + 'static,
    bclk: impl InputPin + OutputPin + 'static,
    dout: impl OutputPin + 'static,
    ws: impl InputPin + OutputPin + 'static,
) {
    let path = Path::new(crate::store::PACK_DIR).join("boot.pcm");
    let Ok(raw) = std::fs::read(&path) else {
        log::info!("no boot sound in the pack (build it with the ROM at hand to have one)");
        return;
    };
    let spawned = std::thread::Builder::new().name("sound".into()).stack_size(6 * 1024).spawn(move || {
        let cfg = config::StdConfig::new(
            config::Config::default(),
            config::StdClkConfig::from_sample_rate_hz(RATE),
            config::StdSlotConfig::philips_slot_default(config::DataBitWidth::Bits16, config::SlotMode::Mono),
            config::StdGpioConfig::default(),
        );
        let mut tx = match I2sDriver::new_std_tx(i2s, &cfg, bclk, dout, None::<esp_idf_svc::hal::gpio::AnyIOPin>, ws) {
            Ok(tx) => tx,
            Err(e) => return log::warn!("no sound ({e})"),
        };
        if let Err(e) = tx.tx_enable() {
            return log::warn!("no sound ({e})");
        }
        // at the chosen volume, then a little silence so the amplifier doesn't pop
        let mut buf: Vec<u8> = Vec::with_capacity(raw.len() + 4096);
        for s in raw.chunks_exact(2) {
            let v = (i16::from_le_bytes([s[0], s[1]]) as i32 * VOLUME / 256) as i16;
            buf.extend_from_slice(&v.to_le_bytes());
        }
        buf.extend(std::iter::repeat(0).take(4096));
        if let Err(e) = tx.write_all(&buf, BLOCK) {
            log::warn!("sound: {e}");
        }
        std::thread::sleep(std::time::Duration::from_millis(300));
        let _ = tx.tx_disable();
    });
    if let Err(e) = spawned {
        log::warn!("no sound ({e})");
    }
}
