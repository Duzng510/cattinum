// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L-E1 (D-020): the rules that make a captured frame count as evidence.
//! A file that merely claims PASS is worth nothing if nobody can tell which
//! state it shows, whether it was taken alone, or whether it leaked the machine.

use crate::checks::safety::secret_violations;
use crate::Violation;
use std::path::{Path, PathBuf};

const STAGES: [&str; 6] = ["S0", "S1", "S2", "S3", "S4", "S5"];
const EXTENSIONS: [&str; 2] = ["png", "txt"];
const SHA_LEN: usize = 64;

fn is_evidence(path: &Path) -> bool {
    path.starts_with("docs/evidence")
}

/// `<stage>-T<3 digits>-<slug>`, slug limited to lowercase alphanumerics and dashes.
fn name_problem(stem: &str) -> Option<String> {
    let mut parts = stem.splitn(3, '-');
    let stage = parts.next().unwrap_or("");
    if !STAGES.contains(&stage) {
        return Some(format!(
            "name must start with a stage {} but got `{stage}`",
            STAGES.join("|")
        ));
    }
    let task = parts.next().unwrap_or("");
    let rest = task.strip_prefix('T').unwrap_or("");
    if task.is_empty() || rest.len() != 3 || !rest.chars().all(|c| c.is_ascii_digit()) {
        return Some(format!(
            "second segment must be a task id like T004 but got `{task}`"
        ));
    }
    match parts.next() {
        None | Some("") => Some("name must end with a description of what the frame shows".into()),
        Some(slug) => {
            if slug
                .chars()
                .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
            {
                None
            } else {
                Some(format!("slug `{slug}` must be lowercase kebab-case"))
            }
        }
    }
}

fn hex64_tokens(text: &str) -> Vec<String> {
    text.split_whitespace()
        .map(|w| w.trim_matches(|c: char| !(c.is_ascii_hexdigit() || c == '-')))
        .filter(|w| w.len() == SHA_LEN && w.chars().all(|c| c.is_ascii_hexdigit()))
        .map(str::to_string)
        .collect()
}

/// Naming and pairing. Needs only the tracked path list.
pub fn naming_violations(files: &[PathBuf]) -> Vec<Violation> {
    let mut out = Vec::new();
    for f in files {
        if !is_evidence(f) {
            continue;
        }
        let rel = f.to_string_lossy().replace('\\', "/");
        let name = f
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_default();
        if name.starts_with('.') {
            continue; // .gitkeep and friends
        }
        let ext = f
            .extension()
            .map(|e| e.to_string_lossy().to_string())
            .unwrap_or_default();
        if !EXTENSIONS.contains(&ext.as_str()) {
            out.push(Violation::new(
                "L-E1",
                &rel,
                "evidence files must be .png or .txt (captured frame and its log)",
            ));
            continue;
        }
        let stem = name.trim_end_matches(&format!(".{ext}"));
        if let Some(problem) = name_problem(stem) {
            out.push(Violation::new(
                "L-E1",
                &rel,
                format!("name must be <stage>-<TNNN>-<what it shows>: {problem}"),
            ));
        }
        if ext == "png" {
            let mate = format!("{stem}.txt");
            if !files.iter().any(|o| {
                o.parent() == f.parent()
                    && o.file_name()
                        .map(|n| n.to_string_lossy() == mate)
                        .unwrap_or(false)
            }) {
                out.push(Violation::new(
                    "L-E1",
                    &rel,
                    "a captured .png needs a sibling .txt with the same stem, or nobody knows which state it shows",
                ));
            }
        }
    }
    out
}

/// Content rules: two hashes in one log must differ, and the log must not
/// carry machine identity (L6).
pub fn content_violations(root: &Path, txt_files: &[PathBuf]) -> Vec<Violation> {
    let mut out = Vec::new();
    for f in txt_files {
        if !is_evidence(f) {
            continue;
        }
        let rel = f.to_string_lossy().replace('\\', "/");
        let text = match std::fs::read_to_string(root.join(f)) {
            Ok(t) => t,
            Err(e) => {
                out.push(Violation::new("L-E1", &rel, format!("unreadable log: {e}")));
                continue;
            }
        };
        let hashes = hex64_tokens(&text);
        if hashes.len() >= 2 && hashes.iter().all(|h| h == &hashes[0]) {
            out.push(Violation::new(
                "L-E1",
                &rel,
                "identical sha256 for the two states — the capture contains no subject (D-010)",
            ));
        }
        out.extend(secret_violations(&text, &rel));
    }
    out
}
