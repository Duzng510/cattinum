// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use laws::checks::registry::{
    landed_violations, matrix_path_violations, matrix_violations, tasks_violations,
};
use std::path::PathBuf;

#[test]
fn done_row_without_a_merge_is_rejected() {
    let md = "| ID | Title | Status | Branch | Landed | Task doc |\n\
              |---|---|---|---|---|---|\n\
              | A1 | Skeleton | DONE | feat/a1-x | - | docs/tasks/A1-x.md |\n";
    let v = tasks_violations(md);
    assert_eq!(v.len(), 1);
    assert_eq!(v[0].law, "L-R1");
    assert!(v[0].detail.contains("Landed"));
}

#[test]
fn planned_row_may_leave_landed_empty() {
    let md = "| ID | Title | Status | Branch | Landed | Task doc |\n\
              |---|---|---|---|---|---|\n\
              | A3 | Core | PLANNED | feat/a3-x | - | docs/tasks/A3-x.md |\n";
    assert!(tasks_violations(md).is_empty());
}

#[test]
fn row_with_unknown_status_is_rejected() {
    let md = "| ID | Title | Status | Branch | Landed | Task doc |\n\
              |---|---|---|---|---|---|\n\
              | A4 | Tools | SHIPPED | feat/a4-x | abc1234 | docs/tasks/A4-x.md |\n";
    assert!(tasks_violations(md)
        .iter()
        .any(|v| v.detail.contains("Status")));
}

#[test]
fn landed_must_be_hex_not_a_free_text_note() {
    let md = "| ID | Title | Status | Branch | Landed | Task doc |\n\
              |---|---|---|---|---|---|\n\
              | A5 | X | DONE | feat/a5-x | squash merged | docs/tasks/A5-x.md |\n";
    assert!(tasks_violations(md)
        .iter()
        .any(|v| v.detail.contains("hex")));
}

#[test]
fn matrix_done_row_must_point_at_a_real_module() {
    let md = "| Surface | Upstream path | Module | Stage | Status | Machine AC | Human AC |\n\
              |---|---|---|---|---|---|---|\n\
              | bar | src/quickshell/bar | shell/GHOST.qml | S1 | done | a | b |\n";
    let v = matrix_violations(md, &laws::root());
    assert_eq!(v.len(), 1);
    assert_eq!(v[0].law, "L-R2");
    assert!(v[0].detail.contains("does not exist"), "{:?}", v[0]);
}

#[test]
fn matrix_rejects_an_unknown_parity_status() {
    let md = "| Surface | Upstream path | Module | Stage | Status | Machine AC | Human AC |\n\
              |---|---|---|---|---|---|---|\n\
              | dock | src/quickshell/dock | - | S2 | shipped | a | b |\n";
    assert!(matrix_violations(md, &laws::root())
        .iter()
        .any(|v| v.detail.contains("Status")));
}

/// The second half of L-R1 runs the cited sha through git, on a throwaway repo
/// so we can prove both directions: merged commit passes, unmerged one fails.
#[test]
fn landed_commit_is_verified_against_main_history() {
    let repo = std::env::temp_dir().join(format!("cattinum-registry-{}", std::process::id()));
    std::fs::remove_dir_all(&repo).ok();
    std::fs::create_dir_all(&repo).unwrap();
    let g = |args: &[&str]| {
        let out = std::process::Command::new("git")
            .arg("-C")
            .arg(&repo)
            .args(args)
            .env("GIT_AUTHOR_NAME", "t")
            .env("GIT_AUTHOR_EMAIL", "t@t")
            .env("GIT_COMMITTER_NAME", "t")
            .env("GIT_COMMITTER_EMAIL", "t@t")
            .output()
            .expect("git");
        assert!(
            out.status.success(),
            "{}: {}",
            args.join(" "),
            String::from_utf8_lossy(&out.stderr)
        );
        String::from_utf8_lossy(&out.stdout).trim().to_string()
    };
    g(&["init", "-q", "-b", "main"]);
    g(&["commit", "-q", "--allow-empty", "-m", "base"]);
    let merged = g(&["rev-parse", "HEAD"]);

    g(&["checkout", "-q", "-b", "feature"]);
    g(&["commit", "-q", "--allow-empty", "-m", "not merged"]);
    let unmerged = g(&["rev-parse", "HEAD"]);
    g(&["checkout", "-q", "main"]);

    let row = |sha: &str| {
        format!(
            "| ID | Title | Status | Branch | Landed | Task doc |\n|---|---|---|---|---|---|\n\
                 | A6 | X | DONE | feat/a6-x | {sha} | docs/tasks/A6-x.md |\n"
        )
    };
    assert!(
        landed_violations(&repo, &row(&merged)).is_empty(),
        "merged sha must pass"
    );
    let v = landed_violations(&repo, &row(&unmerged));
    assert_eq!(v.len(), 1, "an unmerged sha must fail: {v:?}");
    std::fs::remove_dir_all(&repo).ok();
}

