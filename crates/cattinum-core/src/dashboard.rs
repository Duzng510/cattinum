// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! S5 dashboard (D-063, spec §3): an HTTP/1.1 micro-server on `std::net`,
//! **zero-crate** (D-014/D-015), bound to `127.0.0.1` only, serving exactly
//! two GETs: `/` (the embedded HTML) and `/stats` (the same nine-key snapshot
//! the daemon feed produces). No mutation routes, so anything else is 404 —
//! a 405 would advertise a route hiding behind the method check.
//!
//! Hang-resistance (owner rule): one request head is capped at
//! [`MAX_HEAD_BYTES`] and every socket carries a 2 s I/O timeout, so a slow
//! or hostile client holds a thread for seconds, never the server.
//!
//! The HTML is compiled in with `include_str!` (owner fork 2026-12-02):
//! editing `src/dashboard/index.html` requires a rebuild; the server never
//! reads UI files at runtime.

use crate::sysinfo::{Sampler, Sysinfo};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::process::ExitCode;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

const HTML: &str = include_str!("dashboard/index.html");

/// A request head larger than this is refused outright — no unbounded
/// allocation per connection.
pub const MAX_HEAD_BYTES: usize = 8 * 1024;

/// Per-socket read **and** write deadline: the zombie-client bound.
const IO_TIMEOUT: Duration = Duration::from_secs(2);

/// `(method, path)` from the first request line, or `None` when the line is
/// not exactly `METHOD SP PATH SP VERSION` — anything looser is a 400.
fn parse_head(head: &str) -> Option<(String, String)> {
    let line = head.lines().next()?;
    let toks: Vec<&str> = line.split_whitespace().collect();
    if toks.len() != 3 {
        return None;
    }
    Some((toks[0].to_string(), toks[1].to_string()))
}

fn status(code: u16, label: &str, ctype: &str, body: &str) -> String {
    format!(
        "HTTP/1.1 {code} {label}\r\ncontent-type: {ctype}\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
        body.len()
    )
}

/// Pure routing: request head in, full HTTP response out. `sample` is the
/// seam the tests drive with a fixed snapshot, so the nine keys and the
/// null-vs-number honesty are proven without touching `/proc`.
pub fn respond(head: &str, sample: &mut dyn FnMut() -> Sysinfo) -> String {
    let Some((method, path)) = parse_head(head) else {
        return status(
            400,
            "Bad Request",
            "text/plain; charset=utf-8",
            "malformed request\n",
        );
    };
    if method != "GET" || (path != "/" && path != "/stats") {
        return status(404, "Not Found", "text/plain; charset=utf-8", "not found\n");
    }
    if path == "/" {
        return status(200, "OK", "text/html; charset=utf-8", HTML);
    }
    status(
        200,
        "OK",
        "application/json",
        &sample().to_value().to_string(),
    )
}

/// Bind the loopback only (owner rule: never a routable socket). Port 0 asks
/// the OS; the returned port is what the caller prints.
pub fn bind_loopback(port: u16) -> std::io::Result<(Arc<TcpListener>, u16)> {
    let listener = TcpListener::bind(("127.0.0.1", port))?;
    let real = listener.local_addr()?.port();
    // Nonblocking accept so the loop can watch the stop flag (L1: the server
    // ends by its own flag, never by killing a stranger).
    listener.set_nonblocking(true)?;
    Ok((Arc::new(listener), real))
}

/// Read the request head: up to the blank line, up to `MAX_HEAD_BYTES`,
/// up to the socket timeout — whichever comes first. `None` means "refuse".
fn read_head(stream: &mut TcpStream) -> Option<String> {
    let mut buf: Vec<u8> = Vec::new();
    let mut chunk = [0u8; 1024];
    loop {
        match stream.read(&mut chunk) {
            Ok(0) => break, // EOF: parse whatever arrived
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if buf.windows(4).any(|w| w == b"\r\n\r\n") {
                    break;
                }
                if buf.len() > MAX_HEAD_BYTES {
                    return None;
                }
            }
            Err(_) => return None, // timeout or reset: no reply is owed
        }
    }
    Some(String::from_utf8_lossy(&buf).into_owned())
}

