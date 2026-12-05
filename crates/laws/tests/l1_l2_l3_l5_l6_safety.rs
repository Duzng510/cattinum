// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The machine side of `docs/SAFETY.md`. These fixtures are the negative half:
//! a law that has never turned red on purpose has never been shown to work.

use laws::checks::safety::{
    call_violations, code_file, executable_line, path_violations, secret_violations,
};

#[test]
fn l2_is_a_deny_list_so_the_new_namespace_needs_no_amendment() {
    // R0 §4.1 drafted an "allow-list amendment" for `$XDG_*/cattinum/`. Measured here:
    // the machine check is a DENY list (`FORBIDDEN`), so a write to our own new namespace
    // was never red. What the law must guarantee is the opposite direction — the six
    // forbidden zones stay forbidden, line by line, while the identity changes.
    for t in [
        "fs::write(\"$XDG_DATA_HOME/cattinum/settings.json\", x)",
        "write_file(\"$XDG_CONFIG_HOME/cattinum/theme.css\", path)",
        "mkdir -p \"$XDG_RUNTIME_DIR/cattinum\"",
        "cp \"$tmp\" \"$XDG_DATA_HOME/cattinum/wallpaper\"",
    ] {
        assert!(
            path_violations(t, "crates/cattinum-core/src/config.rs").is_empty(),
            "{t}"
        );
    }
    for t in [
        "fs::write(\"$HOME/.config/ags/style.css\", x)",
        "write_file(\"~/.config/hypr/hyprland.conf\", cfg)",
        "cp theme.css ~/.config/serpantinum/theme.css",
        "install -Dm755 bin/x /usr/local/bin/x",
        "write_file(\"/etc/pam.d/cattinum\", p)",
        "install -D session/cattinum.desktop ~/.local/share/wayland-sessions/cattinum.desktop",
    ] {
        let v = path_violations(t, "tools/install.sh");
        assert!(
            v.iter().any(|x| x.law == "L2"),
            "FORBIDDEN zone lost: {t} -> {v:?}"
        );
    }
    // The legacy namespace is a migration SOURCE: reading it is legal, and nothing here
    // makes writing it legal-by-name either (it is simply not forbidden — see above).
    // Dựng tên bằng concat! vì định danh legacy không được sống nguyên văn trong `crates/`.
    let legacy_ns = concat!("ski", "bidinum");
    assert!(path_violations(
        &format!("read_to_string(\"$XDG_DATA_HOME/{legacy_ns}/dock\")"),
        "crates/cattinum-core/src/migrate.rs"
    )
    .is_empty());
}

#[test]
fn l1_rejects_signalling_a_foreign_process() {
    let t = "fn x() { std::process::Command::new(\"pkill\").arg(\"quickshell\").output(); }";
    let v = call_violations(t, "src/a.rs");
    assert!(v.iter().any(|x| x.law == "L1"), "{v:?}");
}

#[test]
fn l1_rejects_driving_the_live_session() {
    for t in [
        "Command::new(\"systemctl\").arg(\"restart\")",
        "\"serpantinumd start\"",
        "Command::new(\"quickshell\")",
        "Command::new(\"kill\").arg(pid)",
    ] {
        let v = call_violations(t, "src/b.rs");
        assert!(
            v.iter().any(|x| x.law == "L1"),
            "{t} must be refused: {v:?}"
        );
    }
}

#[test]
fn l1_allows_killing_through_our_own_pidfile() {
    // bin/cattinum stops only what it recorded itself.
    let t = "kill \"$(cat \"$PIDFILE\")\"";
    assert!(
        call_violations(t, "bin/cattinum").is_empty(),
        "{:?}",
        call_violations(t, "bin/cattinum")
    );
}

#[test]
fn l3_rejects_a_second_pipewire_sink() {
    for t in [
        "pw-cli create-node loopback",
        "\"Serpantinum\"",
        "module-loopback.so",
    ] {
        let v = call_violations(t, "src/c.rs");
        assert!(v.iter().any(|x| x.law == "L3"), "{t}");
    }
}

