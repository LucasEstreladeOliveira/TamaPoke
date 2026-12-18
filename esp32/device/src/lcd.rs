//! The PC's screen, showing the first box of the save the DSi last opened,
//! drawn by the core (tamapoke_link_core::screen). Either display is 320 x 240:
//!
//! - 2-inch (the default): an IPS SPI display with an ST7789, as on
//!   Waveshare's "2inch LCD Module".
//! - 3.2-inch (`--features screen-3in`, for the bigger case): a TN SPI display
//!   with an ILI9341, as on LCD wiki's MSP3217 / MSP3218.
//!
//! Wiring (display -> ESP32-S3), the same for both:
//!   VCC -> 3V3, GND -> GND, DIN/SDI(MOSI) -> GPIO11, CLK/SCK -> GPIO12,
//!   CS -> GPIO10, DC -> GPIO9, RST/RESET -> GPIO14, BL/LED -> GPIO13
//!   (the 3.2-inch's SDO(MISO) and T_* touch pins stay unconnected)

use crate::net::Shared;
use crate::store;
use esp_idf_svc::hal::gpio::{AnyIOPin, Output, OutputPin, PinDriver};
use esp_idf_svc::hal::spi::{config, Dma, SpiAnyPins, SpiDeviceDriver, SpiDriver};
use esp_idf_svc::hal::units::Hertz;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tamapoke_link_core::screen::{self, BoxView, Sprite, H, W};

/// 40 MHz works over short jumper wires; lower it if the picture is noisy.
const SPI_HZ: u32 = 40_000_000;
/// Memory access control: landscape. 0x70 for the connector on the right
/// (seen from the front), 0xB0 to turn the picture round if it's upside down.
#[cfg(not(feature = "screen-3in"))]
const MADCTL: u8 = 0x70;
/// The ILI9341's: landscape, its pins on the right (seen from the front), the
/// panel's colours in BGR order; 0xE8 turns the picture round.
#[cfg(feature = "screen-3in")]
const MADCTL: u8 = 0x28;
/// About 12 frames a second: smooth enough for the idle animations.
const FRAME: Duration = Duration::from_millis(80);
/// The boot animation runs at about 25 frames a second.
const BOOT_FRAME: Duration = Duration::from_millis(40);

pub struct Lcd<'d> {
    spi: SpiDeviceDriver<'d, SpiDriver<'d>>,
    dc: PinDriver<'d, Output>,
    _bl: PinDriver<'d, Output>,
    bytes: Vec<u8>,
}

/// Set by the power button: the screen switches off like a CRT, then goes dark.
pub static POWER_OFF: AtomicBool = AtomicBool::new(false);
/// Set once the screen is dark and its backlight held off for the deep sleep.
pub static DARK: AtomicBool = AtomicBool::new(false);

