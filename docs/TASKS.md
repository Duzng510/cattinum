# TASKS

Registry from `docs/SPEC.md` §6: one row per task, one branch per row, one PR per row. `Status` here is the single source the gate reads for `SKIP (<Tnnn> chưa DONE)`; evidence lives in `docs/tasks/`. Statuses: `TODO | DOING | DONE | DROPPED`.

| ID | Task | Status | Notes/PR |
| --- | --- | --- | --- |
| T001 | Skeleton, `tools/verify.sh`, `gate.yml`: three states, registry-keyed SKIP, injected-leak self-test, minimal audit (§6) | DONE | PR #1 |
| T002 | README §Licence + ADR 0004 — own PR; does not recreate `LICENSE` (§6) | DONE | PR #2 |
| T003 | `theme/catppuccin-mocha.toml` + `core/Cargo.toml` + lockfile + `core/src/main.rs` + `core/src/render.rs` + modular `hypr/config/**`, two profiles (§6) | DONE | PR #3 |
| T004 | `terminal/ghostty/`, `terminal/starship.toml`, `terminal/fastfetch/` + Vietnamese font coverage (§6) | DONE | PR #4 |
| T005 | `docs/architecture.md`, `docs/keybinds.md` (Vietnamese), ADR 0001–0003 + 0006 (§6) | DONE | PR #5 |
| T006 | `docs/ipc-protocol.md` (before any widget) + daemon `core/` (§6) | DONE | PR #6 |
| T007 | `scripts/start-session.sh` (§6) | DONE | PR #7 |
| T008 | `quickshell/bar/Bar.qml`, `osd/Osd.qml` (§6) | DONE | PR #8 |
| T009 | `quickshell/services/CoreClient.qml` (§6) | DONE | PR #9 |
| T010 | `quickshell/state/Ui.qml` (§6) | DONE | PR #10 |
| T011 | `quickshell/notifications/Notifications.qml` + D-Bus listener (§6) | DONE | PR #11, #12 |
| T012 | `scripts/bootstrap.sh` + `scripts/rollback.sh` + manifest + conflict guard (§6) | DOING | PR #13 |
| T013 | Full gate semantics audit on `tools/verify.sh` (§6) | TODO | |
| T014 | `scripts/terminal.sh` (§6) | TODO | |
| T015 | `hypr/config/keybinds.lua` + `quickshell/osd/Osd.qml` device sources (§6) | TODO | |
| T016 | `core/src/telemetry.rs` + baseline `docs/benchmarks.md` (§6) | TODO | |
| T017 | `scripts/screenshot.sh` + `Print` / `SUPER+Print` binds (§6) | TODO | |
| T018 | Autostart parity: `start-session.sh` + autostart row (§6) | TODO | |
| T019 | `scripts/set-wallpaper.sh` + `quickshell/wallpaper/Wallpaper.qml` (§6) | TODO | |
| T020 | `quickshell/wallpaper/WallpaperPicker.qml` + `set-wallpaper.sh picker` (§6) | TODO | |
| T021 | `scripts/install-session-entry.sh` (§6) | TODO | |
| T022 | `scripts/toggle-profile.sh` + `hypr.sig` lifecycle (§6) | TODO | |
| T023 | `scripts/bench.sh` (§6) | TODO | |
