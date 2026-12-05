// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Same binary, three faces: `start` runs the daemon, `dashboard` serves the
//! S5 web dashboard on `127.0.0.1` (D-063: opt-in, its own `Sampler`, never
//! opens the daemon socket, so `start`/`status`/`stop` are untouched),
//! `__clip-push`/`__clip-pin`/
//! `__clip-list` are the internal clipboard feeders the `wl-paste --watch` helper and
//! `tools/nested.sh` call (push the clipboard handed on stdin, pin an entry by id, read
//! the view back as one line), `__search` reads the launcher file-search view back as one
//! line for `tools/nested.sh`, anything else is a one-shot CLI call that prints exactly
//! one JSON line (D-005).

use cattinum_core::migrate::{self, Action};
use cattinum_core::transport;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

const HELLO: &str = r#"{"hello":1,"min":1,"max":1}"#;

/// `$XDG_RUNTIME_DIR/cattinum`, overridable for tests — never a hard-coded
/// home path (L2) and never printed as one (L6).
fn runtime_dir() -> PathBuf {
    std::env::var_os("CATTINUM_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            let base = std::env::var_os("XDG_RUNTIME_DIR")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/tmp"));
            base.join("cattinum")
        })
}

fn frame_for(cmd: &str) -> String {
    format!(r#"{{"cmd":"{cmd}"}}"#)
}

fn serve_daemon(sock: &Path) -> ExitCode {
    // L4 / D-007: nothing below opens a Wayland connection. Gamma and every
    // other compositor contract is taken later, on demand.
    let listener = match transport::bind(sock) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("cannot bind {}: {e}", sock.display());
            return ExitCode::FAILURE;
        }
    };
    let shared = Arc::new(transport::Shared::new());
    let stop = Arc::new(AtomicBool::new(false));

    // The clipboard owner van (D-053, same shape as CATTINUM_NOTIFD/D-038). Off by
    // default, and only tools/nested.sh turns it on, so a plain `bin/cattinum ui`
    // against the real session never claims the user's clipboard — neither by
    // watching it nor by copying back into it. With the van on we allow copy-out
    // (the `copy` op may run `wl-copy`) and start the inbound feeder.
    let clip_van = std::env::var("CATTINUM_CLIPBOARD").ok().as_deref() == Some("1");
    let mut watcher: Option<std::process::Child> = None;
    if clip_van {
        shared.clipboard.lock().unwrap().set_enabled(true);
        // `wl-paste --watch CMD` runs CMD with the new selection on stdin, each
        // time it changes; we hand it this binary in feeder mode. The child finds
        // the socket through the inherited CATTINUM_RUNTIME_DIR, not a path it owns.
        if let Ok(exe) = std::env::current_exe() {
            watcher = std::process::Command::new("wl-paste")
                .args(["-n", "--type", "text", "--watch"])
                .arg(exe)
                .arg("__clip-push")
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .ok();
        }
    }

    let sampler = {
        let shared = Arc::clone(&shared);
        let stop = Arc::clone(&stop);
        std::thread::spawn(move || {
            while !stop.load(Ordering::SeqCst) {
                // `sampler_tick` samples each leased feed once and pushes the
                // result to every connection that holds that lease (T048). The
                // returned count is the visited-feed total, logged so a reader
                // of `ui.log` can tell "somebody was watching" from a silent
                // daemon; nothing is sampled when the count is 0 (D-005).
                let _visits = transport::sampler_tick(&shared);
                std::thread::sleep(Duration::from_millis(200));
            }
        })
    };

    let rc = match transport::serve(&listener, &shared, &stop) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("serve: {e}");
            ExitCode::FAILURE
        }
    };
    stop.store(true, Ordering::SeqCst);
    // The feeder is ours and has a recorded handle (L1: never pattern-kill);
    // wl-paste spawns its helper per change, so stopping the watcher is enough.
    if let Some(w) = watcher.as_mut() {
        let _ = w.kill();
        let _ = w.wait();
    }
    let _ = sampler.join();
    let _ = std::fs::remove_file(sock);
    rc
}

