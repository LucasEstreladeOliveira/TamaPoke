//! The link on the network: HTTP for both apps (the core's http module, over
//! lwIP sockets), the DSi's UDP discovery, and mDNS (tamapoke.local).

use crate::clock::DeviceEnv;
use crate::setup::{self, Setup};
use std::io::BufReader;
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tamapoke_link_core::http;
use tamapoke_link_core::router::{Link, Request, Response};

pub const PORT: u16 = 8642;
/// Connections handled at once; more wait in the listen queue a moment.
const MAX_OPEN: usize = 4;
/// A DSi uploads 1 MB slowly and gives up after 20 s of silence itself.
const IO_TIMEOUT: Duration = Duration::from_secs(30);
/// Bodies above this wait their turn, so two saves at most are in PSRAM while
/// being received (the sessions hold the rest).
const BIG: usize = 64 * 1024;

pub struct Shared {
    pub link: Mutex<(Link, DeviceEnv)>,
    pub setup: Arc<Setup>,
    big: Mutex<()>,
    open: AtomicUsize,
}

impl Shared {
    pub fn new(link: Link, env: DeviceEnv, setup: Arc<Setup>) -> Arc<Shared> {
        Arc::new(Shared { link: Mutex::new((link, env)), setup, big: Mutex::new(()), open: AtomicUsize::new(0) })
    }
}

/// Accept connections on `port` in a thread of its own.
pub fn serve(port: u16, shared: Arc<Shared>) -> anyhow::Result<()> {
    let listener = TcpListener::bind(("0.0.0.0", port))?;
    std::thread::Builder::new().name(format!("http{port}")).stack_size(8 * 1024).spawn(move || {
        for stream in listener.incoming() {
            let Ok(stream) = stream else { continue };
            while shared.open.load(Ordering::Acquire) >= MAX_OPEN {
                std::thread::sleep(Duration::from_millis(20));
            }
            shared.open.fetch_add(1, Ordering::AcqRel);
            let s = shared.clone();
            let spawned = std::thread::Builder::new().name("conn".into()).stack_size(20 * 1024).spawn(move || {
                if let Err(e) = connection(stream, &s) {
                    log::debug!("connection: {e}");
                }
                s.open.fetch_sub(1, Ordering::AcqRel);
            });
            if spawned.is_err() {
                shared.open.fetch_sub(1, Ordering::AcqRel);
                log::warn!("no memory for another connection");
            }
        }
    })?;
    Ok(())
}

fn connection(stream: TcpStream, shared: &Shared) -> std::io::Result<()> {
    stream.set_read_timeout(Some(IO_TIMEOUT))?;
    stream.set_write_timeout(Some(IO_TIMEOUT))?;
    let _ = stream.set_nodelay(true);
    let mut r = BufReader::with_capacity(2048, &stream);
    let mut inc = http::read_head(&mut r)?;
    let path = inc.target.split('?').next().unwrap_or("").to_string();
    let is_setup = setup::handles(&path);
    let max = if is_setup { 4096 } else { Link::max_body(&inc.target) };
    let started = Instant::now();
    // one big upload at a time; the guard lives until the answer is sent
    let _big = (inc.content_length > BIG && inc.content_length <= max).then(|| shared.big.lock().unwrap_or_else(|p| p.into_inner()));
    if inc.content_length <= max {
        http::read_body(&mut r, &mut inc)?;
    }
    let resp = if is_setup {
        setup::route(&inc, &path, shared)
    } else {
        let mut g = shared.link.lock().unwrap_or_else(|p| p.into_inner());
        let (link, env) = &mut *g;
        let req = Request {
            method: &inc.method,
            target: &inc.target,
            token: &inc.token,
            content_length: inc.content_length,
            body: std::mem::take(&mut inc.body),
        };
        link.handle(req, env)
    };
    drop(r);
    let wrote = http::write_response(&stream, &resp, &[]);
    if path == "/api/ds/open" || path == "/api/ds/commit" || path == "/api/ds/prepare" {
        log::info!("  {path}: {} in {} ms; {}", resp.status, started.elapsed().as_millis(), crate::memory());
    }
    wrote
}

/// Answer the DSi app's broadcast "where is the link?" (UDP, same port).
pub fn discovery(port: u16) -> anyhow::Result<()> {
    let sock = UdpSocket::bind(("0.0.0.0", port))?;
    std::thread::Builder::new().name("discovery".into()).stack_size(6 * 1024).spawn(move || {
        let mut buf = [0u8; 64];
        loop {
            match sock.recv_from(&mut buf) {
                Ok((n, from)) => {
                    if let Some(reply) = http::discovery_reply(&buf[..n], port) {
                        let _ = sock.send_to(&reply, from);
                    }
                }
                Err(_) => std::thread::sleep(Duration::from_secs(1)),
            }
        }
    })?;
    Ok(())
}

/// A plain answer for the device's own pages.
pub fn page(status: u16, content_type: &'static str, body: impl Into<Vec<u8>>) -> Response {
    Response { status, content_type, body: body.into() }
}
