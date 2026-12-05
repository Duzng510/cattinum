// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L-E1: evidence is only evidence if it can be found, paired, and
//! proven to differ. A capture that prints PASS but writes two identical frames
//! is the failure mode this law exists to catch.

use laws::checks::evidence::{content_violations, naming_violations};
use std::path::PathBuf;

fn p(paths: &[&str]) -> Vec<PathBuf> {
    paths.iter().map(PathBuf::from).collect()
}

#[test]
fn well_named_pair_is_accepted() {
    let files = p(&[
        "docs/evidence/S0-T000-placeholder-with-bar.png",
        "docs/evidence/S0-T000-placeholder-with-bar.txt",
    ]);
    assert!(
        naming_violations(&files).is_empty(),
        "{:?}",
        naming_violations(&files)
    );
}

#[test]
fn a_png_without_its_txt_is_rejected() {
    let files = p(&["docs/evidence/S1-T000-bar.png"]);
    let v = naming_violations(&files);
    assert_eq!(v.len(), 1);
    assert_eq!(v[0].law, "L-E1");
    assert!(v[0].detail.contains(".txt"), "{:?}", v[0]);
}

#[test]
fn evidence_names_must_carry_stage_and_task() {
    for bad in [
        "docs/evidence/bar.png",
        "docs/evidence/S0-bar.png",
        "docs/evidence/T000-bar.png",
        "docs/evidence/S7-T000-bar.png",
        "docs/evidence/S0-T4-bar.png",
    ] {
        let files = p(&[bad, &bad.replace(".png", ".txt")]);
        let v = naming_violations(&files);
        assert!(
            v.iter()
                .any(|x| x.detail.contains("stage") || x.detail.contains("task")),
            "{bad} should be rejected"
        );
    }
}

#[test]
fn dotfiles_and_non_evidence_paths_are_ignored() {
    let files = p(&[
        "docs/evidence/.gitkeep",
        "docs/STATE.md",
        "ui/style/notes.txt",
    ]);
    assert!(naming_violations(&files).is_empty());
}

#[test]
fn identical_hashes_across_two_states_are_rejected() {
    let dir = std::env::temp_dir().join(format!("cattinum-evidence-same-{}", std::process::id()));
    std::fs::remove_dir_all(&dir).ok();
    let ev = dir.join("docs/evidence");
    std::fs::create_dir_all(&ev).unwrap();
    let sha = "a".repeat(64);
    std::fs::write(
        ev.join("S0-T000-x-with-bar.txt"),
        format!("{sha}  with-bar.png\n{sha}  without-bar.png\n"),
    )
    .unwrap();
    std::fs::write(ev.join("S0-T000-x-with-bar.png"), b"fake").unwrap();
    std::fs::write(ev.join("S0-T000-x-without-bar.png"), b"fake").unwrap();

    let files = p(&["docs/evidence/S0-T000-x-with-bar.txt"]);
    let v = content_violations(&dir, &files);
    assert_eq!(v.len(), 1, "two identical frames is not evidence: {v:?}");
    assert!(v[0].detail.contains("identical"), "{:?}", v[0]);
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn different_hashes_pass_the_state_rule() {
    let dir = std::env::temp_dir().join(format!("cattinum-evidence-diff-{}", std::process::id()));
    std::fs::remove_dir_all(&dir).ok();
    let ev = dir.join("docs/evidence");
    std::fs::create_dir_all(&ev).unwrap();
    std::fs::write(
        ev.join("S0-T000-y-with-bar.txt"),
        format!("{}  a.png\n{}  b.png\n", "b".repeat(64), "c".repeat(64)),
    )
    .unwrap();
    let files = p(&["docs/evidence/S0-T000-y-with-bar.txt"]);
    assert!(content_violations(&dir, &files).is_empty());
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn evidence_text_is_scanned_for_local_paths_and_tokens() {
    let dir = std::env::temp_dir().join(format!("cattinum-evidence-secret-{}", std::process::id()));
    std::fs::remove_dir_all(&dir).ok();
    let ev = dir.join("docs/evidence");
    std::fs::create_dir_all(&ev).unwrap();
    let home = std::env::var("HOME").unwrap();
    std::fs::write(
        ev.join("S0-T000-z-with-bar.txt"),
        format!("captured while running {home}/Dev/Vibe/cattinum\n"),
    )
    .unwrap();
    let files = p(&["docs/evidence/S0-T000-z-with-bar.txt"]);
    let v = content_violations(&dir, &files);
    assert!(
        v.iter().any(|x| x.law == "L6"),
        "evidence must not leak the machine: {v:?}"
    );
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn the_repository_evidence_folder_satisfies_the_law() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git");
    let naming = naming_violations(&files);
    assert!(naming.is_empty(), "L-E1 naming: {naming:#?}");
    let texts: Vec<PathBuf> = files
        .iter()
        .filter(|f| {
            f.starts_with("docs/evidence") && f.extension().map(|e| e == "txt").unwrap_or(false)
        })
        .cloned()
        .collect();
    let content = content_violations(&root, &texts);
    assert!(content.is_empty(), "L-E1 content: {content:#?}");
}