/// One RPC round-trip that prints the daemon's last reply as exactly one JSON
/// line (D-005), or an `unreachable` error when the socket cannot be reached.
/// This is the single source of the CLI's reply line and error envelope.
fn rpc_print(sock: &Path, frames: &[String]) -> ExitCode {
    let refs: Vec<&str> = frames.iter().map(String::as_str).collect();
    match transport::rpc_lines(sock, &refs) {
        Ok(replies) => {
            println!("{}", replies.last().cloned().unwrap_or_default());
            ExitCode::SUCCESS
        }
        Err(e) => {
            println!(
                "{}",
                serde_json::json!({
                    "ok": false,
                    "error": { "code": "unreachable", "msg": e.to_string() }
                })
            );
            ExitCode::FAILURE
        }
    }
}

/// One RPC round-trip whose reply is discarded — success/failure only, no
/// stdout. Used by the clipboard feeders, whose stdout is not evidence.
fn rpc_quiet(sock: &Path, frames: &[String]) -> ExitCode {
    let refs: Vec<&str> = frames.iter().map(String::as_str).collect();
    match transport::rpc_lines(sock, &refs) {
        Ok(_) => ExitCode::SUCCESS,
        Err(_) => ExitCode::FAILURE,
    }
}

fn call_cli(sock: &Path, cmd: &str) -> ExitCode {
    rpc_print(sock, &[HELLO.to_string(), frame_for(cmd)])
}

fn clip_push(sock: &Path) -> ExitCode {
    // The feeder: read the new selection stdin-to-EOF (wl-paste gives it `-n`, so
    // there is no synthetic trailing newline), push it through the same action the
    // UI uses, and exit. No JSON is printed — the watcher's stdout is not evidence.
    let mut text = String::new();
    if std::io::stdin().read_to_string(&mut text).is_err() {
        return ExitCode::FAILURE;
    }
    let frame = serde_json::json!({ "action": "clipboard", "op": "push", "arg": text }).to_string();
    rpc_quiet(sock, &[HELLO.to_string(), frame])
}

fn clip_pin(sock: &Path, id: &str) -> ExitCode {
    // The harness feeder for the `pinned` evidence state: a pin is an id, never a
    // clipboard string, so this carries no content. `tools/nested.sh` runs push-then-
    // pin to move the panel from `stack` to `pinned` without synthesising a click.
    let Ok(id) = id.parse::<u64>() else {
        return ExitCode::FAILURE;
    };
    let frame = serde_json::json!({ "action": "clipboard", "op": "pin", "arg": id }).to_string();
    rpc_quiet(sock, &[HELLO.to_string(), frame])
}

fn clip_list(sock: &Path) -> ExitCode {
    // One-shot read for `tools/nested.sh`: print exactly one JSON line (D-005), the
    // current clipboard view. The harness never persists this stream — it pipes it
    // through `nested_clip_summary_of`, which keeps only counts and pin flags, so the
    // text stays out of the evidence file (L7). In the clip scene the only text that
    // can ever be here is the benign string this run pushed.
    let frame = r#"{"action":"clipboard","op":"list","arg":null}"#.to_string();
    rpc_print(sock, &[HELLO.to_string(), frame])
}

fn core_search(sock: &Path, query: &str) -> ExitCode {
    // One-shot read for `tools/nested.sh`: print exactly one JSON line (D-005), the
    // launcher file-search view for `query`. The harness pipes it through
    // `nested_launcher_summary_of`, which keeps only a row count, so the scanned paths
    // stay out of the evidence file (L6/L7). In the launcher scene the only roots are
    // the benign per-run fixture this run pointed CATTINUM_SEARCH_ROOTS at.
    let frame =
        serde_json::json!({ "action": "launcher", "op": "search", "arg": query }).to_string();
    rpc_print(sock, &[HELLO.to_string(), frame])
}

