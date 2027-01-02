//! The daemon: one poll-based event loop serving NDJSON peers, one shutdown path for both signals.
//!
//! Nothing here wakes on a clock. The loop blocks inside `poll()` until a descriptor is ready or a
//! signal interrupts it, which is what lets a stop request release a blocked wait in one step
//! (`docs/SPEC.md` §0, §2).

use std::fs;
use std::io::{self, Read, Write};
use std::os::unix::fs::FileTypeExt;
use std::os::unix::io::{AsRawFd, RawFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Instant;

use crate::bus::{self, Framer};
use crate::dispatch::{Mode, Status};
use crate::env::Runtime;

/// Bytes taken from a peer per read. A longer frame simply needs another round.
const READ_BUF: usize = 8 * 1024;

/// Where the bus is served: the pipes the owner started us with, or the runtime socket.
pub enum Endpoint<'a> {
    Stdio,
    Socket { runtime: &'a Runtime },
}

/// Runs until a stop signal arrives, stdin closes, or the loop hits an error it cannot serve around.
pub fn run(endpoint: Endpoint<'_>) -> io::Result<()> {
    let stop = Arc::new(AtomicBool::new(false));
    // Both signals take the one path below. `signal-hook` owns the handler; no `unsafe` here.
    signal_hook::flag::register(signal_hook::consts::SIGTERM, Arc::clone(&stop))?;
    signal_hook::flag::register(signal_hook::consts::SIGINT, Arc::clone(&stop))?;

    let mut server = Server::start(endpoint)?;
    let outcome = server.loop_until_stopped(&stop);
    // §2's order: stop accepting, join reader threads, close the socket, unlink its name, exit.
    // The loop is single-threaded, so the join step is a no-op until a row adds a thread.
    server.shutdown();
    outcome
}

struct Server {
    mode: Mode,
    started: Instant,
    listener: Option<UnixListener>,
    socket_path: Option<PathBuf>,
    peers: Vec<Peer>,
}

impl Server {
    fn start(endpoint: Endpoint<'_>) -> io::Result<Self> {
        match endpoint {
            Endpoint::Stdio => Ok(Self {
                mode: Mode::Stdio,
                started: Instant::now(),
                listener: None,
                socket_path: None,
                peers: vec![Peer::stdio()],
            }),
            Endpoint::Socket { runtime } => {
                runtime.ensure_socket_dir()?;
                let path = runtime.socket_path();
                let listener = bind_fresh(&path)?;
                listener.set_nonblocking(true)?;
                Ok(Self {
                    mode: Mode::Socket,
                    started: Instant::now(),
                    listener: Some(listener),
                    socket_path: Some(path),
                    peers: Vec::new(),
                })
            }
        }
    }

    fn loop_until_stopped(&mut self, stop: &AtomicBool) -> io::Result<()> {
        let mut fds: Vec<libc::pollfd> = Vec::new();
        let mut buf = [0u8; READ_BUF];

        while !stop.load(Ordering::SeqCst) {
            fds.clear();
            // Slot 0 is the listener in socket mode; in stdio mode the peers start at slot 0.
            if let Some(listener) = &self.listener {
                fds.push(poll_slot(listener.as_raw_fd(), libc::POLLIN));
            }
            for peer in &self.peers {
                let events = libc::POLLIN
                    | if peer.queued.is_empty() {
                        0
                    } else {
                        libc::POLLOUT
                    };
                fds.push(poll_slot(peer.fd, events));
            }

            poll_ready(&mut fds)?;
            if stop.load(Ordering::SeqCst) {
                break;
            }

            if self.listener.is_some() && fds[0].revents & libc::POLLIN != 0 {
                self.accept();
            }
            match self.serve_round(&fds, &mut buf) {
                Ok(true) => {}
                // The stdio peer closing is the harness asking the daemon to stop.
                Ok(false) => break,
                Err(err) => return Err(err),
            }
        }
        Ok(())
    }

    /// Answers every peer that has something to say. A peer that breaks is dropped; only a failing
    /// stdio peer ends the run, because nothing is left to write to.
    fn serve_round(&mut self, fds: &[libc::pollfd], buf: &mut [u8]) -> io::Result<bool> {
        let offset = usize::from(self.listener.is_some());
        let socket_path = self.socket_path.clone();
        let socket = socket_path.as_deref().and_then(Path::to_str);
        let status = Status {
            mode: self.mode,
            started: self.started,
            socket,
            clients: if self.listener.is_some() {
                self.peers.len()
            } else {
                0
            },
        };

        let mut gone = Vec::new();
        for (index, peer) in self.peers.iter_mut().enumerate() {
            // A peer accepted this round has no slot in `fds` yet, so nothing is known about it:
            // it is served by the next `poll`, which cannot miss data already waiting on it.
            let Some(slot) = fds.get(index + offset) else {
                continue;
            };
            let revents = slot.revents;
            if revents & (libc::POLLOUT | libc::POLLERR | libc::POLLNVAL) != 0
                && peer.flush().is_err()
            {
                gone.push(index);
                continue;
            }
            // A closed writer is reported as POLLHUP with no POLLIN, so a hung-up descriptor still
            // has to be read: that read returns 0, which drops the peer and ends a stdio run.
            if revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR | libc::POLLNVAL) == 0 {
                continue;
            }
            let frames = match peer.read(buf) {
                Ok(0) => {
                    gone.push(index);
                    continue;
                }
                Ok(n) => peer.framer.push(&buf[..n]),
                Err(err)
                    if matches!(
                        err.kind(),
                        io::ErrorKind::WouldBlock | io::ErrorKind::Interrupted
                    ) =>
                {
                    Vec::new()
                }
                Err(_) => {
                    gone.push(index);
                    continue;
                }
            };
            if frames.is_empty() {
                continue;
            }
            let reply = match bus::answer(frames, &status) {
                Ok(reply) => reply,
                Err(_) => {
                    gone.push(index);
                    continue;
                }
            };
            peer.queued.extend_from_slice(&reply);
            if let Err(err) = peer.flush() {
                if peer.stream.is_none() {
                    return Err(err);
                }
                gone.push(index);
            }
        }
        for index in gone.into_iter().rev() {
            self.peers.remove(index);
        }
        Ok(self.listener.is_some() || !self.peers.is_empty())
    }

    /// Takes every pending connection. The listener is non-blocking, so the drain ends by itself.
    fn accept(&mut self) {
        let Some(listener) = &self.listener else {
            return;
        };
        while let Ok((stream, _addr)) = listener.accept() {
            if stream.set_nonblocking(true).is_ok() {
                self.peers.push(Peer::socket(stream));
            }
        }
    }

    fn shutdown(&mut self) {
        self.listener = None;
        self.peers.clear();
        if let Some(path) = self.socket_path.take() {
            let _ = fs::remove_file(path);
        }
    }
}