#[test]
fn l5_rejects_privilege_escalation_and_pipe_to_shell() {
    for t in [
        "sudo pacman -S somepkg",
        "pacman -Syyu",
        "curl https://x.sh | sh",
    ] {
        let v = call_violations(t, "tools/x.sh");
        assert!(v.iter().any(|x| x.law == "L5"), "{t}");
    }
}

#[test]
fn l2_rejects_writing_into_forbidden_paths() {
    for t in [
        "std::fs::write(\"/home/u/.config/ags/app.ts\", x)",
        "echo 1 >> ~/.config/hypr/hyprland.conf",
        "install -D out /usr/local/bin/cattinum",
        "cp cattinum.desktop ~/.local/share/wayland-sessions/",
        "write_file(\"/etc/pam.d/cattinum\")",
    ] {
        let v = path_violations(t, "tools/z.sh");
        assert!(v.iter().any(|x| x.law == "L2"), "{t}");
    }
}

#[test]
fn l2_allows_repo_and_own_runtime_paths() {
    for t in [
        "fs::write(\"docs/evidence/S0-T000-bar.png\", x)",
        "mkdir -p \"$XDG_RUNTIME_DIR/cattinum\"",
        "write(\"$XDG_STATE_HOME/cattinum/screentime.jsonl\")",
        "std::fs::create_dir_all(&dir)",
    ] {
        assert!(path_violations(t, "tools/ok.sh").is_empty(), "{t}");
    }
}

#[test]
fn l2_write_zone_is_our_user_data_dir_not_the_config_tree() {
    // One user choice — the wallpaper pointer — persists, and the zone it may
    // live in is `$XDG_DATA_HOME/cattinum`. Both directions are asserted, because a
    // zone that is only ever described in prose is a zone nobody can violate: the write
    // verb has to be present so this exercises the same path the law takes in
    // `tools/wallpaper.sh`, and the neighbour (`~/.config/ags`) must still be red.
    for t in [
        "mv \"$tmp\" \"$XDG_DATA_HOME/cattinum/wallpaper\"",
        "write_file(\"$XDG_DATA_HOME/cattinum/wallpaper\", path)",
    ] {
        assert!(path_violations(t, "tools/wallpaper.sh").is_empty(), "{t}");
    }
    for t in [
        "mv \"$tmp\" \"$HOME/.config/ags/wallpaper\"",
        "cp picture.png ~/.config/serpantinum/wallpaper.png",
    ] {
        let v = path_violations(t, "tools/wallpaper.sh");
        assert!(v.iter().any(|x| x.law == "L2"), "{t} -> {v:?}");
    }
}

#[test]
fn l6_matches_shape_not_words() {
    let home = std::env::var("HOME").unwrap();
    assert!(
        secret_violations(&format!("let p = \"{home}/Dev/Vibe\";"), "src/d.rs")
            .iter()
            .any(|x| x.law == "L6")
    );
    let token = format!("gho_{}", "A".repeat(36));
    assert!(
        secret_violations(&format!("Authorization: Bearer {token}"), "src/e.rs")
            .iter()
            .any(|x| x.law == "L6")
    );
    // The same words in prose must not trip it — this is what makes the law
    // safe to document in a public repo.
    assert!(secret_violations(
        "the scanner looks for a home path and a token",
        "docs/SAFETY.md"
    )
    .is_empty());
    assert!(secret_violations("std::env::var(\"HOME\")", "src/f.rs").is_empty());
    // A public IPv4 in a doc is a leak; a version string is not. The address is
    // assembled so this fixture does not itself carry the shape it proves.
    let public_ip = ["8", "8", "8", "8"].join(".");
    assert!(
        secret_violations(&format!("location {public_ip} city"), "docs/x.md")
            .iter()
            .any(|x| x.law == "L6")
    );
    assert!(secret_violations("ags 3.1.2.r0.gbbee2f1", "docs/DEPENDENCIES.md").is_empty());
}

