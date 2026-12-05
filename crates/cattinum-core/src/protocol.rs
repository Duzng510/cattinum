// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::clipboard::Clipboard;
use crate::feeds;
use crate::leases::LeaseTable;
use std::sync::{Arc, Mutex};

/// The protocol this build speaks (spec §4.3). Widening the range is a
/// deliberate, documented change — never a silent one.
pub const PROTO_MIN: u64 = 1;
pub const PROTO_MAX: u64 = 1;

/// A 1 ms poll of `/proc` would burn the CPU the shell is meant to save.
pub const LEASE_FLOOR_MS: u64 = 100;

/// The interval a lease falls back to when a frame omits `interval`. It has one
/// source (pinned in `tests/fixtures/contract.json`) so the daemon default and
/// the UI client default can never drift apart.
pub const LEASE_DEFAULT_MS: u64 = 2000;

/// The key that marks a frame as a pushed sample rather than a reply. The UI
/// routes on it, so the name is part of the contract and pinned in
/// `tests/fixtures/contract.json` — the day a feed emits, both sides already
/// agree on the word.
pub const EVENT_FIELD: &str = "event";

/// Frozen error vocabulary. Callers branch on these strings, so the set is
/// declared once and proven live by `tests/protocol.rs`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Code {
    BadJson,
    UnknownCmd,
    UnknownFeed,
    UnsupportedProtocol,
    Unimplemented,
    /// The CLI could not reach the daemon at all — distinct from `internal`,
    /// because the fix is to start it, not to file a bug.
    Unreachable,
    Internal,
}

impl Code {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BadJson => "bad_json",
            Self::UnknownCmd => "unknown_cmd",
            Self::UnknownFeed => "unknown_feed",
            Self::UnsupportedProtocol => "unsupported_protocol",
            Self::Unimplemented => "unimplemented",
            Self::Unreachable => "unreachable",
            Self::Internal => "internal",
        }
    }
}

pub const ALL_CODES: [Code; 7] = [
    Code::BadJson,
    Code::UnknownCmd,
    Code::UnknownFeed,
    Code::UnsupportedProtocol,
    Code::Unimplemented,
    Code::Unreachable,
    Code::Internal,
];

/// One connection's view of the server. The lease table and the clipboard are
/// **the daemon's**, not the connection's, so they are shared: a client that
/// vanishes must not keep sampling alive through a table it owns, and a watcher
/// push in one connection must be visible to a panel reading in another.
pub struct Server {
    pub handed_shake: bool,
    pub leases: Arc<Mutex<LeaseTable>>,
    pub clipboard: Arc<Mutex<Clipboard>>,
    pub client_id: u64,
}

impl Default for Server {
    fn default() -> Self {
        Self {
            handed_shake: false,
            leases: Arc::new(Mutex::new(LeaseTable::new())),
            clipboard: Arc::new(Mutex::new(Clipboard::new())),
            client_id: 0,
        }
    }
}

impl Server {
    pub fn new(
        leases: Arc<Mutex<LeaseTable>>,
        clipboard: Arc<Mutex<Clipboard>>,
        client_id: u64,
    ) -> Self {
        Self {
            handed_shake: false,
            leases,
            clipboard,
            client_id,
        }
    }

    pub fn due(&self) -> Vec<(String, u64)> {
        self.leases
            .lock()
            .unwrap()
            .due()
            .into_iter()
            .map(|(f, i)| (f.to_string(), i))
            .collect()
    }

    pub fn leases_is_empty(&self) -> bool {
        self.leases.lock().unwrap().is_empty()
    }

    fn lease(&self, feed: &str, interval: u64) {
        self.leases
            .lock()
            .unwrap()
            .acquire(feed, self.client_id, interval);
    }

    fn release(&self, feed: &str) {
        self.leases.lock().unwrap().release(feed, self.client_id);
    }
}

fn ok(data: serde_json::Value) -> String {
    serde_json::json!({ "ok": true, "data": data }).to_string()
}

