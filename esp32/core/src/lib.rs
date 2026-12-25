//! TamaPoke Link without the hardware. A port of `link/server.py` and its
//! helpers (`gen5.py`, `savefile.py`) for the ESP32-S3: the same answers, byte
//! for byte, to the DSi app and the watch app. The device crate supplies the
//! network, the clock, the random source and the flash; everything else is here.

pub mod bytes;
pub mod env;
pub mod font;
pub mod gen5;
pub mod http;
pub mod keys;
pub mod logic;
pub mod pak;
pub mod pyjson;
pub mod router;
pub mod savefile;
pub mod screen;
pub mod state;
pub mod tables;
pub mod text;