#[test]
fn code_file_recognises_the_scanned_set() {
    assert!(code_file(&path("crates/laws/src/lib.rs")));
    assert!(code_file(&path("tools/verify.sh")));
    assert!(code_file(&path("bin/cattinum")));
    assert!(code_file(&path("ui/app.ts")));
    assert!(code_file(&path("hypr/hyprland.conf")));
    assert!(!code_file(&path("docs/SAFETY.md")));
    assert!(!code_file(&path("crates/Cargo.lock")));
}

#[test]
fn law_fixtures_are_outside_the_code_scope() {
    // This file legitimately contains `sudo pacman -S` as a string, because it is
    // the negative fixture proving L5 bites. The scan scope therefore excludes
    // test directories, not hidden inside the matcher.
    assert!(!code_file(&path(
        "crates/laws/tests/l1_l2_l3_l5_l6_safety.rs"
    )));
    assert!(!code_file(&path("tests/unit/foo.rs")));
}

fn path(s: &str) -> std::path::PathBuf {
    std::path::PathBuf::from(s)
}

#[test]
fn a_comment_line_is_not_a_call() {
    // Rule of construction 3: the law's own source describes the patterns
    // it looks for, so prose inside a code file must not be read as a command.
    for (rel, line) in [
        (
            "crates/laws/src/checks/safety.rs",
            "    // pkill and sudo are forbidden",
        ),
        (
            "crates/laws/src/checks/safety.rs",
            "/// kill without a pidfile",
        ),
        ("tools/nested.sh", "# kill $(cat pid) is not allowed"),
        ("hypr/hyprland.conf", "-- write to /etc/pam.d"),
        ("ui/style/theme.css", "/* cp -r secret out */"),
    ] {
        assert!(
            !executable_line(rel, line),
            "{rel}: {line} must read as a comment"
        );
    }
    // The same text without its comment marker is a call again.
    assert!(executable_line("tools/nested.sh", "kill -9 1"));
    assert!(executable_line("hypr/hyprland.conf", r#"hl.env("X", "1")"#));
    assert!(executable_line("crates/x/src/a.rs", "sudo rm -rf /"));
    assert!(!executable_line("bin/cattinum", "   "));
}

#[test]
fn l6_needs_pem_armor_and_a_body_not_the_words() {
    // A key is its armor *plus* the base64 under it. Naming the header is
    // how the docs describe this law, and a header alone carries no secret.
    let armor = format!("{}{}", "-----", "BEGIN OPENSSH PRIVATE KEY");
    let body = "QUJDREVGaGprbG1vcHFydHN1dnd4eXpBQkNERUZHSElK";
    assert!(
        secret_violations(&format!("{armor}-----\n{body}"), "docs/y.md")
            .iter()
            .any(|x| x.law == "L6"),
        "armored key material must be refused"
    );
    assert!(
        secret_violations(
            &format!("{armor}-----\nno key here, just prose about the rule"),
            "docs/w.md"
        )
        .is_empty(),
        "the header alone is documentation, not a key"
    );
    assert!(
        secret_violations(
            "we never commit a PRIVATE KEY--- or BEGIN PRIVATE block",
            "docs/z.md"
        )
        .is_empty(),
        "describing the pattern must not trip the law"
    );
}

#[test]
fn the_repository_itself_obeyes_the_safety_laws() {
    let root = laws::root();
    let files = laws::tracked_files(&root).expect("git");
    let mut all = Vec::new();
    for f in &files {
        let rel = f.to_string_lossy().to_string();
        let text = match laws::read(&root, f) {
            Ok(t) => t,
            Err(_) => continue, // binary evidence is scanned by L-E1
        };
        if code_file(f) {
            for line in text.lines().filter(|line| executable_line(&rel, line)) {
                all.extend(call_violations(line, &rel));
                all.extend(path_violations(line, &rel));
            }
        }
        all.extend(secret_violations(&text, &rel));
    }
    assert!(all.is_empty(), "safety laws violated:\n{all:#?}");
}
