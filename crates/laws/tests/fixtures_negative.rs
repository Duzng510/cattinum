// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Negative fixtures: a law that has never bitten is not a law.

use laws::checks::license_text::violations;

fn scratch(tag: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("cattinum-laws-{tag}-{}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("tmp dir");
    dir
}

#[test]
fn la1_reports_a_wrong_license_file() {
    let root = scratch("la1");
    std::fs::write(root.join("LICENSE.md"), "not the AGPL").unwrap();
    let v = violations(&root);
    assert_eq!(v.len(), 1);
    assert_eq!(v[0].law, "LA1");
    assert!(v[0].detail.contains("sha256"), "{:?}", v[0]);
    std::fs::remove_dir_all(&root).ok();
}

#[test]
fn la1_reports_a_missing_license_file() {
    let root = scratch("la1missing");
    let v = violations(&root);
    assert_eq!(v.len(), 1);
    assert!(v[0].detail.contains("missing"), "{:?}", v[0]);
    std::fs::remove_dir_all(&root).ok();
}

#[test]
fn la3_does_not_bite_a_repo_with_no_assets_at_all() {
    // Regression guard: an empty asset set must pass, not error out.
    let v = laws::checks::assets::violations(&[], "");
    assert!(v.is_empty());
}
