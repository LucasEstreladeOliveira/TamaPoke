//! The keyboard's two grey buttons: when a press counts, and turning on and on
//! while one is held. The device polls its pins and asks here.

/// The contact must stay put this long to count (they bounce for a few ms).
const STEADY_MS: u64 = 10;
/// Held this long, a button starts repeating...
const REPEAT_AFTER_MS: u64 = 500;
/// ...once every this long.
const REPEAT_EVERY_MS: u64 = 300; // time for a box to slide in

#[derive(Default)]
pub struct Key {
    down: bool,
    /// Since when the contact has said the opposite of `down`.
    changing: Option<u64>,
    repeat_at: u64,
}

impl Key {
    pub fn down(&self) -> bool {
        self.down
    }

    /// `closed` is the switch's contact at `ms`. True when that's a press (or
    /// a repeat of one that's held).
    pub fn poll(&mut self, closed: bool, ms: u64) -> bool {
        if closed == self.down {
            self.changing = None;
            if self.down && ms >= self.repeat_at {
                self.repeat_at = ms + REPEAT_EVERY_MS;
                return true;
            }
            return false;
        }
        if ms - *self.changing.get_or_insert(ms) < STEADY_MS {
            return false;
        }
        self.changing = None;
        self.down = closed;
        self.repeat_at = ms + REPEAT_AFTER_MS;
        closed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Presses counted while the contact follows `closed(ms)`, polled every 5 ms.
    fn presses(until: u64, closed: impl Fn(u64) -> bool) -> usize {
        let mut k = Key::default();
        (0..until).step_by(5).filter(|&ms| k.poll(closed(ms), ms)).count()
    }

    #[test]
    fn a_press_counts_once() {
        assert_eq!(presses(1000, |ms| (100..200).contains(&ms)), 1);
        // bouncing as it closes and as it opens
        assert_eq!(presses(1000, |ms| (100..200).contains(&ms) && ms != 105 && ms != 115 || ms == 205 || ms == 215), 1);
        // two quick taps are two
        assert_eq!(presses(1000, |ms| (100..140).contains(&ms) || (180..220).contains(&ms)), 2);
        // a spike on the wire isn't a press
        assert_eq!(presses(1000, |ms| ms == 300), 0);
        assert_eq!(presses(1000, |_| false), 0);
    }

    #[test]
    fn holding_repeats() {
        // down at 10 ms, then at 510, 810
        assert_eq!(presses(400, |_| true), 1);
        assert_eq!(presses(1000, |_| true), 3);
    }
}
