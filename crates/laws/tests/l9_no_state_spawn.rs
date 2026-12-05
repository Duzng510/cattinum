// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L9 — the UI may not read state by spawning a command.
//!
//! Scope moved from the AGS `ui/**` TypeScript to the Quickshell `shell/**`
//! (QML + the pure `.mjs` helpers); the cases below keep the same
//! intent, plus the QML `Process { … }` spawn shape.

use laws::checks::spawn::{l9_violations, shell_scope};

#[test]
fn l9_rejects_reading_compositor_state_through_a_command() {
    for line in [
        r#"const ws = JSON.parse(runSync("hyprctl", ["-j", "workspaces"]))"#,
        r#"createPoll("", 1000, "hyprctl activewindow")"#,
        r#"const p = new Gio.Subprocess({ argv: ["wpctl", "status"] })"#,
        r#"Subprocess.new(["pactl", "get-sink-volume", "@DEFAULT_SINK@"])"#,
        r#"GLib.spawn_command_line_sync("brightnessctl -j")"#,
        r#""playerctl metadata title""#,
    ] {
        let v = l9_violations(line, "shell/Bar.qml");
        assert!(
            v.iter().any(|x| x.law == "L9"),
            "{line} must be refused: {v:?}"
        );
    }
}

#[test]
fn l9_rejects_state_read_through_a_qml_process() {
    let line = r#"Process { command: ["hyprctl", "monitors", "-j"] }"#;
    let v = l9_violations(line, "shell/Dock.qml");
    assert!(v.iter().any(|x| x.law == "L9"), "{v:?}");
}

#[test]
fn l9_rejects_shell_time_but_not_the_word_date() {
    // The clock is the case that actually shipped once, so it is the case the
    // law has to name.
    let spawn = r#"const time = createPoll("", 1000, "date +%H:%M")"#;
    assert!(l9_violations(spawn, "shell/Bar.qml")
        .iter()
        .any(|x| x.law == "L9"));

    // A plain identifier that happens to end in a command name is not a command.
    for innocent in [
        "const updatedAt = stamp()",
        "candidates.sort(byScore)",
        "const revalidate = () => {}",
        "label.set_text(&format!(\"{}\", date))",
    ] {
        assert!(
            l9_violations(innocent, "shell/lib/bar.mjs").is_empty(),
            "{innocent} must not trip L9"
        );
    }
}

#[test]
fn the_action_door_is_the_only_exception() {
    // shell/lib/dispatch.mjs is allowed to name compositor commands,
    // because actions are what it is for. Everything else in shell/** is not.
    let line = r#"hl.dsp.exec_cmd("hyprctl dispatch workspace 3")"#;
    assert!(l9_violations(line, "shell/lib/dispatch.mjs").is_empty());
    assert!(!l9_violations(line, "shell/Runner.qml").is_empty());
}

#[test]
fn l9_scope_is_the_shell_and_nothing_else() {
    assert!(shell_scope("shell/Bar.qml"));
    assert!(shell_scope("shell/lib/bar.mjs"));
    assert!(!shell_scope("ui/widget/Bar.tsx")); // the AGS tree is gone
    assert!(!shell_scope("shell/test/bar.test.mjs")); // fixtures
    assert!(!shell_scope("crates/cattinum-core/src/main.rs"));
    assert!(!shell_scope("docs/SAFETY.md")); // docs describe the law
    assert!(!shell_scope("hypr/hyprland.conf"));
}

#[test]
fn a_comment_does_not_run_anything() {
    // A comment is never a call: this file's own sibling, spawn.rs, names the
    // commands it looks for.
    let line = "    // never call hyprctl from a widget";
    assert!(l9_violations(line, "shell/Bar.qml").is_empty());
}

#[test]
fn the_repository_itself_does_not_spawn_for_state() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git");
    let mut all = Vec::new();
    for f in &files {
        let rel = f.to_string_lossy().replace('\\', "/");
        if !shell_scope(&rel) {
            continue;
        }
        let text = match laws::read(&root, f) {
            Ok(t) => t,
            Err(e) => panic!("{e}"),
        };
        for line in text.lines() {
            all.extend(l9_violations(line, &rel));
        }
    }
    assert!(all.is_empty(), "L9 violated:\n{all:#?}");
}
