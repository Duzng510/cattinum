// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The file search behind the launcher's `search` action (T026, D-056).
//!
//! This is a stateless read, so it lives on the daemon side (the UI may not spawn or
//! touch the filesystem, L9) but needs no `Server` field: each query walks the
//! configured root-set, matches file names, and returns. Three properties are load-
//! bearing rather than incidental, and each is pinned by `tests/search.rs`:
//!
//! * **Bounded** — the scan stops at [`MAX_SCANNED`] entries and the reply at
//!   [`MAX_RESULTS`] hits. The caps come from the spec §1 measurements (a `~/dev` scan
//!   cost 40 ms / 11 k entries, `~/.local` 613 ms / 40 k), not a guessed number: they
//!   let the fast roots finish whole while a runaway root-set is cut well before the
//!   613 ms case. Every tunable has one home — these two consts.
//! * **Deterministic** — a directory's entries are sorted before descending, so when a
//!   cap truncates the walk it always truncates the same subtree, and the hits are
//!   sorted by (name, path) before `MAX_RESULTS`. A repeat query on the same tree is
//!   byte-for-byte the same list; no wall-clock, so the capture scene cannot be flaky.
//! * **Root-confined** — a symlink is neither descended nor matched (`DirEntry::file_type`
//!   does not follow the link), so the walk can never escape the root-set into a tree
//!   the config did not name (e.g. `~/.local/share` reached through a link).
//!
//! An empty query returns no files: the idle launcher shows ranked apps (client-side)
//! and stays off the filesystem until there is something to search for, which is the
//! "scan only runs on typing, never on the idle path" AC proven live in the T030 perf scene.

use crate::protocol::Code;
use std::path::{Path, PathBuf};

/// Upper bound on filesystem entries examined per query. Derived from spec §1: comfortably
/// above the measured `~/dev` (11 k) and `~/.config` (12.9 k) full scans, below `~/.local`
/// (40 k), so ordinary roots finish whole and a mis-set root-set is cut near 300 ms.
pub const MAX_SCANNED: usize = 20_000;
/// Upper bound on hits returned, keeping the reply to one panel page.
pub const MAX_RESULTS: usize = 50;

/// One matching file. `path` is the absolute path the UI would hand to a file opener;
/// the launcher only lists, it never opens from here (that stays an explicit action).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileHit {
    pub name: String,
    pub path: String,
}

/// Traversal + reply caps. Production uses the consts; a test passes its own to prove
/// the cut lands exactly at the limit and that the truncation order is fixed.
#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub max_scanned: usize,
    pub max_results: usize,
}

/// The configured root-set. `CATTINUM_SEARCH_ROOTS` (colon-separated) when set, so the
/// harness and the user can point the search at anything without a rebuild; otherwise
/// `$HOME/dev` — the single root spec §1 measured as fast enough to search live. Full
/// home is deliberately **not** a default: §1 measured `~/.local` at 613 ms, which is a
/// keystroke-stalling scan, so widening is an explicit opt-in, never an assumption.
/// No absolute path is written into the source (L6): `$HOME` is read at runtime.
pub fn default_roots() -> Vec<PathBuf> {
    if let Ok(list) = std::env::var("CATTINUM_SEARCH_ROOTS") {
        return list
            .split(':')
            .filter(|s| !s.is_empty())
            .map(PathBuf::from)
            .collect();
    }
    std::env::var("HOME")
        .ok()
        .map(|home| {
            let dev = PathBuf::from(home).join("dev");
            if dev.is_dir() {
                vec![dev]
            } else {
                Vec::new()
            }
        })
        .unwrap_or_default()
}

/// The `launcher` half of `feeds::action` (T024 seam, turned on here). One op, `search`,
/// whose arg is the query string; the reply is the `{query, files}` shape the
/// `presentation/launcher.ts` reducer reads. An op the feed does not speak is
/// `unknown_cmd`, a non-string arg is `bad_json` — the codes the parser already speaks, so
/// this turn-on adds none to the frozen vocabulary.
pub fn dispatch(op: &str, arg: serde_json::Value) -> Result<serde_json::Value, Code> {
    match op {
        "search" => {
            let query = arg.as_str().ok_or(Code::BadJson)?;
            let files = search_files(query, &default_roots());
            Ok(serde_json::json!({
                "query": query,
                "files": files
                    .iter()
                    .map(|h| serde_json::json!({ "name": h.name, "path": h.path }))
                    .collect::<Vec<_>>(),
            }))
        }
        _ => Err(Code::UnknownCmd),
    }
}

/// Scan `roots` for files whose name contains `query` (case-insensitive), under the
/// production caps. See [`search_with`] for the walk itself.
pub fn search_files(query: &str, roots: &[PathBuf]) -> Vec<FileHit> {
    search_with(
        query,
        roots,
        Limits {
            max_scanned: MAX_SCANNED,
            max_results: MAX_RESULTS,
        },
    )
}

/// The bounded, deterministic, root-confined walk (module doc). `query` is matched
/// case-insensitively against each file name; an empty query matches nothing.
pub fn search_with(query: &str, roots: &[PathBuf], limits: Limits) -> Vec<FileHit> {
    let needle = query.to_lowercase();
    if needle.is_empty() {
        // An empty query is the idle panel: it must cost no filesystem work, so the walk
        // is skipped outright rather than run and matched against nothing. The T030 perf
        // scene proves the idle path stays off the scan.
        return Vec::new();
    }
    let mut hits = Vec::new();
    let mut scanned = 0usize;
    for root in roots {
        if scanned >= limits.max_scanned {
            break;
        }
        walk(root, &needle, limits.max_scanned, &mut hits, &mut scanned);
    }
    hits.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.path.cmp(&b.path))
    });
    hits.truncate(limits.max_results);
    hits
}

fn walk(
    dir: &Path,
    needle: &str,
    max_scanned: usize,
    hits: &mut Vec<FileHit>,
    scanned: &mut usize,
) {
    let entries = match std::fs::read_dir(dir) {
        Ok(e) => e,
        Err(_) => return,
    };
    // Sort this level so a truncated scan always sees the same subset (module doc).
    let mut level: Vec<(std::ffi::OsString, std::fs::DirEntry)> =
        entries.flatten().map(|e| (e.file_name(), e)).collect();
    level.sort_by(|a, b| a.0.cmp(&b.0));

    for (_, entry) in level {
        if *scanned >= max_scanned {
            return;
        }
        *scanned += 1;
        // file_type() does NOT follow a symlink, so a link is neither dir nor file here
        // and is left alone: the walk stays inside the named roots.
        let kind = match entry.file_type() {
            Ok(t) => t,
            Err(_) => continue,
        };
        if kind.is_dir() {
            walk(&entry.path(), needle, max_scanned, hits, scanned);
        } else if kind.is_file() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.to_lowercase().contains(needle) {
                hits.push(FileHit {
                    name,
                    path: entry.path().to_string_lossy().to_string(),
                });
            }
        }
    }
}