fn handle_conn(mut stream: TcpStream, sampler: &Mutex<Sampler>) {
    // Accepted sockets inherit the listener's nonblocking flag (Linux);
    // timeouts only mean something on a blocking stream.
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(IO_TIMEOUT));
    let _ = stream.set_write_timeout(Some(IO_TIMEOUT));
    let head = read_head(&mut stream).unwrap_or_default();
    let reply = match sampler.lock() {
        Ok(mut s) => respond(&head, &mut || s.sample()),
        Err(_) => respond(&head, &mut || Sysinfo::default()),
    };
    let _ = stream.write_all(reply.as_bytes());
    let _ = stream.flush();
    if head.is_empty() {
        drain_then_close(&mut stream);
    }
}

/// A refused client (over-cap head, or silence past the timeout) may still
/// have bytes in flight: draining to EOF makes our close a FIN, so the reply
/// survives in the client's queue instead of dying with an RST. Bounded — a
/// client that sends forever gets the RST it earns.
fn drain_then_close(stream: &mut TcpStream) {
    let _ = stream.set_read_timeout(Some(Duration::from_millis(250)));
    let mut sink = [0u8; 4096];
    let mut drained = 0usize;
    while drained < MAX_HEAD_BYTES {
        match stream.read(&mut sink) {
            Ok(0) | Err(_) => break,
            Ok(n) => drained += n,
        }
    }
}

/// Turn a client away when every slot is taken, without spawning a thread
/// or reading its head.
fn refuse(mut stream: TcpStream) {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_write_timeout(Some(IO_TIMEOUT));
    let _ = stream.write_all(
        b"HTTP/1.1 503 Service Unavailable\r\ncontent-length: 0\r\nconnection: close\r\n\r\n",
    );
    let _ = stream.flush();
    drain_then_close(&mut stream);
}

/// Concurrent-connection cap (my choice, not a measured parameter): 64 is
/// far above what one browser page holds on loopback (≤6 sockets per host,
/// times a few tabs) while a flood costs at most 64 short-lived threads —
/// each still bounded by the 2 s I/O timeout — instead of unbounded growth.
pub const MAX_LIVE: usize = 64;

/// Returns the slot when the connection thread ends, panic or not.
struct Slot<'a>(&'a AtomicUsize);

impl Drop for Slot<'_> {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Accept until `stop` is set; each connection is served on its own scoped
/// thread, so a hung client costs one thread for at most 2 s. `thread::scope`
/// drains those threads on exit — the server never leaves a reader behind.
pub fn serve(
    listener: &TcpListener,
    sampler: &Mutex<Sampler>,
    stop: &AtomicBool,
) -> std::io::Result<()> {
    serve_with_cap(listener, sampler, stop, MAX_LIVE)
}

/// [`serve`] with the cap as a parameter, so the refusal path is testable
/// without opening [`MAX_LIVE`] sockets.
pub fn serve_with_cap(
    listener: &TcpListener,
    sampler: &Mutex<Sampler>,
    stop: &AtomicBool,
    cap: usize,
) -> std::io::Result<()> {
    let live = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        while !stop.load(Ordering::SeqCst) {
            match listener.accept() {
                // The handle is dropped on purpose: `thread::scope` joins
                // every spawned connection at the end of the scope anyway.
                Ok((stream, _addr)) => {
                    if live.fetch_add(1, Ordering::SeqCst) >= cap {
                        live.fetch_sub(1, Ordering::SeqCst);
                        refuse(stream);
                        continue;
                    }
                    let slot = Slot(&live);
                    let _h = scope.spawn(move || {
                        let _slot = slot;
                        handle_conn(stream, sampler);
                    });
                }
                Err(e)
                    if matches!(
                        e.kind(),
                        std::io::ErrorKind::WouldBlock | std::io::ErrorKind::Interrupted
                    ) =>
                {
                    std::thread::sleep(Duration::from_millis(50));
                }
                Err(e) => return Err(e),
            };
        }
        Ok(())
    })
}

/// The `dashboard` verb: opt-in, self-contained, its own `Sampler` — the
/// daemon keeps its one in `sysinfo::sample_live`. Ctrl+C ends the process
/// (default SIGINT); nothing here is worth a cleanup on a loopback socket.
pub fn run(port: u16) -> ExitCode {
    let (listener, real) = match bind_loopback(port) {
        Ok(v) => v,
        Err(e) => {
            eprintln!("dashboard: cannot bind 127.0.0.1:{port}: {e}");
            return ExitCode::FAILURE;
        }
    };
    println!("dashboard: listening http://127.0.0.1:{real}/");
    let sampler = Arc::new(Mutex::new(Sampler::new()));
    let stop = Arc::new(AtomicBool::new(false));
    match serve(&listener, &sampler, &stop) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("dashboard: serve: {e}");
            ExitCode::FAILURE
        }
    }
}
