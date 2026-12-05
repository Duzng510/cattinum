// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::Violation;
use std::path::{Path, PathBuf};

/// Only these licenses may enter the repo (D-002).
const ALLOWED: &[&str] = &[
    "OFL-1.1",
    "CC0-1.0",
    "Apache-2.0",
    "MIT",
    "AGPL-3.0-or-later",
];

/// Name fragments that belong to serpantinum and may never be shipped —
/// measured from upstream's tree (logo, pushy gifs, tessdata, brand strings).
const BANNED: &[&str] = &["logo.svg", "pushy", "traineddata", "serpantinum", "matugen"];

const BINARY_ASSET_EXT: &[&str] = &[
    "png",
    "jpg",
    "jpeg",
    "gif",
    "svg",
    "wav",
    "mp3",
    "ttf",
    "otf",
    "woff",
    "woff2",
    "frag",
    "vert",
    "traineddata",
    "mo",
    "po",
    "blend",
    "glb",
];

fn is_binary_asset(path: &Path) -> bool {
    match path.extension().map(|e| e.to_string_lossy().to_string()) {
        Some(ext) => BINARY_ASSET_EXT.contains(&ext.as_str()),
        None => false,
    }
}

/// LA3 — two halves on purpose (D-019):
/// - the **ban** on serpantinum asset names applies to every tracked path;
/// - the **provenance ledger** is required only under `assets/**`, where
///   third-party resources live. Evidence frames belong to L-E1 instead.
pub fn violations(files: &[PathBuf], manifest_text: &str) -> Vec<Violation> {
    let mut out = Vec::new();
    for f in files {
        let rel = f.to_string_lossy().replace('\\', "/");
        if BANNED
            .iter()
            .any(|b| rel.ends_with(b) || rel.contains(&format!("/{b}")))
        {
            out.push(Violation::new(
                "LA3",
                &rel,
                "file name matches the serpantinum banned list (D-002: no upstream assets)",
            ));
            continue;
        }
        if !rel.starts_with("assets/") || !is_binary_asset(f) {
            continue; // assets/.gitkeep, evidence, docs
        }
        let needle = format!("| {rel} ");
        match manifest_text.lines().find(|l| l.contains(&needle)) {
            None => out.push(Violation::new(
                "LA3",
                &rel,
                "not declared in docs/ASSET_SOURCES.md",
            )),
            Some(line) if !ALLOWED.iter().any(|lic| line.contains(lic)) => {
                out.push(Violation::new(
                    "LA3",
                    &rel,
                    format!("declared license is not in {ALLOWED:?}: {line}"),
                ))
            }
            Some(_) => {}
        }
    }
    out
}
