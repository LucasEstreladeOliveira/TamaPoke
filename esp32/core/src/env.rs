//! What the link needs from the machine it runs on: a clock, a random source,
//! UUIDs, a place to keep its state and a log. The ESP32 supplies SNTP time and
//! its hardware RNG; tests supply a fixed clock and Python's own generator, so
//! answers can be compared with `link/server.py` byte for byte.

pub trait Env {
    /// Seconds since 1970 (Python's time.time()).
    fn now(&mut self) -> f64;
    /// Today's local date (year, month, day), for a new Pokémon's met date.
    fn today(&mut self) -> (i32, u32, u32);
    /// `random.getrandbits(k)` for 1 <= k <= 32.
    fn getrandbits(&mut self, k: u32) -> u32;
    /// `uuid.uuid4()` as 16 bytes.
    fn uuid4(&mut self) -> [u8; 16];
    /// Keep the state file (written whole, atomically).
    fn save_state(&mut self, json: &[u8]) -> std::io::Result<()>;
    /// One line for the console (ds_log).
    fn log(&mut self, line: &str);
}

/// `random.randrange(n)` (Python's `_randbelow_with_getrandbits`).
pub fn randbelow(env: &mut dyn Env, n: u32) -> u32 {
    let k = 32 - n.leading_zeros();
    loop {
        let r = env.getrandbits(k);
        if r < n {
            return r;
        }
    }
}

pub fn uuid_str(b: &[u8; 16]) -> String {
    let h = crate::bytes::hex(b);
    format!("{}-{}-{}-{}-{}", &h[..8], &h[8..12], &h[12..16], &h[16..20], &h[20..])
}

pub fn uuid_hex(b: &[u8; 16]) -> String {
    crate::bytes::hex(b)
}
