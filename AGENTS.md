# AGENTS — Engineering and working rules

> Language boundary: the collaboration-facing documents — this file and the PR/issue templates — are
> English, because an agent or a contributor picking up this repository reads them first and reads all
> four of this owner's repositories the same way. The project narrative (task registry, task docs,
> commit messages) stays Vietnamese: it is the owner's working log, and machine-translating engineering
> claims would put doubt into the sentences that carry evidence. `CONTRIBUTING.md` is the English entry
> sequence; it repeats no rule — this file stays the source of truth.

## Measured baseline (2026-11-26, dev machine)

| Component | Version | Notes |
|---|---|---|
| Rust | `rustc 1.100.0` / `cargo 1.100.0` | workspace lives in `crates/`, `target/` is set to `crates/target` |
| Quickshell | `quickshell 0.3.2-1` (LGPL-3.0-only) | the UI's runtime: `qs -p shell`, `qs ipc call cattinum …`, `qs kill --pid` |
| Qt | `qt6-declarative` / `qt6-base 6.12.1-1` | QML engine + `qmllint`; `qmake6 -query QT_INSTALL_QML` locates the modules |
| GJS | `2:1.90.2-1` | tools only (`tools/tray-stub.js`, `tools/pill-scan.gjs`), not the UI runtime |
| Hyprland | `0.57.2` | **Hyprland-only**; `Hyprland --verify-config` is used as a gate |
| Node | `v26.13.1` | only for the headless tests in `shell/test` |
| ghostty | terminal | installed on the dev machine; bound to `SUPER+RETURN` in `hypr/hyprland.conf` (the nested evidence session launches `xterm` instead) |
| Absent | `sass`, `slurp`, `ripgrep`, `brightnessctl`, `hyprpaper`, `hyprlock`, `mako`, `rofi/fuzzel/wofi`, `greetd` | the design accounts for this; never assume they exist |

## Sources of truth

| Document | Owns |
|---|---|
| `docs/TASKS.md` | task registry — the ID links branch/commit/PR/task doc |
| `docs/FEATURE_MATRIX.md` | the parity ledger against the upstream shell |
| `docs/ASSET_SOURCES.md` | origin and license of every binary asset under `assets/` |
| Repo | the actual code; when a document is stale the repo wins, but the document is fixed in the same PR |

Read only the documents relevant to the work in hand. Do not reload a whole spec for one small change.

## Conventions

- Rust: `snake_case`, one module one responsibility; no dependency beyond what the workspace
  manifest records **and** the owner approves.
- UI: QML (`PascalCase` types, one surface per file) with pure presentation in `shell/lib/*.mjs`;
  theme values live only in `shell/Theme.qml`.
- Every source file `.rs .qml .mjs .ts .conf .html` carries an SPDX + copyright header (LA2).
- The UI does not read state by spawning `hyprctl`/`wpctl`; state arrives through Quickshell bindings or a
  lease from `cattinum-core`. Actions go through `shell/lib/dispatch.mjs` only.
- Every tunable value has exactly one authoritative source.
- No `sudo`, no package installs, no `curl | bash`; a step that needs root **prints the command** for the
  user to run.
- Never touch another desktop session: everything a dev run starts lives in `instanceName: cattinum`,
  `$XDG_RUNTIME_DIR/cattinum`, and a nested compositor with its own pidfile and timeout.

## Gate

`./bin/cattinum check` (= `tools/verify.sh`) is the single gate: repository laws → Rust (fmt/clippy/test) →
UI headless (`qmllint` over `shell/*.qml` + `node --test shell/test/`) → `Hyprland --verify-config`
→ `tools/nested-test.sh` (the offline machine check of the capture loop: JSON, geometry, visibility, pill
bbox, the three click-evidence layers L-A/L-B/L-C, and the error path of `tools/nested.sh`)
→ `tools/cattinum-test.sh` (runtime orchestration offline: the daemon, the CLI and the UI lifecycle
against a fake core and a fake `qs`).
A missing prerequisite **FAILs with `MISSING <tool>`** rather than skipping silently. Laws report, they
never repair themselves.

The UI tier needs no generated files: `qmllint` resolves the `Quickshell` module from the Qt installation
(`qmake6 -query QT_INSTALL_QML`). If that module is missing the gate fails with `MISSING`, not a skip.

Visual evidence: `tools/nested.sh` is agent-run with `CATTINUM_ALLOW_WINDOW=1`, has a 25 s default timeout,
and cleans up through its own pidfile. A frame only counts as evidence when the two states differ
byte-for-byte. Captures land in a per-run staging dir and move into `docs/evidence/` only after the last
assertion; evidence for a UI reaction is measured on the **bar band** the compositor reports, not on the sha
of the whole window. Screenshot and screen-capture paths are kept distinct.

## Working mode — process scaled to risk

- **Tiny**: look → fix → run the relevant tier. No Task ID needed.
- **Task**: its own branch, or handed between chats → Task ID + registry row + task doc + PR.
- **Stage**: one spec and one plan per stage, checkpoint with the user before code.

Every task: one branch, one PR; the agent **stops at the PR** and the user does the merge.

## Machine-local launcher (dev machine only)

The shell also starts from the Hyprland app grid: `~/.local/share/applications/cattinum-shell.desktop`
calls `ghostty -e ~/.local/bin/launch-cattinum`, which prints the branch/commit under test and then runs
`bin/cattinum start` on the live desktop (idempotent — an already-running daemon/UI is reused; stop it
again with `bin/cattinum stop`). The full wayland session stays `start-cattinum` +
`~/.local/share/wayland-sessions/cattinum.desktop`. The wrapper itself lives outside the repository —
launcher changes are made in `~/.local/bin/launch-cattinum`, never in a repo file.
