// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The socket half. One daemon, one `AF_UNIX` path, one thread per live client,
//! and lease cleanup tied to the connection rather than to a timer (D-005).

use crate::clipboard::Clipboard;
use crate::feeds;
use crate::leases::LeaseTable;
use crate::protocol::{self, Server};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, BufWriter, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

/// A connection's delivery route: the sampler thread hands frames here and the
/// connection's own writer thread is the single socket writer, so a pushed
/// event and a reply never interleave into a half-line (spec §4.1, D-005).
pub type Sink = Sender<String>;

/// Daemon-wide state. The lease table and the clipboard are shared so the sampler,
/// the `wl-paste` watcher feeder, and every connection see the same truth. The
/// sinks are shared so the sampler can push a leased sample to exactly the
/// connections that hold a lease — and to none once they are gone.
pub struct Shared {
    pub leases: Arc<Mutex<LeaseTable>>,
    pub clipboard: Arc<Mutex<Clipboard>>,
    pub sinks: Arc<Mutex<HashMap<u64, Sink>>>,
    pub next_client_id: AtomicU64,
}

impl Shared {
    pub fn new() -> Self {
        Self {
            leases: Arc::new(Mutex::new(LeaseTable::new())),
            clipboard: Arc::new(Mutex::new(Clipboard::new())),
            sinks: Arc::new(Mutex::new(HashMap::new())),
            next_client_id: AtomicU64::new(1),
        }
    }
}

impl Default for Shared {
    fn default() -> Self {
        Self::new()
    }
}

/// Bind the daemon socket, clearing a stale path left by a crashed run.
pub fn bind(path: &Path) -> std::io::Result<UnixListener> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    if path.exists() {
        std::fs::remove_file(path)?;
    }
    UnixListener::bind(path)
}

/// Accept connections until `stop` flips. Accept is polled non-blocking so a
/// quit frame can end the process without waiting for the next client.
pub fn serve(
    listener: &UnixListener,
    shared: &Arc<Shared>,
    stop: &Arc<AtomicBool>,
) -> std::io::Result<()> {
    listener.set_nonblocking(true)?;
    while !stop.load(Ordering::SeqCst) {
        match listener.accept() {
            Ok((stream, _addr)) => {
                let id = shared.next_client_id.fetch_add(1, Ordering::SeqCst);
                let shared = Arc::clone(shared);
                let stop = Arc::clone(stop);
                thread::spawn(move || handle(stream, shared, stop, id));
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                thread::sleep(Duration::from_millis(20));
            }
            Err(e) => return Err(e),
        }
    }
    Ok(())
}

fn handle(
    stream: std::os::unix::net::UnixStream,
    shared: Arc<Shared>,
    stop: Arc<AtomicBool>,
    id: u64,
) {
    let mut server = Server::new(
        Arc::clone(&shared.leases),
        Arc::clone(&shared.clipboard),
        id,
    );

    // Register the delivery sink before the client can lease anything, so the
    // sampler finds a route the moment a lease appears and loses it the moment
    // this connection dies (D-005).
    let (tx, rx) = std::sync::mpsc::channel::<String>();
    shared.sinks.lock().unwrap().insert(id, tx.clone());

    let write_half = match stream.try_clone() {
        Ok(w) => w,
        Err(_) => {
            shared.sinks.lock().unwrap().remove(&id);
            shared.leases.lock().unwrap().release_client(id);
            return;
        }
    };
    // The sole writer. Replies and pushed samples arrive on one channel, so no
    // two threads compose a line. When every sender is gone the loop ends and
    // this thread — owning the socket's write half — closes it and lets this
    // client's leases die with it.
    let cleanup = Arc::clone(&shared);
    let writer = thread::spawn(move || {
        let mut out = BufWriter::new(write_half);
        while let Ok(frame) = rx.recv() {
            if out.write_all(frame.as_bytes()).is_err() || out.write_all(b"\n").is_err() {
                break;
            }
            let _ = out.flush();
        }
        cleanup.leases.lock().unwrap().release_client(id);
        cleanup.sinks.lock().unwrap().remove(&id);
    });

    // The reader polls non-blocking so a pushed sample can be written by the
    // writer thread while this half waits for the next frame; a `quit` still
    // stops the daemon.
    stream.set_nonblocking(true).ok();
    let mut reader = BufReader::new(stream);
    let mut buf = String::new();
    loop {
        if stop.load(Ordering::SeqCst) {
            break;
        }
        buf.clear();
        match reader.read_line(&mut buf) {
            Ok(0) => break, // EOF: the client is gone
            Ok(_) => {}
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                thread::sleep(Duration::from_millis(10));
                continue;
            }
            Err(_) => break,
        }
        let reply = protocol::handle_line(&buf, &mut server);
        let bye = reply.contains("\"bye\":true");
        if tx.send(reply).is_err() {
            break; // the writer is gone; the socket is already dying
        }
        if bye {
            stop.store(true, Ordering::SeqCst);
            break;
        }
    }

    // Stop routing samples here and let the writer drain and close. Dropping
    // `tx` (and removing the map entry) is what ends the writer's `recv`.
    shared.sinks.lock().unwrap().remove(&id);
    drop(tx);
    let _ = writer.join();
}

/// One sampler pass. For every leased feed it takes a single sample and pushes
/// it to each connection that currently leases that feed, as a `{event, data}`
/// frame. Feeds that answer `unimplemented` (everything but `sysinfo`) are
/// visited but emit no event, which is what keeps L7 true by construction: the
/// pull-only feeds have no path into the event stream. Returns how many leased
/// feeds were visited — the point of the count is that nothing is visited, and
/// nothing is sampled, when nobody is watching (D-005).
pub fn sampler_tick(shared: &Shared) -> usize {
    let due: Vec<(String, Vec<u64>)> = {
        let table = shared.leases.lock().unwrap();
        table
            .recipients()
            .into_iter()
            .map(|(feed, ids)| (feed.to_string(), ids))
            .collect()
    };
    let sinks = shared.sinks.lock().unwrap();
    let mut visited = 0usize;
    for (feed, ids) in due {
        visited += 1;
        if let Ok(value) = feeds::sample(&feed) {
            let frame =
                serde_json::json!({ protocol::EVENT_FIELD: &feed, "data": value }).to_string();
            for id in ids {
                if let Some(tx) = sinks.get(&id) {
                    let _ = tx.send(frame.clone());
                }
            }
        }
    }
    visited
}

/// Send frames over a fresh connection and read one reply per frame. Used by
/// the CLI and by the tests, so both talk to the daemon the same way.
pub fn rpc_lines(path: &Path, lines: &[&str]) -> std::io::Result<Vec<String>> {
    let stream = UnixStream::connect(path)?;
    let mut writer = stream.try_clone()?;
    let mut reader = BufReader::new(stream);
    let mut out = Vec::new();
    for line in lines {
        writer.write_all(line.as_bytes())?;
        writer.write_all(b"\n")?;
        writer.flush()?;
        let mut reply = String::new();
        if reader.read_line(&mut reply)? == 0 {
            return Err(std::io::Error::new(
                std::io::ErrorKind::UnexpectedEof,
                "daemon closed before answering",
            ));
        }
        out.push(reply.trim_end().to_string());
    }
    Ok(out)
}