impl<'d> Lcd<'d> {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        spi: impl SpiAnyPins + 'd,
        sclk: impl OutputPin + 'd,
        mosi: impl OutputPin + 'd,
        cs: impl OutputPin + 'd,
        dc: impl OutputPin + 'd,
        rst: impl OutputPin + 'd,
        bl: impl OutputPin + 'd,
    ) -> anyhow::Result<Lcd<'d>> {
        let driver = SpiDriver::new(spi, sclk, mosi, None::<AnyIOPin>, &config::DriverConfig::new().dma(Dma::Auto(4096)))?;
        let spi = SpiDeviceDriver::new(driver, Some(cs), &config::Config::new().baudrate(Hertz(SPI_HZ)))?;
        let mut rst = PinDriver::output(rst)?;
        let mut bl = PinDriver::output(bl)?;
        // after a deep sleep the backlight pin is still held low: let it go
        unsafe {
            esp_idf_svc::sys::gpio_hold_dis(bl.pin() as i32);
        }
        bl.set_low()?;
        // hardware reset
        rst.set_high()?;
        std::thread::sleep(Duration::from_millis(10));
        rst.set_low()?;
        std::thread::sleep(Duration::from_millis(20));
        rst.set_high()?;
        std::thread::sleep(Duration::from_millis(120));
        let mut lcd = Lcd { spi, dc: PinDriver::output(dc)?, _bl: bl, bytes: vec![0; W * H * 2] };
        lcd.init()?;
        lcd.cmd(0x2A, &[0, 0, ((W - 1) >> 8) as u8, (W - 1) as u8])?;
        lcd.cmd(0x2B, &[0, 0, ((H - 1) >> 8) as u8, (H - 1) as u8])?;
        lcd.cmd(0x29, &[])?; // display on
        lcd._bl.set_high()?;
        drop(rst); // stays high
        Ok(lcd)
    }

    /// The ST7789's start-up: out of sleep, landscape, 16 bits a pixel.
    #[cfg(not(feature = "screen-3in"))]
    fn init(&mut self) -> anyhow::Result<()> {
        self.cmd(0x11, &[])?; // sleep out
        std::thread::sleep(Duration::from_millis(120));
        self.cmd(0x36, &[MADCTL])?;
        self.cmd(0x3A, &[0x05])?; // 16 bits a pixel
        self.cmd(0x21, &[])?; // IPS panels want inversion on
        self.cmd(0x13, &[])?; // normal display
        Ok(())
    }

    /// The ILI9341's start-up: its power, voltage and gamma settings (the
    /// usual ones for these panels), landscape, 16 bits a pixel, out of sleep.
    #[cfg(feature = "screen-3in")]
    fn init(&mut self) -> anyhow::Result<()> {
        const SEQ: &[(u8, &[u8])] = &[
            (0xEF, &[0x03, 0x80, 0x02]),
            (0xCF, &[0x00, 0xC1, 0x30]),             // power control B
            (0xED, &[0x64, 0x03, 0x12, 0x81]),       // power on sequence
            (0xE8, &[0x85, 0x00, 0x78]),             // driver timing A
            (0xCB, &[0x39, 0x2C, 0x00, 0x34, 0x02]), // power control A
            (0xF7, &[0x20]),                         // pump ratio
            (0xEA, &[0x00, 0x00]),                   // driver timing B
            (0xC0, &[0x23]),                         // power control 1
            (0xC1, &[0x10]),                         // power control 2
            (0xC5, &[0x3E, 0x28]),                   // VCOM 1
            (0xC7, &[0x86]),                         // VCOM 2
            (0x36, &[MADCTL]),
            (0x37, &[0x00]),                         // no vertical scroll
            (0x3A, &[0x55]),                         // 16 bits a pixel
            (0xB1, &[0x00, 0x18]),                   // frame rate: 79 Hz
            (0xB6, &[0x08, 0x82, 0x27]),             // display function
            (0xF2, &[0x00]),                         // 3-gamma off
            (0x26, &[0x01]),                         // gamma curve 1
            (0xE0, &[0x0F, 0x31, 0x2B, 0x0C, 0x0E, 0x08, 0x4E, 0xF1, 0x37, 0x07, 0x10, 0x03, 0x0E, 0x09, 0x00]),
            (0xE1, &[0x00, 0x0E, 0x14, 0x03, 0x11, 0x07, 0x31, 0xC1, 0x48, 0x08, 0x0F, 0x0C, 0x31, 0x36, 0x0F]),
        ];
        for (c, data) in SEQ {
            self.cmd(*c, data)?;
        }
        self.cmd(0x11, &[])?; // sleep out
        std::thread::sleep(Duration::from_millis(120));
        Ok(())
    }

    fn cmd(&mut self, c: u8, data: &[u8]) -> anyhow::Result<()> {
        self.dc.set_low()?;
        self.spi.write(&[c])?;
        if !data.is_empty() {
            self.dc.set_high()?;
            self.spi.write(data)?;
        }
        Ok(())
    }

    /// Display off and asleep, backlight off and held off through a deep sleep.
    pub fn off(&mut self) -> anyhow::Result<()> {
        self.cmd(0x28, &[])?; // display off
        self.cmd(0x10, &[])?; // sleep in
        self._bl.set_low()?;
        unsafe {
            esp_idf_svc::sys::gpio_hold_en(self._bl.pin() as i32);
            esp_idf_svc::sys::gpio_deep_sleep_hold_en();
        }
        Ok(())
    }

    /// Send a whole frame (RGB565, row by row).
    pub fn draw(&mut self, px: &[u16]) -> anyhow::Result<()> {
        for (b, p) in self.bytes.chunks_exact_mut(2).zip(px) {
            b.copy_from_slice(&p.to_be_bytes());
        }
        self.dc.set_low()?;
        self.spi.write(&[0x2C])?; // memory write, from the top left
        self.dc.set_high()?;
        self.spi.write(&self.bytes)?; // one transaction: CS stays low throughout
        Ok(())
    }
}

