//! The HTTP the DSi and the watch speak, over any byte stream: the same code
//! answers on the Mac (host build, replay tests) and on the ESP32-S3.
//!
//! The DSi client is HTTP/1.0: it reads up to Content-Length and needs the
//! connection closed after, so every answer is HTTP/1.0 with Content-Length and
//! `Connection: close`, never chunked. A body is read only when the route
//! accepts its size, straight into one buffer (in PSRAM on the device).

use crate::router::Response;
use std::io::{self, BufRead, BufReader, Read, Write};

/// Headers past this are a client gone wrong, not one of ours.
const HEAD_MAX: usize = 8 * 1024;

/// What was read of one request: the router's `Request` without the borrow.
pub struct Incoming {
    pub method: String,
    pub target: String,
    pub token: String,
    pub content_length: usize,
    pub body: Vec<u8>,
}

pub fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        303 => "See Other",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        413 => "Request Entity Too Large",
        500 => "Internal Server Error",
        503 => "Service Unavailable",
        _ => "",
    }
}

/// Read the request line and headers; read the body when `max_body(target)`
/// allows its size (else it stays empty and the router answers 413).
pub fn read_request<R: Read>(stream: R, max_body: impl Fn(&str) -> usize) -> io::Result<Incoming> {
    let mut r = BufReader::with_capacity(2048, stream);
    let mut inc = read_head(&mut r)?;
    if inc.content_length <= max_body(&inc.target) {
        read_body(&mut r, &mut inc)?;
    }
    Ok(inc)
}

/// The request line and headers only (the body is left for `read_body`, so
/// the device can wait for room in PSRAM before taking a 1 MB upload).
pub fn read_head<R: Read>(r: &mut BufReader<R>) -> io::Result<Incoming> {
    let mut seen = 0usize;
    let mut line = |r: &mut BufReader<R>| -> io::Result<String> {
        let mut buf = Vec::new();
        let n = r.by_ref().take((HEAD_MAX - seen.min(HEAD_MAX)) as u64 + 1).read_until(b'\n', &mut buf)?;
        seen += n;
        if seen > HEAD_MAX {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "headers too long"));
        }
        Ok(String::from_utf8_lossy(&buf).trim_end_matches(['\r', '\n']).to_string())
    };
    let first = line(r)?;
    let mut parts = first.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let target = parts.next().unwrap_or("").to_string();
    if method.is_empty() {
        return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "no request"));
    }
    let (mut content_length, mut token) = (0usize, String::new());
    loop {
        let h = line(r)?;
        if h.is_empty() {
            break;
        }
        if let Some((k, v)) = h.split_once(':') {
            match k.trim().to_ascii_lowercase().as_str() {
                "content-length" => content_length = v.trim().parse().unwrap_or(0),
                "x-tamapoke-token" => token = v.trim().to_string(),
                _ => {}
            }
        }
    }
    Ok(Incoming { method, target, token, content_length, body: Vec::new() })
}

/// Read `content_length` bytes of body into one buffer.
pub fn read_body<R: Read>(r: &mut BufReader<R>, inc: &mut Incoming) -> io::Result<()> {
    if inc.content_length == 0 {
        return Ok(());
    }
    let mut body = Vec::new();
    body.try_reserve_exact(inc.content_length).map_err(|_| io::Error::new(io::ErrorKind::OutOfMemory, "no room for the body"))?;
    body.resize(inc.content_length, 0);
    r.read_exact(&mut body)?;
    inc.body = body;
    Ok(())
}

/// Write one answer and flush; the caller closes the connection.
pub fn write_response<W: Write>(mut w: W, resp: &Response, extra_headers: &[(&str, &str)]) -> io::Result<()> {
    let mut head = format!(
        "HTTP/1.0 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n",
        resp.status,
        reason(resp.status),
        resp.content_type,
        resp.body.len()
    );
    for (k, v) in extra_headers {
        head.push_str(&format!("{k}: {v}\r\n"));
    }
    head.push_str("Connection: close\r\n\r\n");
    w.write_all(head.as_bytes())?;
    // in pieces, so a slow link never needs one huge send buffer
    for chunk in resp.body.chunks(8 * 1024) {
        w.write_all(chunk)?;
    }
    w.flush()
}

/// The answer to a UDP discovery broadcast (the DSi app sends `TAMAPOKE-LINK?`).
pub fn discovery_reply(msg: &[u8], port: u16) -> Option<Vec<u8>> {
    (msg.trim_ascii() == b"TAMAPOKE-LINK?").then(|| format!("TAMAPOKE-LINK\t{port}").into_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_dsi_request() {
        let raw = b"POST /api/ds/open?name=x.sav HTTP/1.0\r\nHost: link\r\nX-TamaPoke-Token: abc \r\nContent-Length: 5\r\n\r\nhelloEXTRA";
        let r = read_request(&raw[..], |_| 10).unwrap();
        assert_eq!((r.method.as_str(), r.target.as_str(), r.token.as_str(), r.content_length), ("POST", "/api/ds/open?name=x.sav", "abc", 5));
        assert_eq!(r.body, b"hello");
    }

    #[test]
    fn leaves_a_body_too_big_unread() {
        let raw = b"POST /api/watch/sync HTTP/1.1\r\nContent-Length: 999999\r\n\r\n";
        let r = read_request(&raw[..], |_| 10).unwrap();
        assert_eq!((r.content_length, r.body.len()), (999999, 0));
    }

    #[test]
    fn refuses_endless_headers() {
        let mut raw = b"GET / HTTP/1.0\r\n".to_vec();
        raw.extend(std::iter::repeat(b'a').take(20_000));
        assert!(read_request(&raw[..], |_| 0).is_err());
        assert!(read_request(&b""[..], |_| 0).is_err());
    }

    #[test]
    fn answers_like_http_1_0() {
        let mut out = Vec::new();
        write_response(&mut out, &Response::text(409, &["SESSION".to_string()]), &[]).unwrap();
        let s = String::from_utf8(out).unwrap();
        assert!(s.starts_with("HTTP/1.0 409 Conflict\r\n"));
        assert!(s.contains("Content-Length: 8\r\n") && s.contains("Connection: close\r\n\r\nSESSION\n"));
        assert_eq!(discovery_reply(b"TAMAPOKE-LINK?\n", 8642).unwrap(), b"TAMAPOKE-LINK\t8642");
        assert!(discovery_reply(b"hello", 8642).is_none());
    }
}