#[test]
fn a_missing_main_ref_fails_instead_of_skipping() {
    let repo = std::env::temp_dir().join(format!("cattinum-nomain-{}", std::process::id()));
    std::fs::remove_dir_all(&repo).ok();
    std::fs::create_dir_all(&repo).unwrap();
    std::process::Command::new("git")
        .arg("-C")
        .arg(&repo)
        .args(["init", "-q"])
        .output()
        .unwrap();
    let v = landed_violations(
        &repo,
        "| ID | Title | Status | Branch | Landed | Task doc |\n\
        |---|---|---|---|---|---|\n| A7 | X | DONE | b | abc1234 | d |\n",
    );
    assert!(
        v.iter().any(|x| x.detail.contains("main")),
        "missing main must FAIL: {v:?}"
    );
    std::fs::remove_dir_all(&repo).ok();
}

#[test]
fn a_remote_only_main_still_counts_as_main() {
    // The shape a GitHub Actions checkout has on a pull request: no local `main`
    // branch at all, only `refs/remotes/origin/main` (measured on PR #5, where
    // every DONE row reported "no `main` ref" and the gate went red for nothing).
    let repo = std::env::temp_dir().join(format!("cattinum-origmain-{}", std::process::id()));
    std::fs::remove_dir_all(&repo).ok();
    std::fs::create_dir_all(&repo).unwrap();
    let g = |args: &[&str]| {
        let out = std::process::Command::new("git")
            .arg("-C")
            .arg(&repo)
            .args(args)
            .env("GIT_AUTHOR_NAME", "t")
            .env("GIT_AUTHOR_EMAIL", "t@t")
            .env("GIT_COMMITTER_NAME", "t")
            .env("GIT_COMMITTER_EMAIL", "t@t")
            .output()
            .expect("git");
        assert!(out.status.success(), "{}", args.join(" "));
        String::from_utf8_lossy(&out.stdout).trim().to_string()
    };
    g(&["init", "-q", "-b", "pr-branch"]);
    g(&["commit", "-q", "--allow-empty", "-m", "base"]);
    let landed = g(&["rev-parse", "HEAD"]);
    g(&["update-ref", "refs/remotes/origin/main", &landed]);
    assert!(!g(&["branch", "--list", "main"]).contains("main"));

    let md = format!(
        "| ID | Title | Status | Branch | Landed | Task doc |\n|---|---|---|---|---|---|\n\
         | A8 | X | DONE | feat/a8-x | {landed} | docs/tasks/A8-x.md |\n"
    );
    assert!(
        landed_violations(&repo, &md).is_empty(),
        "origin/main is the base history: {:?}",
        landed_violations(&repo, &md)
    );

    // And a sha that is not under it still fails, so the fallback is a ref name,
    // not a weakening of the rule.
    g(&[
        "commit",
        "-q",
        "--allow-empty",
        "-m",
        "ahead of origin/main",
    ]);
    let ahead = g(&["rev-parse", "HEAD"]);
    let md2 = format!(
        "| ID | Title | Status | Branch | Landed | Task doc |\n|---|---|---|---|---|---|\n\
         | A8 | X | DONE | feat/a8-x | {ahead} | docs/tasks/A8-x.md |\n"
    );
    assert_eq!(
        landed_violations(&repo, &md2).len(),
        1,
        "a commit ahead of the base ref must still fail"
    );
    std::fs::remove_dir_all(&repo).ok();
}