/// `cattinum migrate [--apply]` (T047, D-069). It runs before the runtime
/// directory is created, so a preview never leaves a runtime dir behind, and it
/// never talks to a daemon or another session.
fn cmd_migrate(args: &[String]) -> ExitCode {
    let mut apply = false;
    for arg in args {
        if arg == "--apply" {
            apply = true;
        } else {
            eprintln!("migrate: unknown argument `{arg}` (only --apply)");
            return ExitCode::FAILURE;
        }
    }

    let plan = match (
        migrate::default_source_root(),
        migrate::default_destination_root(),
    ) {
        (Ok(source), Ok(destination)) => migrate::plan_of(&source, &destination),
        (Err(e), _) | (_, Err(e)) => Err(e),
    };
    let plan = match plan {
        Ok(plan) => plan,
        Err(e) => {
            eprintln!("migrate: {e}");
            return ExitCode::FAILURE;
        }
    };

    for item in plan.items() {
        println!(
            "  {:<14} {:<22} {}",
            item.name(),
            item.action(),
            item.detail()
        );
    }

    if !apply {
        println!(
            "migrate: plan copy={} skip-identical={} rejected={} \
             (preview only; run `cattinum migrate --apply` to copy)",
            plan.count(Action::Copy),
            plan.count(Action::SkipIdentical),
            plan.items().len() - plan.count(Action::Copy) - plan.count(Action::SkipIdentical),
        );
        return if plan.is_clean() {
            ExitCode::SUCCESS
        } else {
            ExitCode::FAILURE
        };
    }

    match migrate::apply(&plan) {
        Ok(report) => {
            for name in &report.copied {
                println!("migrate: copied {name}");
            }
            for name in &report.skipped {
                println!("migrate: skipped identical {name}");
            }
            println!(
                "migrate: done — copied={} skipped={}",
                report.copied.len(),
                report.skipped.len()
            );
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("migrate: {e}");
            ExitCode::FAILURE
        }
    }
}

fn main() -> ExitCode {
    let mut argv = std::env::args();
    let _exe = argv.next();
    let cmd = argv.next().unwrap_or_else(|| "status".into());
    let rest: Vec<String> = argv.collect();

    if cmd == "migrate" {
        return cmd_migrate(&rest);
    }

    let dir = match std::fs::create_dir_all(runtime_dir()) {
        Ok(()) => runtime_dir(),
        Err(e) => {
            eprintln!("cannot create runtime dir: {e}");
            return ExitCode::FAILURE;
        }
    };
    let sock = dir.join("core.sock");

    if cmd == "start" {
        return serve_daemon(&sock);
    }
    if cmd == "__clip-push" {
        return clip_push(&sock);
    }
    if cmd == "__clip-pin" {
        return clip_pin(&sock, &std::env::args().nth(2).unwrap_or_default());
    }
    if cmd == "__clip-list" {
        return clip_list(&sock);
    }
    if cmd == "__search" {
        return core_search(&sock, &std::env::args().nth(2).unwrap_or_default());
    }
    if cmd == "dashboard" {
        // Opt-in verb (D-063): the only knob is the port. No daemon, no
        // socket, no mutation routes — see cattinum_core::dashboard.
        let mut args = std::env::args().skip(2);
        let mut port: Option<u16> = None;
        while let Some(a) = args.next() {
            if a != "--port" {
                eprintln!("dashboard: unknown argument `{a}` (only --port <n>)");
                return ExitCode::FAILURE;
            }
            let Some(v) = args.next().and_then(|v| v.parse::<u16>().ok()) else {
                eprintln!("dashboard: --port needs a number (0 = ephemeral)");
                return ExitCode::FAILURE;
            };
            port = Some(v);
        }
        let port = port.or_else(|| {
            std::env::var("CATTINUM_DASHBOARD_PORT")
                .ok()
                .and_then(|v| v.parse().ok())
        });
        return cattinum_core::dashboard::run(port.unwrap_or(8765));
    }
    call_cli(&sock, &cmd)
}
