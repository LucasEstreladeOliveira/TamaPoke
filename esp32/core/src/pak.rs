//! The data pack's archives (`*.pak`): many small files in one, since LittleFS
//! spends a whole 4 KB block on every file. Written by tools/esp32_pack.py.
//!
//!   "TPAK" u32 version(1) u32 count
//!   count x { u8 key length, key, u8 method (0 stored, 1 zlib), u32 offset, u32 stored, u32 size }
//!   then the data. A stored entry of size 0 means "known: there is none".

use std::collections::HashMap;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

pub struct Pak {
    path: PathBuf,
    index: HashMap<String, (u8, u32, u32, u32)>,
}

fn u32le(b: &[u8]) -> u32 {
    u32::from_le_bytes([b[0], b[1], b[2], b[3]])
}

impl Pak {
    pub fn open(path: &Path) -> std::io::Result<Pak> {
        let mut f = File::open(path)?;
        let bad = || std::io::Error::new(std::io::ErrorKind::InvalidData, format!("{} isn't a pack archive", path.display()));
        let mut head = [0u8; 12];
        f.read_exact(&mut head)?;
        if &head[..4] != b"TPAK" || u32le(&head[4..]) != 1 {
            return Err(bad());
        }
        let count = u32le(&head[8..]) as usize;
        let mut index = HashMap::with_capacity(count);
        for _ in 0..count {
            let mut n = [0u8; 1];
            f.read_exact(&mut n)?;
            let mut key = vec![0u8; n[0] as usize];
            f.read_exact(&mut key)?;
            let mut e = [0u8; 13];
            f.read_exact(&mut e)?;
            index.insert(String::from_utf8(key).map_err(|_| bad())?, (e[0], u32le(&e[1..]), u32le(&e[5..]), u32le(&e[9..])));
        }
        Ok(Pak { path: path.to_path_buf(), index })
    }

    pub fn len(&self) -> usize {
        self.index.len()
    }

    pub fn is_empty(&self) -> bool {
        self.index.is_empty()
    }

    /// The file under `key`, or None when the pack doesn't have it.
    pub fn get(&self, key: &str) -> std::io::Result<Option<Vec<u8>>> {
        let Some(&(method, off, stored, size)) = self.index.get(key) else { return Ok(None) };
        let mut f = File::open(&self.path)?;
        f.seek(SeekFrom::Start(off as u64))?;
        let mut buf = vec![0u8; stored as usize];
        f.read_exact(&mut buf)?;
        let out = match method {
            0 => buf,
            1 => miniz_oxide::inflate::decompress_to_vec_zlib_with_limit(&buf, size as usize)
                .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, format!("{key}: {e:?}")))?,
            m => return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, format!("{key}: method {m}"))),
        };
        if out.len() != size as usize {
            return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, format!("{key}: wrong size")));
        }
        Ok(Some(out))
    }
}
