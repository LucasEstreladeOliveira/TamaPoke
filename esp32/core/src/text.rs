//! Text for the DSi: `ds_text` and `ds_line` from `link/server.py`.

mod table {
    include!("text_table.rs");
}

/// ASCII for the DSi's font, on one line and without tabs: the server's
/// replacements, then NFKD with everything non-ASCII dropped (a table made from
/// Python's own Unicode data), then runs of tabs and newlines become one space.
pub fn ds_text(s: &str) -> String {
    let mut mid = String::with_capacity(s.len());
    for ch in s.chars() {
        if ch.is_ascii() {
            mid.push(ch);
        } else if let Ok(i) = table::TABLE.binary_search_by_key(&(ch as u32), |&(c, _)| c) {
            mid.push_str(table::TABLE[i].1);
        }
    }
    let mut out = String::with_capacity(mid.len());
    let mut in_run = false;
    for ch in mid.chars() {
        if matches!(ch, '\t' | '\r' | '\n') {
            if !in_run {
                out.push(' ');
            }
            in_run = true;
        } else {
            out.push(ch);
            in_run = false;
        }
    }
    out
}

/// Fields joined by tabs, each through ds_text.
pub fn ds_line<S: AsRef<str>>(fields: &[S]) -> String {
    fields.iter().map(|f| ds_text(f.as_ref())).collect::<Vec<_>>().join("\t")
}

#[macro_export]
macro_rules! line {
    ($($f:expr),* $(,)?) => {
        $crate::text::ds_line(&[$(($f).to_string()),*])
    };
}