#[test]
fn this_repository_is_internally_consistent() {
    let root = laws::root();
    let tasks_path = PathBuf::from("docs/TASKS.md");
    let tasks = laws::read(&root, &tasks_path).expect("docs/TASKS.md must exist");
    let mut v = tasks_violations(&tasks);
    v.extend(landed_violations(&root, &tasks));
    assert!(v.is_empty(), "L-R1: {v:#?}");

    let matrix = laws::read(&root, &PathBuf::from("docs/FEATURE_MATRIX.md"))
        .expect("docs/FEATURE_MATRIX.md must exist");
    let m = matrix_violations(&matrix, &root);
    assert!(m.is_empty(), "L-R2: {m:#?}");
    let p = matrix_path_violations(&matrix, &root);
    assert!(p.is_empty(), "L-R3: {p:#?}");
}

const MATRIX_HEAD: &str =
    "| Surface | Upstream path | Module | Stage | Status | Machine AC | Human AC |\n\
                           |---|---|---|---|---|---|---|\n";

#[test]
fn matrix_ghost_module_is_rejected_whatever_the_status() {
    let md = format!(
        "{MATRIX_HEAD}| guide | src/quickshell/guide | shell/GHOST.qml | S5 | todo | a | b |\n"
    );
    let v = matrix_path_violations(&md, &laws::root());
    assert_eq!(v.len(), 1, "{v:#?}");
    assert_eq!(v[0].law, "L-R3");
    assert!(v[0].detail.contains("GHOST"), "{:?}", v[0]);
}

#[test]
fn matrix_module_may_be_deferred_with_a_dash() {
    let md = format!("{MATRIX_HEAD}| guide | src/quickshell/guide | - | S5 | todo | a | b |\n");
    assert!(matrix_path_violations(&md, &laws::root()).is_empty());
}

#[test]
fn matrix_brace_and_glob_citations_resolve_as_stems() {
    // Self-contained root: the citation-expansion rule must not depend on
    // whichever evidence frames happen to be committed.
    let root = std::env::temp_dir().join(format!("cattinum-matrix-{}", std::process::id()));
    let ev = root.join("docs/evidence");
    std::fs::create_dir_all(&ev).expect("temp evidence dir");
    std::fs::create_dir_all(root.join("shell")).expect("temp shell dir");
    std::fs::write(root.join("shell/Bar.qml"), b"x").expect("temp module");
    for f in [
        "S3-A30-tray-closed.png",
        "S3-A30-tray-menu.png",
        "S1-A7-bar-with-bar.png",
    ] {
        std::fs::write(ev.join(f), b"x").expect("temp frame");
    }
    let md = format!(
        "{MATRIX_HEAD}| tray | src/quickshell/tray | shell/Bar.qml | S3 | doing | \
         `docs/evidence/S3-A30-tray-{{closed,menu}}` + `docs/evidence/S1-A7-bar-*` | b |\n"
    );
    let v = matrix_path_violations(&md, &root);
    std::fs::remove_dir_all(&root).ok();
    assert!(v.is_empty(), "{v:#?}");
}

#[test]
fn matrix_citation_that_does_not_resolve_is_rejected() {
    let md = format!(
        "{MATRIX_HEAD}| popouts | src/quickshell/popouts | shell/Osd.qml | S2 | doing | \
         `docs/evidence/S2-A16-osd-{{hidden,volume}}.png` | b |\n"
    );
    let v = matrix_path_violations(&md, &laws::root());
    assert_eq!(
        v.len(),
        2,
        "one violation per unresolvable expansion: {v:#?}"
    );
}

#[test]
fn matrix_upstream_column_and_placeholders_are_not_cited_paths() {
    let md = format!(
        "{MATRIX_HEAD}| bar | src/quickshell/bar | shell/Bar.qml | S1 | doing | \
         `docs/evidence/<stage>-<id>-<AC>.png|.txt` | b |\n"
    );
    assert!(matrix_path_violations(&md, &laws::root()).is_empty());
}
