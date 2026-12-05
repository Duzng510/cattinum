// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Machine-checked repository laws for Cattinum (spec §6).
//!
//! A law is a function returning violations, never a repair. A check that
//! cannot see the tree fails loudly instead of passing on an empty file list.

use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Violation {
    pub law: &'static str,
    pub file: String,
    pub detail: String,
}

impl Violation {
    pub fn new(law: &'static str, file: impl Into<String>, detail: impl Into<String>) -> Self {
        Self {
            law,
            file: file.into(),
            detail: detail.into(),
        }
    }
}

/// Repository root = the directory that contains `crates/`.
pub fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .and_then(|p| p.parent())
        .expect("laws crate must live in <repo>/crates/laws")
        .to_path_buf()
}

/// Tracked paths, relative to the repo root, from `git ls-files`.
/// Err (not an empty Vec) when git is missing or reports nothing: a law that
/// silently sees zero files is a law that passes by accident.
pub fn tracked_files(root: &Path) -> Result<Vec<PathBuf>, String> {
    let out = Command::new("git")
        .args(["-C", &root.display().to_string(), "ls-files", "-z"])
        .output()
        .map_err(|e| format!("git unavailable: {e}"))?;
    if !out.status.success() {
        return Err("`git ls-files` exited non-zero".into());
    }
    let mut files: Vec<PathBuf> = String::from_utf8_lossy(&out.stdout)
        .split('\0')
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .collect();
    files.sort();
    if files.is_empty() {
        return Err("`git ls-files` reported no tracked files".into());
    }
    Ok(files)
}

pub fn read(root: &Path, rel: &Path) -> Result<String, String> {
    std::fs::read_to_string(root.join(rel)).map_err(|e| format!("{}: {e}", rel.display()))
}

pub mod checks;
