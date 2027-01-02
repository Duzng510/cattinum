//! The NDJSON frames of the desktop bus: the schema both sides must agree on.
//!
//! `docs/ipc-protocol.md` is the prose half of this file. A frame added here gets a row there in
//! the same commit, and a client that invents its own field names is the bug this split exists to
//! prevent.

use std::io;

use serde::Serialize;
use serde_json::Value;

/// The crate version the daemon reports, so a client can tell builds apart.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Protocol revision, echoed in every reply. Bumped only on a rename, a removal, or a change of
/// meaning; an added optional field leaves it alone.
pub const PROTOCOL: u64 = 1;

/// The largest single frame the bus will assemble. Chosen so a stuck writer cannot grow a peer's
/// buffer without bound — see `docs/ipc-protocol.md`.
pub const MAX_FRAME_BYTES: usize = 64 * 1024;

#[derive(Debug, Clone, PartialEq)]
pub enum Request {
    Hello { id: Option<Value> },
    Snapshot { id: Option<Value> },
}

impl Request {
    /// The client's own correlation value, echoed back and never interpreted.
    pub fn id(&self) -> Option<&Value> {
        match self {
            Self::Hello { id } | Self::Snapshot { id } => id.as_ref(),
        }
    }

    /// The request name, as it appears on the wire.
    pub fn kind(&self) -> &'static str {
        match self {
            Self::Hello { .. } => "hello",
            Self::Snapshot { .. } => "snapshot",
        }
    }
}

/// Why a line could not be answered. The set is closed and every member is reachable.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Reject {
    ParseError,
    UnknownType,
    FrameTooLong,
}

impl Reject {
    fn code(self) -> &'static str {
        match self {
            Self::ParseError => "parse_error",
            Self::UnknownType => "unknown_type",
            Self::FrameTooLong => "frame_too_long",
        }
    }

    fn message(self) -> &'static str {
        match self {
            Self::ParseError => "expected a JSON object on one line",
            Self::UnknownType => "unknown request type, see docs/ipc-protocol.md",
            Self::FrameTooLong => "frame exceeds MAX_FRAME_BYTES",
        }
    }
}

/// A line the bus will not answer, with whatever `id` it managed to read so the refusal can be
/// matched to the request that caused it.
#[derive(Debug, Clone, PartialEq)]
pub struct Rejection {
    pub id: Option<Value>,
    pub reason: Reject,
}

/// Turns one complete line into a request. `id` is echoed, never interpreted.
pub fn parse(line: &str) -> Result<Request, Rejection> {
    let refuse = |id: Option<Value>, reason: Reject| Rejection { id, reason };
    let value: Value = match serde_json::from_str(line) {
        Ok(value) => value,
        Err(_) => return Err(refuse(None, Reject::ParseError)),
    };
    let Some(object) = value.as_object() else {
        return Err(refuse(None, Reject::ParseError));
    };
    let id = object.get("id").cloned();
    let Some(Value::String(kind)) = object.get("type") else {
        return Err(refuse(id, Reject::UnknownType));
    };
    match kind.as_str() {
        "hello" => Ok(Request::Hello { id }),
        "snapshot" => Ok(Request::Snapshot { id }),
        _ => Err(refuse(id, Reject::UnknownType)),
    }
}

#[derive(Serialize)]
#[serde(rename_all = "snake_case")]
enum Body<'a> {
    Hello {
        protocol: u64,
        version: &'static str,
        mode: &'static str,
    },
    Snapshot {
        pid: u32,
        protocol: u64,
        version: &'static str,
        mode: &'static str,
        uptime_ms: u64,
        #[serde(skip_serializing_if = "Option::is_none")]
        socket: Option<&'a str>,
        clients: usize,
    },
}

#[derive(Serialize)]
struct Reply<'a> {
    #[serde(rename = "type")]
    kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<&'a Value>,
    reply: Body<'a>,
}

#[derive(Serialize)]
struct Failure<'a> {
    #[serde(rename = "type")]
    kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<&'a Value>,
    code: &'static str,
    message: &'static str,
}

/// One outgoing frame: a reply or a refusal. Built only by the constructors below, so no caller can
/// put a frame on the wire that this file does not describe.
pub struct Frame<'a> {
    body: Out<'a>,
}

#[derive(Serialize)]
#[serde(untagged)]
enum Out<'a> {
    Reply(Reply<'a>),
    Error(Failure<'a>),
}

impl Serialize for Frame<'_> {
    fn serialize<S: serde::Serializer>(&self, out: S) -> Result<S::Ok, S::Error> {
        self.body.serialize(out)
    }
}

/// `{"type":"reply","id":…,"reply":{"hello":{…}}}`
pub fn hello<'a>(id: Option<&'a Value>, mode: &'static str) -> Frame<'a> {
    Frame {
        body: Out::Reply(Reply {
            kind: "reply",
            id,
            reply: Body::Hello {
                protocol: PROTOCOL,
                version: VERSION,
                mode,
            },
        }),
    }
}

/// `{"type":"reply","id":…,"reply":{"snapshot":{…}}}` — the socket path is absent in stdio mode.
pub fn snapshot<'a>(
    id: Option<&'a Value>,
    pid: u32,
    mode: &'static str,
    uptime_ms: u64,
    socket: Option<&'a str>,
    clients: usize,
) -> Frame<'a> {
    Frame {
        body: Out::Reply(Reply {
            kind: "reply",
            id,
            reply: Body::Snapshot {
                pid,
                protocol: PROTOCOL,
                version: VERSION,
                mode,
                uptime_ms,
                socket,
                clients,
            },
        }),
    }
}

/// `{"type":"error","id":…,"code":"…","message":"…"}`
pub fn reject<'a>(id: Option<&'a Value>, reason: Reject) -> Frame<'a> {
    Frame {
        body: Out::Error(Failure {
            kind: "error",
            id,
            code: reason.code(),
            message: reason.message(),
        }),
    }
}

impl Frame<'_> {
    /// The NDJSON line for this frame, newline included.
    pub fn line(&self) -> io::Result<String> {
        Ok(serde_json::to_string(self)? + "\n")
    }
}
