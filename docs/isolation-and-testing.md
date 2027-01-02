# Isolation and testing

This shell runs on a machine in daily use; isolation is stricter than features (`docs/SPEC.md` §7).

## Isolation contract

- The repo is standalone: it never reads, imports or references anything outside its own tree, and never copies files from the session running now (live Hyprland, ghostty/starship/fastfetch configs).
- Never write into a live session: Hyprland, D-Bus, autostart or startup state. cattinum's config is loaded only by a session that adopted it.
- The running session owns `$XDG_CONFIG_HOME/hypr` — that is the real collision. cattinum never symlinks into it until the owner runs `scripts/bootstrap.sh --apply`.
- Until adoption the shell is not installed by design; the theme renderer and `scripts/toggle-profile.sh` write only inside the repo and `$XDG_STATE_HOME/cattinum/`.
- After adoption the write mode changes and is re-declared: every write outside the repo and `$XDG_STATE_HOME/cattinum/` is owner-run, and `bootstrap.sh --status` is printed first.

## Read-only sources (closed list)

A new external read source gets a row here before any code reads it.

| Source | Used for | Owner task |
| --- | --- | --- |
| `/sys/class/backlight/*` | OSD brightness device | T007 / T008 / T015 |
| `fc-list` — family presence (`:family=`) and Vietnamese coverage (`:lang=vi:family=`) | Vietnamese font coverage check | T004 |
| `ghostty +validate-config`, `starship module directory`, `fastfetch --config` / `--list-modules` — the tools report on a repo file; each one also reads its own system facts (fastfetch: os-release, `/proc`, `/sys`) | terminal trio acceptance | T004 |
| XDG variable resolution (`$XDG_PICTURES_DIR`, `$XDG_CONFIG_HOME`, `$XDG_RUNTIME_DIR`, `$XDG_STATE_HOME`) — path only, no file content | path resolution | T003 / T006 |
| `$XDG_STATE_HOME/cattinum/profile` — file content, inside the state dir the shell itself owns | active profile name read by `hypr/hyprland.lua` | T003 |
| `/proc/stat`, `/proc/meminfo`, `/proc/<pid>/cmdline` | pidfile trust by argv (T007), baseline footprint and telemetry sampling | T007 / T016 / T023 |
| `$PATH` — name lookup of `cattinum-core` and `start-hyprland` only, no config or state read from there | session launch | T007 |
| Installed Qt6/QuickShell type info — `/usr/lib/qt6/bin/qmllint` plus `Quickshell/**/*.qmltypes` and their `qmldir`; the gate copies one Hyprland `_Ipc` `.qmltypes` into a `tools/out/qml/shim/` `-I` directory because `Quickshell.Hyprland`'s own file is an empty `Module {}` | member existence for the QML rows (`OSD sources`) | T008 |
| Installed Qt6 QML runtime — `/usr/lib/qt6/bin/qmltestrunner` **executed** (not read) on one generated probe file, under `env -i` with only `PATH`, `HOME` and `QT_QPA_PLATFORM=offscreen`, importing `QtQuick`/`QtTest` and nothing from this repo; QuickShell is never imported because its plugins are static linktargets | the name a shell singleton may use (`singleton names`) | T008 |
| Hyprland compositor state through the QuickShell `Hyprland` object — workspace list, focused-workspace change, and a pill's `activate()`; read at most, and only from a shell that is actually running, which no gate row launches | bar workspace pills | T008 |
| PipeWire node state through the QuickShell `Pipewire` object — `defaultAudioSink`/`defaultAudioSource` volume and mute, properties only, never a write | OSD audio cards | T008 |
| A session bus of the gate's own: `dbus-daemon` and `busctl` resolved by name from `$PATH`, plus the `session.conf` profile `--session` loads. The address, socket, pid file and every reply live under `tools/out/notification-claim/`, the calls run under `env -i`, and `DBUS_SESSION_BUS_ADDRESS` of the machine running the gate is never passed in | the notification name guard (`notification claim`) | T011 |
| A live Hyprland compositor read by a hand-run probe, never by a gate row: a second `qs -p quickshell/shell.qml` instance started from the repo tree inside `dbus-run-session`, so its bus is private while its layers are real, measured with `hyprctl layers` and torn down by the pid the probe recorded. It writes `tools/out/` plus the runtime log QuickShell owns at `$XDG_RUNTIME_DIR/quickshell/by-id/<id>/`, and the daemon already holding `org.freedesktop.Notifications` on the session bus is left running | the card measurements in `docs/tasks/T011-notifications.md` | T011 |

Resolving an XDG path never grants reading content outside the repo and `$XDG_STATE_HOME/cattinum/`. Even read-only, never touch the live session's `hypr/`, `ghostty/`, `starship/` or `fastfetch/` configs.

## Runtime state ownership

