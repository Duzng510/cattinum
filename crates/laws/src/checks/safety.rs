// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L1, L2, L3, L5, L6 — the laws that keep this repo away from the running
//! desktop and keep a public repo free of machine identity.
//!
//! Two rules of construction, both learned the hard way in this project:
//!
//! 1. **Per line, code files only** (D-016). Documentation that describes a law
//!    must not be able to trip it.
//! 2. **Needles are assembled at runtime, including inside the comparisons.**
//!    This file is itself a code file, so a literal `"pkill"` or even a literal
//!    `"kill "` used as a pattern would be found by the scanner, and the gate
//!    would fail on the law's own source. `concat!` keeps the string in the
//!    binary and out of the text.

use crate::Violation;
use std::path::Path;

const PKILL: &str = concat!("pk", "ill");
const KILLALL: &str = concat!("kill", "all");
const KILL_CMD: &str = concat!("Command::new(\"kil", "l\")");
const KILL_SP: &str = concat!("kil", "l ");
const KILL_PAREN: &str = concat!("kil", "l(");
const OWN_CHILD_KILL: &str = concat!(".ki", "ll()");
const PIDFILE_HINT: &str = concat!("pid", "file");
const SYSTEMCTL: &str = concat!("system", "ctl");
const QUICKSHELL: &str = concat!("quick", "shell");
const DAEMON_START: &str = concat!("serpanti", "numd start");
const DAEMON_STOP: &str = concat!("serpanti", "numd stop");
const OUR_DAEMON: &str = concat!("serpanti", "num-audio");

const SINK_NAME: &str = concat!("Serp", "antinum");
const LOOPBACK: &str = concat!("create-nod", "e loopback");
const LOOPBACK_MODULE: &str = concat!("module-lo", "opback");

const SUDO: &str = concat!("sud", "o ");
const PACMAN_INSTALL: &str = concat!("pacman -", "S");
const CURL_PIPE: &str = concat!("curl ", "http");

const FORBIDDEN: &[&str] = &[
    concat!(".config/", "ags"),
    concat!(".config/hypr/", "hyprland.conf"),
    concat!(".config/", "serpantinum"),
    concat!("/usr/local/", "bin"),
    concat!("/etc/", "pam.d"),
    "wayland-sessions",
];
const WRITE_VERBS: &[&str] = &[
    "fs::write",
    "File::create",
    "write_file",
    "install -D",
    ">>",
    concat!("cp", " "),
    concat!("mv", " "),
];
const HOME_ABS: &str = concat!("/hom", "e/");

const TOKEN_PREFIX: &str = concat!("gho", "_");
/// Real key material always opens with dash armor on the same line as the words
/// (D-023); the words alone are how a public repo *describes* this law.
const PEM_ARMOR: &str = concat!("-----", "BEGIN ");
const PRIVATE_KEY: &str = concat!("PRIVATE", " KEY");

/// The set the code laws are allowed to read (D-016), minus the law fixtures
/// themselves (D-021): a negative test contains the forbidden string on purpose,
/// and pretending otherwise would mean writing fixtures that hide their intent.
pub fn code_file(path: &Path) -> bool {
    let rel = path.to_string_lossy().replace('\\', "/");
    if rel
        .split('/')
        .any(|part| part == "tests" || part == "test" || part == "fixtures")
    {
        return false;
    }
    if rel.starts_with("bin/") || rel.starts_with("tools/") {
        return true;
    }
    matches!(
        path.extension()
            .map(|e| e.to_string_lossy().to_string())
            .as_deref(),
        Some("rs")
            | Some("ts")
            | Some("tsx")
            | Some("css")
            | Some("conf")
            | Some("sh")
            | Some("qml")
            | Some("mjs")
    )
}

/// Rule of construction 3 (D-022): a comment is not a call. The law forbids
/// *doing* something to the live session, and a line that only describes it
/// cannot do anything — including the lines in this file, which must be able to
/// name the patterns they scan for. `rel` decides the marker, because each
/// language in the repo comments differently.
pub fn executable_line(rel: &str, line: &str) -> bool {
    let t = line.trim_start();
    if t.is_empty() {
        return false;
    }
    let ext = rel.rsplit('.').next().unwrap_or("");
    let markers: &[&str] = match ext {
        "sh" => &["#"],
        "conf" => &["--"],
        "css" => &["/*", "*/", "*"],
        "rs" | "ts" | "tsx" | "js" | "jsx" | "mjs" | "qml" => &["//", "/*", "*/", "*"],
        // Anything else gets no exemption: the law stays strict where we have
        // not argued for a comment syntax.
        _ => &[],
    };
    !markers.iter().any(|m| t.starts_with(m))
}