/// What the screen showed last, so it's back after a restart.
fn saved_path() -> std::path::PathBuf {
    Path::new(store::STATE_DIR).join("box.json")
}

pub fn load_saved() -> Option<BoxView> {
    serde_json::from_slice(&std::fs::read(saved_path()).ok()?).ok()
}

/// What the boot animation says underneath, until the link is ready.
pub type Status = Arc<Mutex<String>>;

/// Keep the screen up to date, in a thread of its own. It turns on like an
/// old CRT set onto `boot_view` (the box it showed before the restart) while
/// the Wi-Fi joins, with `status` along the bottom; then it shows the box of
/// the save the DSi opens. `shared` is filled in once the link is up.
pub fn run(
    mut lcd: Lcd<'static>,
    status: Status,
    shared: Arc<OnceLock<Arc<Shared>>>,
    boot_view: Option<(BoxView, Vec<Option<Sprite>>)>,
) -> anyhow::Result<()> {
    std::thread::Builder::new().name("screen".into()).stack_size(12 * 1024).spawn(move || {
        let mut px = vec![0u16; W * H];
        let mut version = u32::MAX;
        let (mut view, mut sprites) = match boot_view {
            Some((v, s)) => (Some(v), s),
            None => (None, vec![]),
        };
        let start = Instant::now();
        let crt = screen::CrtFilter::new();
        let mut off_at: Option<Instant> = None;
        loop {
            let t = Instant::now();
            let ms = start.elapsed().as_millis() as u64;
            let link = shared.get();
            if let Some(shared) = link {
                let g = shared.link.lock().unwrap_or_else(|p| p.into_inner());
                if g.0.shown_version != version {
                    version = g.0.shown_version;
                    let next = g.0.shown.clone();
                    if next.is_some() || view.is_none() {
                        sprites = next.as_ref().map(|v| screen::load_sprites(g.0.pack.sprites.as_ref(), v)).unwrap_or_default();
                        view = next;
                        if let Some(v) = &view {
                            if let Ok(json) = serde_json::to_vec(v) {
                                let _ = store::write_atomic(&saved_path(), &json);
                            }
                        }
                    }
                }
            }
            match &view {
                Some(v) => screen::render_box(&mut px, v, &sprites, ms),
                None => {
                    let msg = match link {
                        None => String::new(),
                        Some(s) if s.setup.ap_mode => {
                            format!("Set up the Wi-Fi: join {} with a phone and open http://192.168.71.1/", crate::setup::AP_SSID)
                        }
                        Some(s) => format!(
                            "Open TamaPoke Link on the DSi: the first box of your save shows here. Link at {}:{}",
                            s.setup.ip.lock().unwrap(),
                            crate::net::PORT
                        ),
                    };
                    screen::render_message(&mut px, "TamaPoke Link", &screen::wrap(&msg, 250));
                }
            }
            // what it's doing, until the link is up and a little after
            let say = status.lock().unwrap().clone();
            if link.is_none() || ms < screen::BOOT_MS + 2500 {
                screen::status_strip(&mut px, &say, ms);
            }
            screen::crt_on(&mut px, ms);
            if POWER_OFF.load(Ordering::Acquire) {
                let since = off_at.get_or_insert_with(Instant::now).elapsed().as_millis() as u64;
                if since >= screen::OFF_MS {
                    if let Err(e) = lcd.off() {
                        log::warn!("screen: {e}");
                    }
                    DARK.store(true, Ordering::Release);
                    return;
                }
                screen::crt_off(&mut px, since);
            }
            crt.apply(&mut px);
            if let Err(e) = lcd.draw(&px) {
                log::warn!("screen: {e}");
                std::thread::sleep(Duration::from_secs(5));
            }
            // faster frames while the tube warms up (the SPI frame takes about 31 ms)
            let frame = if ms < screen::BOOT_MS || off_at.is_some() { BOOT_FRAME } else { FRAME };
            if let Some(rest) = frame.checked_sub(t.elapsed()) {
                std::thread::sleep(rest);
            }
        }
    })?;
    Ok(())
}
