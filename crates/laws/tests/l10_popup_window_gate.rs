// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L10 (re-derived for QML) — panel names are a closed set and
//! visibility stays declarative. The law must bite an `openPanel("ghost")` no
//! surface renders and a stray `window.visible = true` write, must not bite a
//! name a `panelName:` or `ShellState.panel ===` gate declares, and must read
//! zero across the shipped tree.

use laws::checks::windows::{l10_violations, panel_names};

fn known() -> Vec<String> {
    panel_names(
        "PanelFrame { panelName: \"media\" }\n\
         Overlay { visible: ShellState.panel === \"screenshot\" }\n",
    )
}

fn hits(path: &str, code: &str) -> bool {
    !l10_violations(path, code, &known()).is_empty()
}

#[test]
fn it_collects_the_names_the_tree_renders() {
    assert_eq!(known(), vec!["media".to_string(), "screenshot".to_string()]);
    // prose is not a declaration
    assert!(panel_names("// panelName: \"ghost\"").is_empty());
}

#[test]
fn it_bites_a_panel_name_no_surface_renders() {
    assert!(hits(
        "shell/Bar.qml",
        r#"onClicked: ShellState.togglePanel("ghost", bar.targetScreen)"#
    ));
    assert!(hits(
        "shell/shell.qml",
        r#"ShellState.openPanel("phantom", Quickshell.screens[0])"#
    ));
}

#[test]
fn it_bites_an_imperative_visibility_write() {
    assert!(hits("shell/SysPanel.qml", "panel.visible = true"));
    assert!(hits("shell/lib/foo.mjs", "win.visible = false"));
}

#[test]
fn it_passes_the_declared_names_and_bindings() {
    assert!(!hits(
        "shell/Bar.qml",
        r#"onClicked: ShellState.togglePanel("media", bar.targetScreen)"#
    ));
    assert!(!hits(
        "shell/shell.qml",
        r#"ShellState.openPanel("screenshot", Quickshell.screens[0])"#
    ));
    // the binding form every surface uses
    assert!(!hits(
        "shell/PanelFrame.qml",
        "visible: ShellState.panel === frame.panelName && ShellState.panelScreen === frame.targetScreen"
    ));
}

#[test]
fn it_reads_comparison_not_assignment() {
    assert!(!hits(
        "shell/Dock.qml",
        "if (win.visible === true) { run() }"
    ));
    assert!(!hits("shell/Dock.qml", "return win.visible !== undefined"));
}

#[test]
fn comments_do_not_open_or_construct_anything() {
    assert!(!hits(
        "shell/Dock.qml",
        r#"// never ShellState.togglePanel("ghost", screen) from a widget"#
    ));
    assert!(!hits(
        "shell/Dock.qml",
        "/** an earlier attempt set panel.visible = true directly */"
    ));
}

#[test]
fn the_scope_is_the_shell_and_nothing_else() {
    let bad = r#"ShellState.openPanel("ghost", screen)"#;
    assert!(l10_violations("crates/cattinum-core/src/main.rs", bad, &known()).is_empty());
    assert!(l10_violations("tools/nested.sh", bad, &known()).is_empty());
    assert!(!hits("shell/test/bar.test.mjs", bad)); // fixtures are outside the law's scope
    assert!(hits("shell/Bar.qml", bad));
}

#[test]
fn the_repository_itself_keeps_the_panel_names_closed() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git");
    let mut texts = Vec::new();
    let mut names = Vec::new();
    for f in &files {
        let rel = f.to_string_lossy().replace('\\', "/");
        if !laws::checks::spawn::shell_scope(&rel) {
            continue;
        }
        let text = laws::read(&root, f).unwrap_or_else(|e| panic!("{e}"));
        names.extend(panel_names(&text));
        texts.push((rel, text));
    }
    names.sort();
    names.dedup();
    assert!(
        !names.is_empty(),
        "no panel names found — the law saw nothing"
    );
    let mut all = Vec::new();
    for (rel, text) in &texts {
        all.extend(l10_violations(rel, text, &names));
    }
    assert!(all.is_empty(), "L10 violated:\n{all:#?}");
}
