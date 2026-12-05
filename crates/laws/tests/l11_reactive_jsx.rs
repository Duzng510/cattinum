// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L11 (re-derived for QML) — a refresh loop compares the state it
//! publishes, never a JSON serialisation of it. The law must bite the bar's old
//! `JSON.stringify` comparator, must not bite prose or the pure field-wise
//! helpers that replaced it, and must read zero across the shipped tree.

use laws::checks::reactive::l11_violations;

fn hits(rel: &str, code: &str) -> bool {
    !l11_violations(rel, code).is_empty()
}

#[test]
fn l11_bites_the_shape_the_bar_shipped() {
    let frozen = r#"
const next = derivePills();
if (JSON.stringify(next) !== JSON.stringify(pills)) pills = next;
"#;
    assert!(hits("shell/Bar.qml", frozen), "{frozen}");
}

#[test]
fn l11_passes_the_field_wise_helpers() {
    for ok in [
        r#"if (!Pres.samePills(next, pills)) pills = next;"#,
        r#"if (Dock.dockSignature(next) !== Dock.dockSignature(old)) entries = next;"#,
    ] {
        assert!(!hits("shell/Bar.qml", ok), "must not bite:\n{ok}");
    }
}

#[test]
fn comments_do_not_serialise_anything() {
    let commented = r#"
// the old code was `JSON.stringify(next) !== JSON.stringify(pills)`
const same = Pres.samePills(next, pills);
"#;
    assert!(!hits("shell/Bar.qml", commented), "{commented}");
}

#[test]
fn the_scope_is_the_shell_and_nothing_else() {
    let frozen = r#"const same = JSON.stringify(a) === JSON.stringify(b)"#;
    assert!(l11_violations("crates/cattinum-core/src/main.rs", frozen).is_empty());
    assert!(l11_violations("shell/test/bar.test.mjs", frozen).is_empty()); // fixtures are outside the law's scope
    assert!(!l11_violations("shell/Bar.qml", frozen).is_empty());
}

#[test]
fn the_repository_itself_does_not_serialise_for_refresh() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git");
    let mut all = Vec::new();
    for f in &files {
        let rel = f.to_string_lossy().replace('\\', "/");
        // the scope decides which files are source at all — a PNG is not one
        if !laws::checks::spawn::shell_scope(&rel) {
            continue;
        }
        let text = match laws::read(&root, f) {
            Ok(t) => t,
            Err(e) => panic!("{e}"),
        };
        all.extend(l11_violations(&rel, &text));
    }
    assert!(all.is_empty(), "L11 violated:\n{all:#?}");
}