/// L1 / L3 / L5 — calls and identities that would reach outside this project.
/// `line` is a single source line.
pub fn call_violations(line: &str, path: &str) -> Vec<Violation> {
    let mut out = Vec::new();

    // L1: process control we do not own.
    if line.contains(PKILL) || line.contains(KILLALL) || line.contains(KILL_CMD) {
        out.push(Violation::new(
            "L1",
            path,
            "killing by name is forbidden; stop only what our own pidfile recorded",
        ));
    }
    if line.contains(SYSTEMCTL) {
        out.push(Violation::new("L1", path, "no unit control on the host"));
    }
    for foreign in [QUICKSHELL, DAEMON_START, DAEMON_STOP, OUR_DAEMON] {
        if line.contains(foreign) {
            out.push(Violation::new(
                "L1",
                path,
                "the live session's services are not ours to drive",
            ));
        }
    }
    // A bare shell `kill $something` is only allowed when the line names a
    // pidfile; `.kill()` on a child handle we spawned ourselves is our own.
    if (line.contains(KILL_SP) || line.contains(KILL_PAREN))
        && !line.contains(PKILL)
        && !line.contains(OWN_CHILD_KILL)
        && !line.to_lowercase().contains(PIDFILE_HINT)
    {
        out.push(Violation::new(
            "L1",
            path,
            "kill without a recorded pidfile could hit a foreign process",
        ));
    }

    // L3: the live session already owns that output node.
    for sink in [SINK_NAME, LOOPBACK, LOOPBACK_MODULE] {
        if line.contains(sink) {
            out.push(Violation::new("L3", path, "no second PipeWire sink"));
        }
    }

    // L5: nothing here escalates or installs.
    for esc in [SUDO, PACMAN_INSTALL, CURL_PIPE] {
        if line.contains(esc) {
            out.push(Violation::new(
                "L5",
                path,
                "print the command for the user instead of running it",
            ));
        }
    }
    out
}

/// L2 — a write targeting a path outside the repo and our own dirs.
pub fn path_violations(line: &str, path: &str) -> Vec<Violation> {
    let mut out = Vec::new();
    if !WRITE_VERBS.iter().any(|w| line.contains(w)) {
        return out;
    }
    for f in FORBIDDEN {
        if line.contains(f) {
            out.push(Violation::new(
                "L2",
                path,
                format!("write targets forbidden path `{f}` (reopened only by an S5 PR)"),
            ));
        }
    }
    if line.contains(HOME_ABS) && !line.contains(&format!("{}<", HOME_ABS)) {
        out.push(Violation::new(
            "L2",
            path,
            "write targets an absolute home path — use $HOME at runtime",
        ));
    }
    out
}

/// L6 — shape matching, so the law never fires on the words that describe it.
pub fn secret_violations(text: &str, path: &str) -> Vec<Violation> {
    let mut out = Vec::new();

    if let Ok(home) = std::env::var("HOME") {
        if home.len() > 4 && text.contains(&home) {
            out.push(Violation::new(
                "L6",
                path,
                "absolute home path committed into a public repo",
            ));
        }
    }
    if let Ok(user) = std::env::var("USER") {
        if user.len() > 2
            && (text.contains(&format!("{user}@")) || text.contains(&format!("home/{user}")))
        {
            out.push(Violation::new("L6", path, "local username"));
        }
    }
    if let Ok(host) = std::env::var("HOSTNAME") {
        if host.len() > 3 && text.contains(&host) {
            out.push(Violation::new("L6", path, "machine hostname"));
        }
    }
    for word in text.split_whitespace() {
        let clean = word.trim_matches(|c: char| !(c.is_ascii_alphanumeric() || c == '_'));
        if let Some(rest) = clean.strip_prefix(TOKEN_PREFIX) {
            if rest.len() >= 36 && rest.chars().all(|c| c.is_ascii_alphanumeric()) {
                out.push(Violation::new("L6", path, "GitHub token shape"));
                break;
            }
        }
    }
    // PEM armor is what makes this a key and not a sentence about keys; the body
    // under it is what makes it worth leaking (D-023).
    if text.lines().zip(text.lines().skip(1)).any(|(head, body)| {
        head.contains(PEM_ARMOR) && head.contains(PRIVATE_KEY) && is_pem_body(body)
    }) {
        out.push(Violation::new("L6", path, "private key material"));
    }
    for ip in ipv4_shapes(text) {
        out.push(Violation::new(
            "L6",
            path,
            format!("public IPv4 `{ip}` — location data belongs on the machine, not in git"),
        ));
    }
    out
}

/// A PEM body is one unbroken run of base64, 64 characters per line in practice.
/// Prose about this law never looks like that, which is why the header alone is
/// not enough to call something a key.
fn is_pem_body(line: &str) -> bool {
    let t = line.trim();
    t.len() >= 40
        && t.chars()
            .all(|c| c.is_ascii_alphanumeric() || "+/=".contains(c))
}

fn looks_like_ipv4(chunk: &str) -> bool {
    let parts: Vec<&str> = chunk.split('.').collect();
    parts.len() == 4
        && parts
            .iter()
            .all(|p| !p.is_empty() && p.len() <= 3 && p.parse::<u8>().is_ok())
        && chunk != "127.0.0.1"
        && chunk != "0.0.0.0"
}

fn ipv4_shapes(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let mut found = Vec::new();
    let mut i = 0;
    while i < chars.len() {
        if chars[i].is_ascii_digit() {
            let prev_ok = i == 0 || !(chars[i - 1].is_alphabetic() || chars[i - 1] == '.');
            let mut j = i;
            while j < chars.len() && (chars[j].is_ascii_digit() || chars[j] == '.') {
                j += 1;
            }
            let next_ok = j >= chars.len() || !chars[j].is_alphabetic();
            let chunk: String = chars[i..j].iter().collect();
            let chunk = chunk.trim_matches('.');
            if prev_ok && next_ok && looks_like_ipv4(chunk) {
                found.push(chunk.to_string());
            }
            i = j;
        } else {
            i += 1;
        }
    }
    found
}