fn err(code: Code, msg: impl AsRef<str>) -> String {
    serde_json::json!({
        "ok": false,
        "error": { "code": code.as_str(), "msg": msg.as_ref() }
    })
    .to_string()
}

fn hello(range_lo: u64, range_hi: u64) -> bool {
    range_hi >= PROTO_MIN && range_lo <= PROTO_MAX
}

/// One line in, one line out. Never panics and never disconnects on garbage:
/// a malformed frame gets `bad_json` so the client can correct itself.
pub fn handle_line(line: &str, srv: &mut Server) -> String {
    let req: serde_json::Value = match serde_json::from_str(line.trim()) {
        Ok(v) => v,
        Err(e) => return err(Code::BadJson, e.to_string()),
    };
    let obj = match req.as_object() {
        Some(o) => o,
        None => return err(Code::BadJson, "frame is not a JSON object"),
    };

    if obj.contains_key("hello") {
        let h = match req["hello"].as_u64() {
            Some(h) => h,
            None => return err(Code::BadJson, "hello must be a number"),
        };
        let lo = req["min"].as_u64().unwrap_or(h);
        let hi = req["max"].as_u64().unwrap_or(h);
        if !hello(lo, hi) {
            return err(
                Code::UnsupportedProtocol,
                format!("server speaks {PROTO_MIN}..{PROTO_MAX}, client asked {lo}..{hi}"),
            );
        }
        srv.handed_shake = true;
        return ok(serde_json::json!({ "proto": PROTO_MIN, "feeds": feeds::FEEDS }));
    }

    if !srv.handed_shake {
        return err(
            Code::UnsupportedProtocol,
            "every connection starts with hello",
        );
    }

    if obj.contains_key("cmd") {
        let Some(cmd) = req["cmd"].as_str() else {
            return err(Code::BadJson, "cmd must be a string");
        };
        return match cmd {
            "ping" => ok(serde_json::json!({ "pong": true })),
            "status" => ok(serde_json::json!({
                "proto": PROTO_MIN,
                "feeds": feeds::FEEDS,
                "leases": srv.due().len(),
            })),
            "quit" => ok(serde_json::json!({ "bye": true })),
            feed if feeds::FEEDS.contains(&feed) => match feeds::sample(feed) {
                Ok(v) => ok(v),
                Err(code) => err(code, format!("{feed} is not implemented yet")),
            },
            other => err(Code::UnknownCmd, other),
        };
    }

    if obj.contains_key("lease") {
        let Some(feed) = req["lease"].as_str() else {
            return err(Code::BadJson, "lease must be a string");
        };
        if !feeds::FEEDS.contains(&feed) {
            return err(Code::UnknownFeed, feed);
        }
        let raw = req["interval"].as_u64().unwrap_or(LEASE_DEFAULT_MS);
        let interval = raw.max(LEASE_FLOOR_MS);
        srv.lease(feed, interval);
        return ok(serde_json::json!({ "leased": feed, "interval": interval }));
    }

    if obj.contains_key("release") {
        let Some(feed) = req["release"].as_str() else {
            return err(Code::BadJson, "release must be a string");
        };
        srv.release(feed);
        return ok(serde_json::json!({ "released": feed }));
    }

    if obj.contains_key("action") {
        let Some(feed) = req["action"].as_str() else {
            return err(
                Code::BadJson,
                "action must be a string (the feed it targets)",
            );
        };
        let Some(op) = req["op"].as_str() else {
            return err(Code::BadJson, "an action frame needs a string op");
        };
        let arg = req.get("arg").cloned().unwrap_or(serde_json::Value::Null);
        return match feeds::action(feed, op, arg, &srv.clipboard) {
            Ok(v) => ok(v),
            Err(code) => err(code, format!("{feed} {op}")),
        };
    }

    err(
        Code::BadJson,
        "frame needs hello, cmd, lease, release or action",
    )
}
