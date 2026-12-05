// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::clipboard::{self, Clipboard};
use crate::protocol::Code;
use crate::search;
use std::sync::{Arc, Mutex};

/// The five gaps libastal does not cover (D-004), measured against the GIR list
/// in `docs/AGENTS.md` baseline. Each becomes real in the stage the spec assigns
/// (S5/T039 turned `sysinfo` on); until then a sample is an honest
/// `unimplemented`, never a fake number.
pub const FEEDS: [&str; 5] = ["sysinfo", "screentime", "clipboard", "launcher", "gamma"];

/// The feeds that answer the `action` frame, each with the op vocabulary it
/// accepts. T025 turns clipboard on and T026 turns launcher's file-search on. Adding a
/// feed without telling `tests/fixtures/contract.json` (and `ui/lib/contract.ts`)
/// reddens `tests/contract.rs` and the UI half of the same fixture.
pub const ACTIONS: [(&str, &[&str]); 2] = [
    (
        "clipboard",
        &["list", "pin", "delete", "wipe", "copy", "push"],
    ),
    ("launcher", &["search"]),
];

pub fn sample(feed: &str) -> Result<serde_json::Value, Code> {
    match feed {
        // S5 / T039 (D-064): `sysinfo` go-live — real numbers from /proc +
        // /sys, `null` when a sensor is unavailable. The remaining feeds keep
        // their honest gap until their own stage.
        "sysinfo" => Ok(crate::sysinfo::sample_live()),
        f if FEEDS.contains(&f) => Err(Code::Unimplemented),
        _ => Err(Code::UnknownFeed),
    }
}

/// A parameterised request against a named feed. Distinct from [`sample`] (a
/// stateless read for a lease): an action carries an `op` and an optional `arg`,
/// and may mutate. The daemon's clipboard lives in the shared [`Clipboard`], so
/// it is threaded here rather than reconstructed per call — a watcher in one
/// thread and a panel in another must see the same history. The launcher's search is
/// stateless (it walks the root-set per query), so it needs no shared struct. An unknown
/// feed is `unknown_feed`; a feed that is known but not action-ized yet (`gamma`) is
/// `unimplemented`; an op outside the feed's own vocabulary is left to the feed to answer
/// (`unknown_cmd`), and a malformed frame (`bad_json`).
pub fn action(
    feed: &str,
    op: &str,
    arg: serde_json::Value,
    clipboard: &Arc<Mutex<Clipboard>>,
) -> Result<serde_json::Value, Code> {
    if !FEEDS.contains(&feed) {
        return Err(Code::UnknownFeed);
    }
    match feed {
        "clipboard" => clipboard::dispatch(clipboard, op, arg),
        "launcher" => search::dispatch(op, arg),
        _ => Err(Code::Unimplemented),
    }
}
