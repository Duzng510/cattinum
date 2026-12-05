# Cattinum

A Wayland desktop shell for Hyprland: a Quickshell (QML) interface over a small
Rust system daemon, re-implementing the serpantinum shell experience with a
lighter live session.

Status: **R2 code-complete — twelve surfaces merged and validated on a live Hyprland session;
Human AC stays owner-level.**
`./bin/cattinum start` / `status` / `stop` bring the shell up and down on your real desktop;
nothing here installs a session or writes to `~/.config`. `./bin/cattinum status` reports
what is true today.

## Layout

| Path | Responsibility |
|---|---|
| `shell/` | Quickshell shell: QML surfaces + pure presentation in `shell/lib/*.mjs` |
| `crates/cattinum-core/` | Rust daemon + CLI: live feeds `sysinfo`/`clipboard`/`launcher`, over the declared feed registry (`screentime`/`gamma` still `unimplemented`) |
| `crates/laws/` | the repository laws that check licensing, safety and doc consistency |
| `hypr/` | Hyprland configuration (validated with `Hyprland --verify-config`) |
| `docs/` | task registry, feature parity, asset provenance |
| `tools/` | `verify.sh` (the single gate), `nested.sh` (visual evidence), `cattinum-test.sh` (runtime orchestration) |

## Quickstart

```sh
./bin/cattinum check          # six headless tiers: laws, Rust, UI, Hyprland config, nested capture, runtime
./bin/cattinum start          # bring up cattinum-core, then the Quickshell UI (instance "cattinum")
./bin/cattinum status         # one line for the daemon, one for the UI
./bin/cattinum stop           # close the UI instance, then shut the daemon down
```

**Prerequisite.** The daemon needs nothing special — it starts with no Wayland
display. The UI needs Quickshell (`qs`) on `PATH` and a
Hyprland session to draw on. `start` builds the Rust binary first if it is missing.

**What it touches, and how to read it.** Everything a `start` runs lives under
`$XDG_RUNTIME_DIR/cattinum`: the daemon's `core.sock`/`core.pid`, the UI's
`ui.pid`, and the `core.out` / `ui.log` / `ui.out` logs. `status` keeps the
states apart — a daemon can be *responding*, *not started*, or *stale* (a recorded
pid that no longer answers), and a live pid is never treated as proof the daemon is
healthy. `stop` closes the Quickshell process the pidfile recorded (`qs kill --pid`)
and then shuts the daemon down over its socket RPC.

**Scope.** `stop` signals only the processes this script recorded in its own
pidfiles — never another desktop session's processes.
Re-running `start` reuses whatever is already answering instead of spawning a
second daemon or a duplicate UI, and `stop` is safe to call more than once. Nothing
here installs a session or writes to `~/.config`.

## License & attribution

Copyright (C) 2026 Duzng510

Cattinum is a derivative work of **serpantinum**, Copyright (C) 2026
Illia Miroshnichenko — <https://github.com/ilyamiro/serpantinum>. Both works are
licensed under the GNU Affero General Public License version 3, or (at your
option) any later version (AGPL-3.0-or-later); the full text is in
[`LICENSE.md`](LICENSE.md). [`NOTICE.md`](NOTICE.md) records the upstream version
and commit this project was derived from, and states that no serpantinum asset is
redistributed here.