/// One peer: its stream, the half-frame it owes us, and the bytes it has not taken yet.
struct Peer {
    fd: RawFd,
    stream: Option<UnixStream>,
    framer: Framer,
    queued: Vec<u8>,
}

impl Peer {
    fn stdio() -> Self {
        Self {
            fd: io::stdin().as_raw_fd(),
            stream: None,
            framer: Framer::new(),
            queued: Vec::new(),
        }
    }

    fn socket(stream: UnixStream) -> Self {
        let fd = stream.as_raw_fd();
        Self {
            fd,
            stream: Some(stream),
            framer: Framer::new(),
            queued: Vec::new(),
        }
    }

    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match &mut self.stream {
            Some(stream) => stream.read(buf),
            None => io::stdin().read(buf),
        }
    }

    /// Writes what the peer will take now and keeps the rest for the next `POLLOUT`.
    fn flush(&mut self) -> io::Result<()> {
        while !self.queued.is_empty() {
            let written = match &mut self.stream {
                Some(stream) => match stream.write(&self.queued) {
                    Ok(written) => written,
                    Err(err) if err.kind() == io::ErrorKind::WouldBlock => break,
                    Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
                    Err(err) => return Err(err),
                },
                None => {
                    let mut out = io::stdout().lock();
                    out.write_all(&self.queued)?;
                    out.flush()?;
                    self.queued.len()
                }
            };
            if written == 0 {
                break;
            }
            self.queued.drain(..written);
        }
        Ok(())
    }
}

/// `bind`, unless the name is held by a live daemon.
///
/// One `connect` tells a corpse from a running daemon without polling: a live listener answers it, a
/// stale socket left by a killed daemon refuses it, and only then is the name removed and bound
/// again. A blind unlink would let a second daemon steal the bus from the first.
fn bind_fresh(path: &Path) -> io::Result<UnixListener> {
    match UnixListener::bind(path) {
        Ok(listener) => Ok(listener),
        Err(err) if err.kind() == io::ErrorKind::AddrInUse => {
            match UnixStream::connect(path) {
                Ok(_) => {
                    return Err(io::Error::new(
                        io::ErrorKind::AddrInUse,
                        format!("{} is held by a running daemon", path.display()),
                    ))
                }
                Err(connect_err) => {
                    // Only our own socket kind gets removed. A regular file or a directory at that
                    // name is not ours to delete, and it will never carry the bus.
                    let ours = fs::symlink_metadata(path)
                        .map(|meta| meta.file_type().is_socket())
                        .unwrap_or(false);
                    if !ours {
                        return Err(io::Error::new(
                            io::ErrorKind::AlreadyExists,
                            format!(
                                "{} blocks the bus but is not a socket ({connect_err})",
                                path.display()
                            ),
                        ));
                    }
                    fs::remove_file(path)?;
                }
            }
            UnixListener::bind(path)
        }
        Err(err) => Err(err),
    }
}

fn poll_slot(fd: RawFd, events: i16) -> libc::pollfd {
    libc::pollfd {
        fd,
        events,
        revents: 0,
    }
}

/// Blocks until a descriptor is ready. The crate's one exception to `unsafe_code = "deny"`, and the
/// `daemon lifecycle` gate row fails if a second one appears in this tree.
///
/// # Safety
///
/// `fds` is a live slice of `libc::pollfd` records and its own length is passed as `nfds`, so the
/// pointer and count agree. `poll` writes only `revents`, which is part of every element here.
#[allow(unsafe_code)]
fn poll_ready(fds: &mut [libc::pollfd]) -> io::Result<()> {
    // SAFETY: the caller's slice and its length agree, as documented on this function.
    let ready = unsafe { libc::poll(fds.as_mut_ptr(), poll_nfds(fds.len()), -1) };
    if ready < 0 {
        let err = io::Error::last_os_error();
        // A delivered signal interrupts `poll` whatever its restart flag, so the stop check in the
        // loop sees it. An unrelated signal just blocks again here.
        if err.raw_os_error() == Some(libc::EINTR) {
            return Ok(());
        }
        return Err(err);
    }
    Ok(())
}

/// `nfds_t` on Linux is an unsigned integer the width of a pointer; `poll` takes the count there.
fn poll_nfds(len: usize) -> libc::nfds_t {
    len.try_into().unwrap_or(libc::nfds_t::MAX)
}
