//! The keyboard's two grey buttons: the left one shows the box to the left, the
//! right one the box to the right; holding one keeps going. Each is a tactile
//! switch to GND (left GPIO15, right GPIO16; the pins have pull-ups, so without
//! the switches nothing happens).

use esp_idf_svc::hal::gpio::{Input, PinDriver};
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::thread::Thread;
use std::time::{Duration, Instant};
use tamapoke_link_core::keys::Key;

/// Boxes to turn that the screen hasn't taken yet (+ right, - left).
pub static TURNS: AtomicI32 = AtomicI32::new(0);
/// Held right now, for the arrows on the screen.
pub static LEFT: AtomicBool = AtomicBool::new(false);
pub static RIGHT: AtomicBool = AtomicBool::new(false);

const POLL: Duration = Duration::from_millis(5);

/// Watch both buttons in a thread of their own, so that a press counts
/// whatever the link is busy with, and wake the `screen` thread for each one.
pub fn watch(left: PinDriver<'static, Input>, right: PinDriver<'static, Input>, screen: Thread) -> anyhow::Result<()> {
    std::thread::Builder::new().name("keys".into()).stack_size(4 * 1024).spawn(move || {
        let start = Instant::now();
        let mut keys = [(left, Key::default(), &LEFT, -1), (right, Key::default(), &RIGHT, 1)];
        loop {
            std::thread::sleep(POLL);
            let ms = start.elapsed().as_millis() as u64;
            for (pin, key, held, by) in &mut keys {
                let pressed = key.poll(pin.is_low(), ms);
                held.store(key.down(), Ordering::Release);
                if pressed {
                    TURNS.fetch_add(*by, Ordering::AcqRel);
                    screen.unpark();
                }
            }
        }
    })?;
    Ok(())
}
