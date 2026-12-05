// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The clipboard the daemon owns (D-053): a RAM-only history, never written to
//! disk, never pushed as an event, never printed.
//!
//! Two boundaries make L7 true by construction rather than by scrubbing. First,
//! the store is read only through an explicit `list`/mutation *reply* — the
//! watcher appends to this struct but the daemon has no path that turns a
//! clipboard change into a pushed `event` frame, so content can never enter the
//! event or log stream the way a leased sample would. Second, every evidence
//! string a capture writes is benign text the harness generated, not whatever the
//! real session held. What stays here is the data plane the panel needs to paint
//! a preview; what must never appear is the clipboard in a log line or an event,
//! which is what [`dispatch`] guarantees by only ever returning a reply.
//!
//! `pin` is the one bit of persistence (D-053: session, not restart): a pinned
//! entry survives the [`CLIPBOARD_CAP`] eviction so a snippet you re-use does not
//! scroll out. It is not protected from an explicit `wipe`, which is the user
//! deliberately emptying the history.

use crate::protocol::Code;
use std::io::Write;
use std::sync::{Arc, Mutex};

/// How many unpinned entries survive; pinned ones are free and persist (D-053).
/// One authoritative source — `dispatch`, the contract and the eviction test all
/// read this constant rather than restating the number, so widening the history is
/// a single deliberate edit.
pub const CLIPBOARD_CAP: usize = 50;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    /// A monotonic id, allocated once and stable across eviction of neighbours,
    /// so `pin`/`delete`/`copy` survive a watcher push that shifts list indices.
    pub id: u64,
    pub text: String,
    pub pinned: bool,
}

/// The daemon-wide clipboard. `entries[0]` is the newest; the head is where a push
/// lands so the panel reads most-recent-first without a sort.
pub struct Clipboard {
    entries: Vec<Entry>,
    next_id: u64,
    cap: usize,
    /// The `CATTINUM_CLIPBOARD` van. Off means this process never copies out to the
    /// real clipboard — a plain `bin/cattinum ui` run must not hijack the session.
    enabled: bool,
}

impl Clipboard {
    pub fn new() -> Self {
        Self {
            entries: Vec::new(),
            next_id: 1,
            cap: CLIPBOARD_CAP,
            enabled: false,
        }
    }

    /// Test seam: a smaller cap lets the eviction law be proven without pushing
    /// fifty entries; production uses [`Clipboard::new`].
    pub fn with_cap(cap: usize) -> Self {
        let mut c = Self::new();
        c.cap = cap;
        c
    }

    pub fn set_enabled(&mut self, on: bool) {
        self.enabled = on;
    }

    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    /// A new selection lands at the head. Re-copying the current newest item is a
    /// no-op (the watcher fires per selection-owner change, and an unchanged top
    /// row twice is noise). Empty text is ignored. Then trim: drop the oldest
    /// unpinned entries until no more than `cap` unpinned remain — pinned survive.
    pub fn push(&mut self, text: &str) -> Option<u64> {
        if text.is_empty() {
            return None;
        }
        if let Some(head) = self.entries.first() {
            if !head.pinned && head.text == text {
                return Some(head.id);
            }
        }
        let id = self.next_id;
        self.next_id += 1;
        self.entries.insert(
            0,
            Entry {
                id,
                text: text.to_string(),
                pinned: false,
            },
        );
        self.trim();
        Some(id)
    }

    fn trim(&mut self) {
        let mut unpinned = self.entries.iter().filter(|e| !e.pinned).count();
        if unpinned <= self.cap {
            return;
        }
        // Walk from the oldest (back) and drop unpinned until the count fits.
        let mut i = self.entries.len();
        while i > 0 && unpinned > self.cap {
            i -= 1;
            if !self.entries[i].pinned {
                self.entries.remove(i);
                unpinned -= 1;
            }
        }
    }

    pub fn toggle_pin(&mut self, id: u64) -> bool {
        match self.entries.iter_mut().find(|e| e.id == id) {
            Some(e) => {
                e.pinned = !e.pinned;
                true
            }
            None => false,
        }
    }

    pub fn delete(&mut self, id: u64) -> bool {
        let before = self.entries.len();
        self.entries.retain(|e| e.id != id);
        self.entries.len() != before
    }

    /// Clears the whole history, pinned included — the user asking for a fresh
    /// start, distinct from the automatic eviction that respects pins.
    pub fn wipe(&mut self) -> usize {
        let removed = self.entries.len();
        self.entries.clear();
        removed
    }

    pub fn copy_text(&self, id: u64) -> Option<String> {
        self.entries
            .iter()
            .find(|e| e.id == id)
            .map(|e| e.text.clone())
    }

    pub fn view(&self) -> serde_json::Value {
        serde_json::json!({
            "items": self.entries.iter().map(|e| serde_json::json!({
                "id": e.id,
                "text": e.text,
                "pinned": e.pinned,
            })).collect::<Vec<_>>(),
            "cap": self.cap,
            "count": self.entries.len(),
        })
    }
}

impl Default for Clipboard {
    fn default() -> Self {
        Self::new()
    }
}

/// The clipboard half of `feeds::action` (T024 seam). Every op answers with a
/// reply carrying the post-op view, so the panel re-paints from one round-trip;
/// the only op with an extra field is `copy`, which reports whether the daemon
/// actually ran `wl-copy`. An unknown op the feed does not speak is `unknown_cmd`;
/// a missing/mis-typed argument is `bad_json` — the same codes the parser already
/// speaks, so this turn-on adds no code to the frozen vocabulary.
pub fn dispatch(
    clip: &Arc<Mutex<Clipboard>>,
    op: &str,
    arg: serde_json::Value,
) -> Result<serde_json::Value, Code> {
    match op {
        "list" => Ok(clip.lock().unwrap().view()),
        "push" => {
            let text = arg.as_str().ok_or(Code::BadJson)?;
            let mut c = clip.lock().unwrap();
            c.push(text);
            Ok(c.view())
        }
        "pin" => {
            let id = arg.as_u64().ok_or(Code::BadJson)?;
            let mut c = clip.lock().unwrap();
            c.toggle_pin(id);
            Ok(c.view())
        }
        "delete" => {
            let id = arg.as_u64().ok_or(Code::BadJson)?;
            let mut c = clip.lock().unwrap();
            c.delete(id);
            Ok(c.view())
        }
        "wipe" => {
            let mut c = clip.lock().unwrap();
            c.wipe();
            Ok(c.view())
        }
        "copy" => {
            let id = arg.as_u64().ok_or(Code::BadJson)?;
            // Read the text and the van under the lock, then drop it before the
            // blocking spawn so a slow `wl-copy` never holds the clipboard shut.
            let (enabled, text) = {
                let c = clip.lock().unwrap();
                (c.is_enabled(), c.copy_text(id))
            };
            let mut view = clip.lock().unwrap().view();
            let copied = match (enabled, text) {
                (true, Some(text)) => run_wl_copy(&text).is_ok(),
                _ => false,
            };
            view["copied"] = serde_json::json!(copied);
            Ok(view)
        }
        _ => Err(Code::UnknownCmd),
    }
}

/// Pipe `text` to `wl-copy`. The daemon (not the UI) runs it, so L9 holds; and it
/// only runs behind the van, so a dev process never overwrites the user's session.
fn run_wl_copy(text: &str) -> std::io::Result<()> {
    let mut child = std::process::Command::new("wl-copy")
        .stdin(std::process::Stdio::piped())
        .spawn()?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(text.as_bytes())?;
    }
    child.wait()?;
    Ok(())
}
