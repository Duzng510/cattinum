// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L10 (T013, re-derived for QML in T093) — panel windows are addressed by a
//! closed set of names, and no source writes a window's visibility imperatively.
//!
//! The AGS law guarded a registry class (`Astal.Window`); in QML every surface
//! legitimately starts its own `PanelWindow`, so the class is no longer the
//! boundary. What can still go wrong is a name:
//!
//!  1. **Closed name set.** Every string literal handed to
//!     `ShellState.openPanel(…)` / `togglePanel(…)` must match a name the tree
//!     itself renders: a `panelName: "x"` declaration, or the
//!     `ShellState.panel === "x"` comparison a bespoke overlay gates on. The set
//!     is collected from the sources (`panel_names`), never typed here.
//!  2. **Declarative visibility.** QML shows windows through bindings
//!     (`visible: expr`) and state through `ShellState`; an imperative
//!     `something.visible = …` assignment is the shape the registry existed to
//!     forbid, and stays forbidden.
//!
//! Scope, comment and fixture exemptions are shared with L9 (`shell_scope`,
//! `executable_line`).

use crate::checks::safety::executable_line;
use crate::checks::spawn::shell_scope;
use crate::Violation;

fn is_ident(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

/// Read the string literal that starts at `chars[j]` (a quote), if it is one.
fn literal_at(chars: &[char], j: usize) -> Option<String> {
    let quote = *chars.get(j)?;
    if quote != '"' && quote != '\'' {
        return None;
    }
    let mut k = j + 1;
    while k < chars.len() && chars[k] != quote && chars[k] != '\n' {
        k += 1;
    }
    if k >= chars.len() || chars[k] != quote {
        return None;
    }
    Some(chars[j + 1..k].iter().collect())
}

/// Position after `needle` in `chars`, matching at a token boundary.
fn find_token(chars: &[char], needle: &str, from: usize) -> Option<usize> {
    let n: Vec<char> = needle.chars().collect();
    let mut i = from;
    while i + n.len() <= chars.len() {
        if chars[i..i + n.len()] == n[..] {
            let before_ok = i == 0 || !is_ident(chars[i - 1]);
            let after = i + n.len();
            let after_ok = after >= chars.len() || !is_ident(chars[after]);
            if before_ok && after_ok {
                return Some(i + n.len());
            }
        }
        i += 1;
    }
    None
}

/// Names this text renders panels under: `panelName: "x"` and
/// `ShellState.panel === "x"`. Comments are prose (D-022).
pub fn panel_names(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut in_block = false;
    for raw in text.lines() {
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
        let t = raw.trim_start();
        if t.starts_with("//") {
            continue;
        }
        let line = match raw.find("//") {
            Some(at) => &raw[..at],
            None => raw,
        };
        let chars: Vec<char> = line.chars().collect();
        for marker in ["panelName", "ShellState.panel"] {
            let mut from = 0;
            while let Some(after) = find_token(&chars, marker, from) {
                from = after;
                let mut j = after;
                while j < chars.len() && chars[j].is_whitespace() {
                    j += 1;
                }
                if marker == "panelName" {
                    if chars.get(j) != Some(&':') {
                        continue;
                    }
                    j += 1;
                } else {
                    // `===` after the comparison
                    if !(chars.get(j) == Some(&'=') && chars.get(j + 1) == Some(&'=')) {
                        continue;
                    }
                    while j < chars.len() && chars[j] == '=' {
                        j += 1;
                    }
                }
                while j < chars.len() && chars[j].is_whitespace() {
                    j += 1;
                }
                if let Some(name) = literal_at(&chars, j) {
                    out.push(name);
                }
            }
        }
    }
    out.sort();
    out.dedup();
    out
}

/// A literal passed to `openPanel(` / `togglePanel(` anywhere in the line.
fn opened_names(line: &str) -> Vec<String> {
    let chars: Vec<char> = line.chars().collect();
    let mut out = Vec::new();
    for call in ["openPanel(", "togglePanel("] {
        let mut from = 0;
        while let Some(after) = find_token(&chars, &call[..call.len() - 1], from) {
            from = after;
            let mut j = after;
            while j < chars.len() && chars[j].is_whitespace() {
                j += 1;
            }
            if chars.get(j) != Some(&'(') {
                continue;
            }
            j += 1;
            while j < chars.len() && chars[j].is_whitespace() {
                j += 1;
            }
            if let Some(name) = literal_at(&chars, j) {
                out.push(name);
            }
        }
    }
    out
}

/// `.visible = value` (an assignment), not `.visible == / === / != value`.
fn assigns_visibility(line: &str) -> bool {
    let chars: Vec<char> = line.chars().collect();
    let needle: Vec<char> = ".visible".chars().collect();
    if chars.len() < needle.len() {
        return false;
    }
    for i in 0..=(chars.len() - needle.len()) {
        if chars[i..i + needle.len()] != needle[..] {
            continue;
        }
        let mut j = i + needle.len();
        while j < chars.len() && chars[j].is_whitespace() {
            j += 1;
        }
        if j >= chars.len() || chars[j] != '=' {
            continue;
        }
        // `==`, `===`, `!=`, `>=`, `<=` are reads, not writes
        let next = chars.get(j + 1).copied();
        if matches!(next, Some('=') | Some('!') | Some('>')) {
            continue;
        }
        // `visible: …` bindings never reach this scan; only a dot can.
        return true;
    }
    false
}

/// L10 for one whole source file. `known` is the repository's rendered panel
/// name set (usually from [`panel_names`] over every in-scope file).
pub fn l10_violations(rel: &str, text: &str, known: &[String]) -> Vec<Violation> {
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
        for name in opened_names(line) {
            if !known.iter().any(|k| k == &name) {
                out.push(Violation::new(
                    "L10",
                    rel,
                    format!(
                        "line {}: `{name}` is opened but no surface renders it \
                         (no `panelName: \"{name}\"` / `ShellState.panel === \"{name}\"`)",
                        i + 1
                    ),
                ));
            }
        }
        if assigns_visibility(line) {
            out.push(Violation::new(
                "L10",
                rel,
                format!(
                    "line {}: window visibility is a binding (`visible: expr`) driven by \
                     ShellState, never an imperative `.visible =` write",
                    i + 1
                ),
            ));
        }
    }
    out
}
