// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L11 (T011, re-derived for QML in T093) — a UI refresh loop must compare the
//! state it publishes, not a serialisation of it.
//!
//! The AGS law guarded a frozen gnim binding (`{snap()}` instead of `{snap}`).
//! QML property bindings cannot freeze the same way, but the bar's poll kept
//! the adjacent smell: `JSON.stringify(next) !== JSON.stringify(pills)` decides
//! whether to publish. That answers "did the text change", not "did the state
//! change" — key order, `undefined`, and functions all move under it — and it
//! allocates the whole tree on every 250 ms tick to do so.
//!
//! The law forbids the comparator shape, not serialisation itself: the wire
//! protocol in `shell/lib/protocol.mjs` legitimately `JSON.stringify`s a line
//! it sends. A serialisation used *in a comparison* is the smell.

use crate::checks::safety::executable_line;
use crate::checks::spawn::shell_scope;
use crate::Violation;

const SERIALISE: &str = concat!("JSON.", "stringify");

fn compares(line: &str) -> bool {
    line.contains("==") || line.contains("!=")
}

/// L11 for one whole source file.
pub fn l11_violations(rel: &str, text: &str) -> Vec<Violation> {
    if !shell_scope(rel) {
        return Vec::new();
    }
    let mut out = Vec::new();
    let mut in_block = false;
    for (i, raw) in text.lines().enumerate() {
        if in_block {
            if raw.contains("*/") {
                in_block = false;
            }
            continue;
        }
        if raw.trim_start().starts_with("/*") && !raw.contains("*/") {
            in_block = true;
            continue;
        }
        if !executable_line(rel, raw) {
            continue;
        }
        let line = match raw.find("//") {
            Some(at) => &raw[..at],
            None => raw,
        };
        if line.contains(SERIALISE) && compares(line) {
            out.push(Violation::new(
                "L11",
                rel,
                format!(
                    "line {}: serialising state to detect a refresh hides field changes; \
                     compare the fields in a pure helper in shell/lib and test it",
                    i + 1
                ),
            ));
        }
    }
    out
}
