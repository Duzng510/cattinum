# 0001. Desktop shell foundation: Hyprland + QuickShell + a std-only Rust daemon

Status: accepted (2027-01-02) · decided by the owner in `docs/SPEC.md` §0 and §2 · recorded in T005.

## Context

The target machine is the owner's daily driver: Lenovo, Intel i5-13420H, 24 GB RAM, **Intel UHD iGPU only**, EndeavourOS/Arch, Hyprland 0.57.2 (measured on this host). The shell has to be judged against the session already running on that same machine, not against another project's numbers (`docs/benchmarks.md`, T016).

Four pieces, each the smallest thing that does its own job:

- **Everything in the compositor config.** Hyprland variables and keybinds cannot hold a notification daemon, a bar with live state, or a wallpaper picker. This is where rice dotfiles stall out.
- **Everything in the UI runtime.** A shell that owns polling loops, telemetry and config writes becomes a single process that must be restarted to change anything, and every periodic wake-up is charged to the iGPU-bound frame budget.
- **Everything in a daemon.** A daemon that also reads the desktop bus needs a client library, and the shell becomes a client of a proxy for facts it could read itself.

## Decision

Four pieces, each the smallest thing that does its own job:

- **Hyprland** owns windows, workspaces, animations and input. cattinum contributes config, not a compositor.
- **`hypr/`** is a Lua config tree: `hypr/hyprland.lua` hand-written, `hypr/config/**` generated from the colour source except `keybinds.lua` and `variables.lua` (ADR 0002).
- **`core/`** is one Rust crate (`cattinum` package, `cattinum_core` lib, `cattinum-core` bin) holding an event-driven daemon. It is the **only** place periodic work may live, and only on a stop-responsive timer. Dependencies are `std` + `serde`, `serde_json`, `toml` — no tokio, no `nix`, no `libc`, `unsafe_code = "deny"`.
- **`quickshell/`** is the QML front end on QuickShell 0.3.2 (measured: `Quickshell 0.3.2`, distributed by Arch Linux): bar, OSD, notifications, control centre, wallpaper.

The law that keeps the split honest is **zero polling shell loop**: no `while true; do … sleep`, no QML `Timer` spawning a subprocess to read state, no D-Bus or Hyprland socket polling from a script. Blocking on one event is allowed; so is a `/proc` sampler inside the daemon that wakes on a channel and releases immediately on stop (`docs/SPEC.md` §5, the gate's `no-polling` row).

Two profiles, `beauty` and `eco`, are the whole performance dial, and switching them must not need a re-login (ADR 0002, `scripts/toggle-profile.sh` at T022). One colour source, `theme/catppuccin-mocha.toml`, generates every surface including the terminal trio (T004).

## Consequences

- The IPC contract is load-bearing before any widget exists: `docs/ipc-protocol.md` and the daemon land together in T006, and **T008 onward consumes them**. Inverting that order is how a daemon and a shell end up matching each other by trial and error instead of by contract.
- Every feature added later has to answer "which process owns this" before it is written. Periodic work → daemon. Desktop-bus reads → shell (ADR 0003). Presentational state → `quickshell/state/Ui.qml`. A new `while sleep` in a script is a gate `FAIL`, not a style opinion.
- Staying `std`-only is a **requirement on T006**, not a proven mechanism. The unresolved parts are listed as open in `docs/SPEC.md` §8 and stay there until measured: how `std` catches SIGTERM/SIGINT without a crate, what wakes a blocking `accept()`, how a stale socket is distinguished from a live one. The gate only demands that a second start succeeds without anyone deleting a file by hand.
- QuickShell 0.3.2 has **no global-shortcut API a shell can register**, so every key goes through a Hyprland binding that calls a script (`docs/keybinds.md`). The wallpaper picker's open/close handoff is a request file on disk for the same reason — a workaround for a missing API, not an architecture to grow.
- `cattinum-core` is never placed on `$PATH`: scripts and the session entry resolve it by name inside the repo build tree.