| State | Single writer |
| --- | --- |
| `$XDG_RUNTIME_DIR/cattinum/core.sock` | daemon: creates on start, removes on shutdown |
| `$XDG_RUNTIME_DIR/cattinum/hypr.sig` | `scripts/start-session.sh` creates; `scripts/toggle-profile.sh` only reads and compares |
| `$XDG_RUNTIME_DIR/cattinum/core.pid` | `scripts/start-session.sh` creates and removes; the daemon never writes it |
| `$XDG_STATE_HOME/cattinum/` theme and profile state | theme generator and `scripts/toggle-profile.sh` |
| `$XDG_STATE_HOME/cattinum/wallpaper-candidates`, picker counter | `scripts/set-wallpaper.sh` only |

Teardown removes `$XDG_RUNTIME_DIR/cattinum/`. A crashed session leaves a stale `hypr.sig`, which simply does not match the next instance; `scripts/start-session.sh` deletes it before the handoff so a reload can never be aimed at an instance that is already gone.

## Isolated testing

- The gate (`bash tools/verify.sh`) is headless and never runs `--live` on CI; `--live` adds manual on-session probes only.
- Fixtures that prove the gate red live in `tools/out/` (gitignored) or a directory from `mktemp -d`. Never mutate or delete tracked files to prove a failure.
- `--break <row>` plants the row's fault under `tools/out/break/…`, runs the gate, requires `FAIL` on that row (`GATE: FAIL`, exit 1), then removes the fixtures.
- Content scanners read `git ls-files` minus a closed exclusion list: `docs/SPEC.md` and `docs/HOUSE_RULES.md` (verbatim owner copies) and `tools/verify.sh` (the scanner's own source).
- Session-dependent behavior is judged in sandboxes: fabricated `$HOME` for session entry (T021), a stub bus for autostart parity (T018), env + pidfile checks for the launcher handoff (T007).
- `scripts/start-session.sh` runs under `env -i` with a fabricated `$HOME`, all four `$XDG_*` directories under `tools/out/launcher/`, and stub `cattinum-core` and `start-hyprland` in a `PATH` directory of its own. `--backlight-sysfs` is injected on every call, so the host's `/sys/class/backlight` is never opened and the row does not need a laptop; the daemon that comes up is the stub, and the row reads `/proc/<pid>/cmdline` back to prove which file actually ran. No live compositor is contacted — the handoff goes to a stub that blocks until the row signals it.
- The `XDG_RUNTIME_DIR`-absent half of that row puts `mktemp`, `rm` and `rmdir` shims first on `PATH`: each writes its own argv to `tools/out/launcher/guard.log` and exits `127` without touching a filesystem. A launcher that failed its session-directory guard is therefore caught by the command it asked for (`mktemp /.hypr.sig.XXXXXX`), not by whether `/` happens to be writable — the row must not gain or lose coverage from the user running it, and it never writes to `/` either way.
- `hyprland --verify-config` runs against the repo's own `hypr/hyprland.lua` with `XDG_STATE_HOME` and `XDG_RUNTIME_DIR` aimed at `tools/out/`: it reads no live Hyprland config, never binds the running instance's socket, and writes nothing outside the sandbox.
- The terminal trio probes run under `env -i` with a fabricated `$HOME` and all four `$XDG_*` directories under `tools/out/`, and the only files named on their command lines are repo paths: no `STARSHIP_CONFIG`, `FASTFETCH_CONFIG` or user ghostty config is inherited, and the terminal configs of the session in use are never opened. `fastfetch` still reads system facts on its own, which is why it appears in the read-source list above.
- The Rust rows build inside the repo: `core/target/` for the real crate, a `tools/out/break/` clone for break fixtures. No cargo command in the gate writes outside those two directories.
- The QML rows run `qmllint` on repo files with `-I` aimed at the installed type info and at `tools/out/qml/`; the binary is never *launched*, so no window is created, no Hyprland or PipeWire object is reached, and `$XDG_CONFIG_HOME` is not consulted. `--break "OSD sources"` edits a copy under `tools/out/break/qml-root/` — the plants change shipped widgets, so the copy is the restore. A host without Qt6 `qmllint` or without QuickShell type info gets `SKIP`, per the closed list below; the matching `--break` case then says `the planted fault cannot be measured` rather than passing.
- The three source scanners of the `QML parameters + view clauses` group (`QML parameters`, `view clauses`, `positioner size`) read repo `.qml` files and write fixtures under `tools/out/qml-selftest/` only, so they run identically on CI and here. They exist because the linter's coverage has a floor: measured on this host, `qmllint` 6.12.1 exits `0` on `Row { padding: 6; implicitHeight: 28 + padding * 2 }`, while loading the same file reports `Invalid property assignment: "implicitHeight" is a read-only property` and aborts the config. What cannot load a config is a **runner**, not any headless process: QuickShell ships `linktarget` targets rather than a plugin `.so`, so a bare `qml`/`qmltestrunner` import of `Quickshell` fails and the CI box has no compositor to render into either. `qs -p quickshell/shell.qml` on a real Wayland session does load the config, and that is how every QML measurement in `docs/tasks/` was made — a second instance on the live compositor, listed in the read-source table, with its session bus kept private. No gate line claims a load verdict; whether the config loads stays the owner's live run.

- The `singleton names` row (T008) is the one gate row that *executes* a Qt binary instead of reading its type info: `/usr/lib/qt6/bin/qmltestrunner` runs a generated `TestCase` under `QT_QPA_PLATFORM=offscreen` and `env -i` (`PATH`, `HOME` only), on a probe file that imports `QtQuick`/`QtTest` and nothing from this tree. It creates no window on a real display, opens no Hyprland, PipeWire or D-Bus object, reads no `$XDG_CONFIG_HOME`, and writes one file under `tools/out/qml-singleton/` that the row deletes before printing its verdict. What it asks is narrow on purpose: whether a name the shell wants to declare is already exported by `import QtQuick` — measured on this host, that ambient table owns `Palette`, and the shadowing produced a mounted widget whose every colour read came back `undefined`.
- The `window geometry` row (T008) reads repo QML and nothing else — one `awk` pass over the tracked `quickshell/**/*.qml` for the anchors form and the size clauses a window is given — so it introduces no read source, launches no binary and prints the same verdict on CI and on this host. `--break "window geometry"` copies `quickshell/` to `tools/out/break/qml-window-root/` and plants one fault per run (the list anchors form, a deleted implicit size, a direct window `height`); each plant proves it landed in the copy and then has to name the guard it is meant to trip.
- The `UI state` row (T010) reads repo files and nothing else: no `qmllint`, no daemon, no session, so it runs identically on CI and on this host. `--break "UI state"` copies `quickshell/` to `tools/out/break/ui-root/` and plants one fault per run (a second caller, a property nobody reads, a widget that writes state directly, a device import, a timer, a missing pragma, an unregistered singleton); each plant proves it landed, and each then has to name the guard it is supposed to trip, so a fault that reddens the row for an unrelated reason is reported as a miss rather than a win.

- The `notification claim` row (T011) starts a session bus of its own with `dbus-daemon --session --address=unix:path=tools/out/notification-claim/bus --fork`, runs every ask under `env -i` with only `PATH`, `HOME`, `XDG_RUNTIME_DIR` and that address set, and kills the daemon before it prints its verdict (a still-running bus is itself a fault the row reports). `dbus-run-session` is not used because it puts its socket in the system temporary directory regardless of `TMPDIR`, which would leave the sandbox and trip the path scanner at once. The already-owned half cannot be produced this way — measured on this host, `busctl`, `gdbus` and `dbus-send` all release a name as they exit — so a stub `busctl` is placed first on `PATH` and prints a reply built from the real one, with its own argv logged so the row proves the command that ran is the command `Notifications.qml` declares. `--break "notification claim"` copies the guard file and its task doc into `tools/out/break/notification-root/` and plants one fault per run; the last plant leaves every source law green and mispoints the D-Bus call instead, which is what shows the live half is doing the work rather than agreeing with the file.

- The `IPC client` row (T009) drives the same built `cattinum-core` in **stdio mode only**: the frames go in and out of a pipe, `core.sock` is never opened or created, and the only files written are `tools/out/ipc-client/ask.ndjson` and its answers. Measured, not assumed — a run with `XDG_RUNTIME_DIR` aimed at an empty directory replies correctly and leaves that directory uncreated, so stdio mode touches no runtime state. `--break "IPC client"` copies the three artifacts the row reads (`quickshell/`, the protocol doc, `core/src/`) into `tools/out/break/ipc-root/` and plants one fault per run; the live half of the row always runs the shipped binary, so a plant can never make the daemon agree with a tampered document.

## Rollback

Two different things are called rollback:

- `scripts/rollback.sh` (T012) undoes symlinks from the manifest: it removes only links this branch added to `$HOME` whose target still points inside the repo; a retargeted link is skipped; it never touches Git.
- Reverting a merged PR is `git revert` on the commit, or deleting files explicitly. `git checkout main -- paths` does not remove new files and is not a rollback.

## Gate model

- Three states per check: `PASS`, `FAIL`, `SKIP (<reason>)`; `FAIL` wins.
- `SKIP (<Tnnn> chưa DONE)` is read from the `Status` cell of the owning row in `docs/TASKS.md`: a step runs when its owner is `DOING` or `DONE`, and skips while the owner is `TODO`/`DROPPED`. A step with no owning row in the registry is a gate error.
- Other `SKIP (<reason>)` values exist only for the closed list: Hyprland `--verify-config` when the binary is present; ghostty/starship/fastfetch checks when that tool is on `PATH`; Vietnamese font coverage when `fc-list` and the theme family are installed; QuickShell type info and `qmllint` rows when available; a Qt6 `qmltestrunner` for the `singleton names` row when one is installed and reports QtTest library 6; `--live` probes when the gate runs with `--live` in a live session.
- `GATE: SKIP (pre-init)` (exit 2) when the repository has no commit; never treated as green.
