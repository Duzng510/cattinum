// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L9 (D-027) — the UI reads state through bindings, never by spawning a
//! command and parsing its text.
//!
//! Scope is `shell/**` source only (QML and the pure `.mjs` helpers): the daemon
//! is allowed to read `/proc` (that is its job), and the compositor config is a
//! different language with different rules. One file is exempt —
//! `shell/lib/dispatch.mjs`, the door for actions — because naming a compositor
//! command is what it exists to do. The screenshot overlay's `mkdir`/`grim`
//! processes are actions, not state polls, and name no command this law guards.
//!
//! Two groups of names, because they carry different risk of collateral:
//! - compositor/audio commands (`hyprctl`, `wpctl`, …) are distinctive, so their
//!   presence anywhere in a UI source line is the violation;
//! - coreutils (`date`, `uptime`, `free`, `top`) are ordinary English words, so
//!   they only count on a line that also holds a spawn primitive.
//!
//! Both groups match on word boundaries: `updatedAt` is not the `date` command.

use crate::checks::safety::executable_line;
use crate::Violation;

const HYPRCTL: &str = concat!("hypr", "ctl");
const WPCTL: &str = concat!("wp", "ctl");
const PACTL: &str = concat!("pac", "tl");
const BRIGHTNESSCTL: &str = concat!("brightness", "ctl");
const PLAYERCTL: &str = concat!("player", "ctl");

/// Distinctive enough that naming them in a widget is already the smell.
const STATE_COMMANDS: &[&str] = &[HYPRCTL, WPCTL, PACTL, BRIGHTNESSCTL, PLAYERCTL];

const DATE: &str = concat!("da", "te");
const UPTIME: &str = concat!("up", "time");
const FREE: &str = concat!("fr", "ee");
const TOP: &str = concat!("to", "p");

/// Common words: only a violation next to a way to run something.
const SHELL_TOOLS: &[&str] = &[DATE, UPTIME, FREE, TOP];

const CREATE_POLL: &str = concat!("create", "Poll");
const SUBPROCESS: &str = concat!("Gio.", "Subprocess");
const SUBPROCESS_NEW: &str = concat!("Subprocess.", "new");
const SPAWN_SYNC: &str = concat!("spawn_command", "line_sync");
const RUN_SYNC: &str = concat!("run", "Sync");
const SPAWN: &str = concat!("spawn", "(");
const EXEC: &str = concat!("exec", "(");
const CHILD_PROCESS: &str = concat!("child_", "process");
/// Quickshell's `Process { … }` (running an argv, `command:` / `running =`).
const QML_PROCESS: &str = concat!("Process", " {");

const SPAWNERS: &[&str] = &[
    CREATE_POLL,
    SUBPROCESS,
    SUBPROCESS_NEW,
    SPAWN_SYNC,
    RUN_SYNC,
    SPAWN,
    EXEC,
    CHILD_PROCESS,
    QML_PROCESS,
];

/// D-027's single exception: the compositor door for actions.
const ACTION_DOOR: &str = concat!("shell/lib/", "dispatch.mjs");

/// The files L9 is allowed to read.
pub fn shell_scope(rel: &str) -> bool {
    if !rel.starts_with("shell/") || rel == ACTION_DOOR {
        return false;
    }
    if rel
        .split('/')
        .any(|part| part == "test" || part == "tests" || part == "fixtures")
    {
        return false; // D-021
    }
    matches!(
        rel.rsplit('.').next().unwrap_or(""),
        "qml" | "mjs" // the QML surfaces and the pure helpers behind them
    )
}

fn word_hit(hay: &str, needle: &str) -> bool {
    let h: Vec<char> = hay.chars().collect();
    let n: Vec<char> = needle.chars().collect();
    if n.is_empty() || h.len() < n.len() {
        return false;
    }
    for i in 0..=(h.len() - n.len()) {
        if h[i..i + n.len()] == n[..] {
            let before_ok =
                i == 0 || !(h[i - 1].is_alphanumeric() || h[i - 1] == '_' || h[i - 1] == '-');
            let after_ok = i + n.len() >= h.len()
                || !(h[i + n.len()].is_alphanumeric()
                    || h[i + n.len()] == '_'
                    || h[i + n.len()] == '-');
            if before_ok && after_ok {
                return true;
            }
        }
    }
    false
}

/// L9 for a single source line. Comments are not calls (D-022).
pub fn l9_violations(line: &str, rel: &str) -> Vec<Violation> {
    if !shell_scope(rel) || !executable_line(rel, line) {
        return Vec::new();
    }
    let mut out = Vec::new();
    for cmd in STATE_COMMANDS {
        if word_hit(line, cmd) {
            out.push(Violation::new(
                "L9",
                rel,
                format!("`{cmd}` is read as state; use the Quickshell service binding"),
            ));
        }
    }
    if SPAWNERS.iter().any(|s| line.contains(s)) {
        for tool in SHELL_TOOLS {
            if word_hit(line, tool) {
                out.push(Violation::new(
                    "L9",
                    rel,
                    format!(
                        "spawning `{tool}` per poll; compute it in-process or lease it \
                         from cattinum-core"
                    ),
                ));
            }
        }
    }
    out
}
