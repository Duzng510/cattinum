//! Request routing: one parsed frame in, the reply or refusal it earns.
//!
//! Everything a reply states is measured by the daemon. A field is not a mirror of what the client
//! sent, so a peer cannot put a value into a snapshot by naming it in its request.

use std::time::Instant;

use crate::protocol::{self, Frame, Request};

/// Which peer the daemon is talking to, and therefore whether a socket path exists to report.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Stdio,
    Socket,
}

impl Mode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Stdio => "stdio",
            Self::Socket => "socket",
        }
    }
}

/// The facts a reply may state about the daemon right now.
pub struct Status<'a> {
    pub mode: Mode,
    pub started: Instant,
    pub socket: Option<&'a str>,
    pub clients: usize,
}

impl Status<'_> {
    fn uptime_ms(&self) -> u64 {
        self.started
            .elapsed()
            .as_millis()
            .try_into()
            .unwrap_or(u64::MAX)
    }
}

pub fn handle<'a>(request: &'a Request, status: &'a Status<'a>) -> Frame<'a> {
    match request {
        Request::Hello { id } => protocol::hello(id.as_ref(), status.mode.as_str()),
        Request::Snapshot { id } => protocol::snapshot(
            id.as_ref(),
            std::process::id(),
            status.mode.as_str(),
            status.uptime_ms(),
            status.socket,
            status.clients,
        ),
    }
}
