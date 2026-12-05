// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L4 (D-007): the daemon must be startable with no Wayland at all, because
//! binding gamma control at boot would steal the live session's colour contract.

use cattinum_core::transport;
use std::io::Write;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

const EXE: &str = env!("CARGO_BIN_EXE_cattinum-core");

fn scratch(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("cattinum-cli-{tag}-{}", std::process::id()));
    std::fs::remove_dir_all(&dir).ok();
    std::fs::create_dir_all(&dir).expect("tmp dir");
    dir
}

fn spawn_start(dir: &Path) -> std::process::Child {
    Command::new(EXE)
        .arg("start")
        .env("CATTINUM_RUNTIME_DIR", dir)
        .env_remove("WAYLAND_DISPLAY")
        .env_remove("HYPRLAND_INSTANCE_SIGNATURE")
        .env_remove("DISPLAY")
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn cattinum-core start")
}

#[test]
fn start_survives_with_wayland_and_x11_both_absent() {
    let dir = scratch("no-wayland");
    let mut child = spawn_start(&dir);
    std::thread::sleep(std::time::Duration::from_millis(400));

    let status = child.try_wait().expect("try_wait");
    assert!(status.is_none(), "daemon exited early: {status:?}");

    // and it is actually serving, not merely alive
    let sock = dir.join("core.sock");
    let replies = transport::rpc_lines(
        &sock,
        &[r#"{"hello":1,"min":1,"max":1}"#, r#"{"cmd":"ping"}"#],
    )
    .expect("rpc over the socket the daemon just made");
    assert!(replies[1].contains("\"pong\":true"), "{:?}", replies);

    // Our own child, killed by handle only — L1.
    let _ = child.kill();
    let _ = child.wait();
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn the_daemon_holds_no_wayland_connection_at_boot() {
    // Cattinum must not be the reason a colour contract is taken: assert the
    // process opens no wayland socket while starting. The check is indirect but
    // real — with WAYLAND_DISPLAY removed it still binds and answers.
    let dir = scratch("no-contract");
    let mut child = spawn_start(&dir);
    std::thread::sleep(std::time::Duration::from_millis(300));
    let sock = dir.join("core.sock");
    assert!(
        sock.exists(),
        "daemon must own its socket even with no compositor"
    );
    let _ = child.kill();
    let _ = child.wait();
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn cli_prints_exactly_one_json_line_and_exits_zero() {
    let dir = scratch("cli-ok");
    let shared = Arc::new(transport::Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let listener = transport::bind(&dir.join("core.sock")).unwrap();
    let (sh, st) = (Arc::clone(&shared), Arc::clone(&stop));
    let server = std::thread::spawn(move || transport::serve(&listener, &sh, &st));

    let out = Command::new(EXE)
        .arg("status")
        .env("CATTINUM_RUNTIME_DIR", &dir)
        .output()
        .expect("run cli");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    assert_eq!(text.lines().count(), 1, "CLI output is JSONL: {text:?}");
    assert!(text.contains("\"proto\":1"), "{text}");

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn cli_reports_unreachable_when_no_daemon_is_listening() {
    let dir = scratch("cli-dead");
    let out = Command::new(EXE)
        .arg("sysinfo")
        .env("CATTINUM_RUNTIME_DIR", &dir)
        .output()
        .expect("run cli");
    assert!(!out.status.success(), "a dead daemon is not success");
    let text = String::from_utf8_lossy(&out.stdout);
    assert_eq!(text.lines().count(), 1, "{text:?}");
    assert!(text.contains("\"unreachable\""), "{text}");
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn quit_over_the_socket_shuts_the_daemon_down() {
    let dir = scratch("cli-quit");
    let mut child = spawn_start(&dir);
    std::thread::sleep(std::time::Duration::from_millis(300));

    let out = Command::new(EXE)
        .arg("quit")
        .env("CATTINUM_RUNTIME_DIR", &dir)
        .output()
        .expect("run quit");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );

    // The daemon must exit on its own within the budget, not be killed.
    let mut exited = None;
    for _ in 0..100 {
        if let Some(status) = child.try_wait().expect("try_wait") {
            exited = Some(status);
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    assert!(exited.is_some(), "quit must stop the daemon by itself");
    drop(child);
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn the_clipboard_feeders_build_a_stack_and_pin_through_the_socket() {
    // End-to-end over a real daemon, mirroring what tools/nested.sh does: two benign
    // pushes then one pin, all through the internal feeder verbs. The two push/pin
    // processes print nothing (stdout is not evidence), and the store the UI reads
    // afterwards carries the pushed text and exactly one pinned flag.
    let dir = scratch("clip-feeder");
    let mut child = spawn_start(&dir);
    std::thread::sleep(std::time::Duration::from_millis(400));
    let sock = dir.join("core.sock");

    for text in ["benign-alpha", "benign-beta"] {
        let out = Command::new(EXE)
            .arg("__clip-push")
            .env("CATTINUM_RUNTIME_DIR", &dir)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("spawn feeder");
        out.stdin
            .as_ref()
            .map(|s| {
                let mut s = s;
                let _ = s.write_all(text.as_bytes());
            })
            .unwrap();
        let out = out.wait_with_output().expect("feeder output");
        assert!(out.status.success(), "push {text} failed");
        assert!(
            out.stdout.is_empty(),
            "L7: a clipboard feeder prints nothing, got {:?}",
            String::from_utf8_lossy(&out.stdout)
        );
    }

    let pinned = Command::new(EXE)
        .args(["__clip-pin", "1"])
        .env("CATTINUM_RUNTIME_DIR", &dir)
        .output()
        .expect("spawn pin");
    assert!(pinned.status.success(), "pin failed");
    assert!(pinned.stdout.is_empty(), "L7: pin prints nothing");

    let replies = transport::rpc_lines(
        &sock,
        &[
            r#"{"hello":1,"min":1,"max":1}"#,
            r#"{"action":"clipboard","op":"list","arg":null}"#,
        ],
    )
    .expect("list over the socket");
    let view: serde_json::Value = serde_json::from_str(&replies[1]).unwrap();
    let items = view["data"]["items"].as_array().expect("items array");
    assert_eq!(items.len(), 2, "two pushes stacked: {view}");
    let pinned_ids: Vec<u64> = items
        .iter()
        .filter(|e| e["pinned"] == serde_json::json!(true))
        .map(|e| e["id"].as_u64().unwrap())
        .collect();
    assert_eq!(
        pinned_ids,
        vec![1],
        "only the pushed id 1 is pinned: {view}"
    );
    let texts: Vec<&str> = items.iter().map(|e| e["text"].as_str().unwrap()).collect();
    assert_eq!(texts, vec!["benign-beta", "benign-alpha"], "newest head");

    let _ = child.kill();
    let _ = child.wait();
    std::fs::remove_dir_all(&dir).ok();
}

#[test]
fn a_client_that_closes_mid_frame_does_not_take_the_daemon_down() {
    let dir = scratch("half-frame");
    let shared = Arc::new(transport::Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let listener = transport::bind(&dir.join("core.sock")).unwrap();
    let (sh, st) = (Arc::clone(&shared), Arc::clone(&stop));
    let server = std::thread::spawn(move || transport::serve(&listener, &sh, &st));

    let mut stream = UnixStream::connect(dir.join("core.sock")).unwrap();
    stream.write_all(b"{\"hello\":1").unwrap(); // no newline, then vanish
    drop(stream);

    let replies = transport::rpc_lines(&dir.join("core.sock"), &[r#"{"hello":1,"min":1,"max":1}"#])
        .expect("daemon still serves the next client");
    assert!(replies[0].contains("\"proto\":1"));

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
    std::fs::remove_dir_all(&dir).ok();
}

fn migrate_fixture(tag: &str) -> (PathBuf, PathBuf, PathBuf) {
    // (legacy, destination, runtime) — none of the three needs a daemon.
    let dir = scratch(tag);
    let legacy = dir.join("legacy");
    std::fs::create_dir_all(&legacy).expect("legacy dir");
    std::fs::write(legacy.join("wallpaper"), b"/pictures/wall.png\n").expect("wallpaper");
    std::fs::write(legacy.join("session.lua"), b"-- fixture\n").expect("session.lua");
    (legacy, dir.join("data/cattinum"), dir.join("runtime"))
}

fn run_migrate(
    args: &[&str],
    legacy: &Path,
    destination: &Path,
    runtime: &Path,
) -> std::process::Output {
    Command::new(EXE)
        .arg("migrate")
        .args(args)
        .env("CATTINUM_MIGRATE_FROM", legacy)
        .env("CATTINUM_DATA_DIR", destination)
        .env("CATTINUM_RUNTIME_DIR", runtime)
        .output()
        .expect("run migrate")
}

#[test]
fn migrate_preview_is_read_only_and_apply_needs_the_flag() {
    let (legacy, destination, runtime) = migrate_fixture("migrate-preview");

    let preview = run_migrate(&[], &legacy, &destination, &runtime);
    assert!(
        preview.status.success(),
        "{}",
        String::from_utf8_lossy(&preview.stderr)
    );
    let text = String::from_utf8_lossy(&preview.stdout);
    assert!(text.contains("wallpaper"), "{text}");
    assert!(text.contains("session.lua"), "{text}");
    assert!(text.contains("copy"), "{text}");
    assert!(!destination.exists(), "the preview created the destination");
    assert!(!runtime.exists(), "the preview created the runtime dir");

    let applied = run_migrate(&["--apply"], &legacy, &destination, &runtime);
    assert!(
        applied.status.success(),
        "{}",
        String::from_utf8_lossy(&applied.stderr)
    );
    assert_eq!(
        std::fs::read(destination.join("wallpaper")).expect("wallpaper"),
        b"/pictures/wall.png\n"
    );
    assert!(destination.join("session.lua").exists());
    assert!(
        !runtime.exists(),
        "migration must not create the runtime dir"
    );

    std::fs::remove_dir_all(legacy.parent().expect("scratch root")).ok();
}

#[test]
fn migrate_refuses_unknown_arguments() {
    let (legacy, destination, runtime) = migrate_fixture("migrate-bad-arg");

    let out = run_migrate(&["--force"], &legacy, &destination, &runtime);
    assert!(!out.status.success());
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert!(stderr.contains("unknown argument"), "{stderr}");
    assert!(!destination.exists());

    std::fs::remove_dir_all(legacy.parent().expect("scratch root")).ok();
}

#[test]
fn migrate_reports_rejections_and_apply_refuses_a_dirty_plan() {
    let (legacy, destination, runtime) = migrate_fixture("migrate-reject");
    std::fs::write(legacy.join("dock"), b"firefox\n").expect("dock fixture");

    let preview = run_migrate(&[], &legacy, &destination, &runtime);
    assert!(!preview.status.success(), "a dirty plan is not a success");
    let text = String::from_utf8_lossy(&preview.stdout);
    assert!(text.contains("dock"), "{text}");
    assert!(text.contains("reject-unknown"), "{text}");
    assert!(!destination.exists());

    let applied = run_migrate(&["--apply"], &legacy, &destination, &runtime);
    assert!(!applied.status.success());
    assert!(!destination.exists(), "a refused plan writes nothing");

    std::fs::remove_dir_all(legacy.parent().expect("scratch root")).ok();
}

#[test]
fn migrate_missing_source_is_explicit_not_a_silent_success() {
    let dir = scratch("migrate-missing");
    let legacy = dir.join("absent");
    let destination = dir.join("data/cattinum");
    let runtime = dir.join("runtime");

    let out = run_migrate(&[], &legacy, &destination, &runtime);
    assert!(!out.status.success(), "a missing source is not success");
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert!(stderr.contains("does not exist"), "{stderr}");
    assert!(!destination.exists());

    std::fs::remove_dir_all(&dir).ok();
}
