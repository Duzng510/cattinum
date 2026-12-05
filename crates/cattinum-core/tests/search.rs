// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! T026 / D-056: the file search's three load-bearing properties, proven on a tree the
//! test itself builds so it is the same on every machine — no `~` dependency, so a green
//! run is not an artifact of what this laptop happens to have installed.
//!
//! The fixture is created under a unique temp dir per test and removed at the end. The
//! tree (all leaves are regular files):
//!
//! ```text
//!   root/
//!     alpha.txt
//!     beta.md
//!     images/photo.png
//!     notes/alpha.md
//!     notes/gamma.txt
//!   outside/secret.txt   (reached only through a symlink, to prove the walk stays home)
//! ```

use cattinum_core::search::{search_with, FileHit, Limits};
use std::fs;
use std::path::{Path, PathBuf};

fn temp_tree(tag: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("cattinum-search-{}-{}", std::process::id(), tag));
    let _ = fs::remove_dir_all(&root);
    let tree = root.join("root");
    for rel in [
        "alpha.txt",
        "beta.md",
        "images/photo.png",
        "notes/alpha.md",
        "notes/gamma.txt",
    ] {
        let p = tree.join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(&p, b"x").unwrap();
    }
    let outside = root.join("outside");
    fs::create_dir_all(&outside).unwrap();
    fs::write(outside.join("secret.txt"), b"x").unwrap();
    // A symlink into `outside` — if the walk followed it, `secret.txt` would surface.
    #[cfg(unix)]
    std::os::unix::fs::symlink(&outside, tree.join("escape")).unwrap();
    root
}

fn cleanup(root: &Path) {
    let _ = fs::remove_dir_all(root);
}

fn names(hits: &[FileHit]) -> Vec<&str> {
    hits.iter().map(|h| h.name.as_str()).collect()
}

fn paths(hits: &[FileHit]) -> Vec<&str> {
    hits.iter().map(|h| h.path.as_str()).collect()
}

const ALL: Limits = Limits {
    max_scanned: usize::MAX,
    max_results: usize::MAX,
};

#[test]
fn matches_by_case_insensitive_substring_and_sorts_by_name_then_path() {
    let root = temp_tree("match");
    let hits = search_with("alpha", &[root.join("root")], ALL);
    // Two files named alpha.*; "." ties, then 'm' < 't' puts alpha.md first.
    assert_eq!(names(&hits), ["alpha.md", "alpha.txt"]);
    // Both paths carry their directory, so the two rows are distinguishable in the panel.
    assert!(paths(&hits)[0].ends_with("notes/alpha.md"));
    assert!(paths(&hits)[1].ends_with("alpha.txt"));

    // Case-insensitive: the same set for an uppercase needle.
    assert_eq!(
        names(&search_with("ALPHA", &[root.join("root")], ALL)).len(),
        2
    );
    // A needle present in two files across directories.
    assert_eq!(names(&search_with("a", &[root.join("root")], ALL)).len(), 4);
    cleanup(&root);
}

#[test]
fn empty_query_returns_nothing() {
    let root = temp_tree("empty");
    assert!(search_with("", &[root.join("root")], ALL).is_empty());
    cleanup(&root);
}

#[test]
fn scan_cap_truncates_deterministically_at_the_same_subset() {
    let root = temp_tree("cap-scan");
    let tree = root.join("root");
    // Level order is sorted: alpha.txt, beta.md, escape(symlink), images, notes.
    // Examining only the first two entries can reach `alpha.txt` but not `notes/alpha.md`.
    let once = search_with(
        "alpha",
        std::slice::from_ref(&tree),
        Limits {
            max_scanned: 2,
            max_results: usize::MAX,
        },
    );
    assert_eq!(names(&once), ["alpha.txt"]);
    // Same cap twice → identical result: the truncation is a fixed subtree, not walk luck.
    let twice = search_with(
        "alpha",
        std::slice::from_ref(&tree),
        Limits {
            max_scanned: 2,
            max_results: usize::MAX,
        },
    );
    assert_eq!(paths(&once), paths(&twice));
    cleanup(&root);
}

#[test]
fn result_cap_is_cut_exactly() {
    let root = temp_tree("cap-result");
    let hits = search_with(
        "a",
        &[root.join("root")],
        Limits {
            max_scanned: usize::MAX,
            max_results: 1,
        },
    );
    assert_eq!(hits.len(), 1, "exactly max_results, no more");
    assert_eq!(
        names(&hits),
        ["alpha.md"],
        "and the cut keeps the sorted head"
    );
    cleanup(&root);
}

#[test]
fn never_follows_a_symlink_out_of_the_root_set() {
    let root = temp_tree("escape");
    // `secret.txt` lives outside the searched root; only `root/escape -> outside` could
    // reach it. The walk must not descend a symlink, so it is invisible here.
    let hits = search_with("secret", &[root.join("root")], ALL);
    assert!(
        hits.is_empty(),
        "a symlink must not carry the search outside the roots"
    );
    // Sanity: the file genuinely exists, so the empty result is the law, not a bad fixture.
    assert!(root.join("outside/secret.txt").is_file());
    cleanup(&root);
}

#[test]
fn missing_root_is_not_an_error() {
    let root = temp_tree("missing");
    let hits = search_with("alpha", &[root.join("nope")], ALL);
    assert!(hits.is_empty());
    cleanup(&root);
}
