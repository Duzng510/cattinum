// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L-I1 — after the product rename the legacy brand stays out of the six
//! code areas. The law must bite a legacy binary name, a legacy env prefix and a
//! legacy product/type name wherever they sit in code, must stay silent on the
//! historical docs it excludes on purpose, must cover exactly the six areas, and
//! must read zero across the tree this PR ships.
//!
//! Every fixture string is built with `concat!` so this file — itself under
//! `crates/`, a code area — passes the very law it checks. The checker gets no
//! exemption and no comment-skipping here, so the discipline has to be real.

use laws::checks::identity::{in_code_area, legacy_violations, CODE_AREAS};

// The three forbidden shapes, split so no source line here is itself a hit.
const LEGACY_LOWER: &str = concat!("ski", "bi"); // binary, crate, instance, env root
const LEGACY_ENV: &str = concat!("SKI", "BI_"); // env-var prefix
const LEGACY_TYPE: &str = concat!("Ski", "bi"); // product / type name

#[test]
fn it_bites_the_legacy_binary_identifier() {
    // a shipped script that calls the old CLI by name
    let script = format!("bin/{LEGACY_LOWER} start");
    assert!(
        !legacy_violations("tools/run.sh", &script).is_empty(),
        "legacy binary name slipped through a tool script"
    );
    // the same token in a crate path
    let crate_path = format!("use {LEGACY_LOWER}_core::feeds;");
    assert!(
        !legacy_violations("crates/cattinum-core/src/main.rs", &crate_path).is_empty(),
        "legacy crate path slipped through Rust source"
    );
}

#[test]
fn it_bites_the_legacy_environment_prefix() {
    let code = format!("Number(env.{LEGACY_ENV}UI_TICK_MS)");
    assert!(
        !legacy_violations("shell/lib/bar.mjs", &code).is_empty(),
        "legacy env prefix slipped through UI state"
    );
}

#[test]
fn it_bites_the_legacy_product_name() {
    // capitalised: the product word or an old type name written back into code
    let code = format!("pub struct {LEGACY_TYPE}Error;");
    assert!(
        !legacy_violations("crates/cattinum-core/src/lib.rs", &code).is_empty(),
        "legacy product/type name slipped through Rust source"
    );
}

#[test]
fn it_is_silent_on_history_outside_the_code_areas() {
    // the regions L-I1 exempts on purpose: a task log, an evidence file, a spec,
    // a state note. Each carries the legacy strings yet is not code.
    let legacy_line =
        format!("ran bin/{LEGACY_LOWER} with {LEGACY_ENV}UI_TICK_MS for {LEGACY_TYPE}");
    for doc in [
        "docs/tasks/example-wallpaper-layer-order.md",
        "docs/evidence/S5-T000-wall-background-with-bar.txt",
        "docs/superpowers/specs/2026-12-02-r0-design-freeze.md",
        "docs/STATE.md",
    ] {
        assert!(!in_code_area(doc), "{doc} must not be a code area");
        assert!(
            legacy_violations(doc, &legacy_line).is_empty(),
            "L-I1 reached into history: {doc}"
        );
    }
}

#[test]
fn the_scope_is_exactly_the_six_code_areas() {
    let expected = ["crates/", "shell/", "tools/", "bin/", "hypr/", ".github/"];
    assert_eq!(
        CODE_AREAS,
        &expected[..],
        "CODE_AREAS drifted from IDENTITY_MAP §3"
    );
    for area in expected {
        assert!(
            in_code_area(&format!("{area}file.ext")),
            "{area} must be scanned"
        );
    }
    for outside in [
        "docs/SAFETY.md",
        "README.md",
        "LICENSE.md",
        "session/cattinum.desktop",
    ] {
        assert!(!in_code_area(outside), "{outside} must NOT be scanned");
    }
}

#[test]
fn the_repository_itself_has_no_legacy_identifier_in_code() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git ls-files");
    let mut all = Vec::new();
    for f in &files {
        let rel = f.to_string_lossy().replace('\\', "/");
        // filter by area *before* reading, so tracked binary artifacts outside
        // the code areas (evidence PNGs, etc.) are never opened
        if !in_code_area(&rel) {
            continue;
        }
        let text = laws::read(&root, f).unwrap_or_else(|e| panic!("{e}"));
        all.extend(legacy_violations(&rel, &text));
    }
    assert!(all.is_empty(), "L-I1 violated:\n{all:#?}");
}
