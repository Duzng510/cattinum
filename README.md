# cattinum

A lightweight Wayland desktop shell for Hyprland on an iGPU laptop: a Rust event-driven daemon (`cattinum-core`), a QuickShell 0.3.2 QML front end, Hyprland Lua configuration, and Catppuccin Mocha generated from one colour source.

Visual mood board — layout rhythm and spacing only; no files, shaders, fonts or code are copied: [ooNyxoo/umbriel-dots](https://github.com/ooNyxoo/umbriel-dots).

## Status

Early scaffold: repository governance, the headless gate, CI and the theme generator (`theme render` / `theme check`), which now owns ten files across `hypr/`, `quickshell/theme/` and `terminal/`. Nothing here is installed on a live session; features land task by task per `docs/SPEC.md` §6. `docs/architecture.md` is the process/module map and `docs/keybinds.md` the user-facing binding reference — no key is bound on disk yet, since `hypr/config/keybinds.lua` is T015.

## Requirements

- EndeavourOS/Arch, Hyprland 0.57, GNU Bash, zsh.
- `rustc` >= 1.85 (MSRV floor of `core/`) and `cargo` on `PATH`: the Rust rows of the gate report `FAIL`, not `SKIP`, when the toolchain is missing.
- Host tools for later steps only: QuickShell 0.3.2, `qmllint`, `grim`, `wl-copy`, `wpctl`, `brightnessctl`, `playerctl`, `ghostty`, `starship`, `fastfetch`. The headless gate runs without them.

## Quickstart (clean clone)

```sh
git clone https://github.com/Duzng510/cattinum
cd cattinum
bash tools/verify.sh
```

The repo never writes to a live session. Installation is an explicit owner-run `bash scripts/bootstrap.sh --apply` — see Configuration · Desktop shell install below.

## Configuration

- Hyprland: Lua config under `hypr/` (`hyprland.lua` entry; `config/variables.lua` holds `mainMod`).
- Theme: one colour source, `theme/catppuccin-mocha.toml`; regenerate with `cargo run --manifest-path core/Cargo.toml -- theme render`, verify with `... -- theme check` (exit `4` when the tree is stale). Generated outputs are listed in `AGENTS.md`.
- Profile: `hypr/hyprland.lua` reads the active name from `$XDG_STATE_HOME/cattinum/profile` and falls back to `beauty`.
- Terminal: `terminal/ghostty/config`, `terminal/ghostty/profiles/{beauty,eco}.conf`, `terminal/starship.toml` and `terminal/fastfetch/cattinum.jsonc` are generated from the same source, including the 16-slot ANSI ramp under `[terminal.ansi]`. They stay repo-side: no file here is linked into `$XDG_CONFIG_HOME` yet, and launching ghostty with a profile layer is `scripts/terminal.sh` (T014).
- Desktop bus: `cargo run --manifest-path core/Cargo.toml -- daemon --stdout` speaks NDJSON on the pipes, `... -- daemon` serves `$XDG_RUNTIME_DIR/cattinum/core.sock`. `SIGTERM` and `SIGINT` take one shutdown path that unlinks the socket; a stale one from a killed daemon is taken over by the next start. Frames and refusals: `docs/ipc-protocol.md`.
- Session: `bash scripts/start-session.sh` starts the daemon, owns `$XDG_RUNTIME_DIR/cattinum/` (`hypr.sig`, `core.pid`), and hands off to `start-hyprland -- --config <repo>/hypr/hyprland.lua`; `... --stamp` is the branch `hypr/hyprland.lua` calls from inside the session. The pass-through itself is still **chưa đo** (`docs/SPEC.md` §8), so nothing here is wired into a live session yet.
- Desktop shell install: `bash scripts/bootstrap.sh` prints the plan and changes nothing (`--status` reads the plan, the disk and the manifest); `bash scripts/bootstrap.sh --apply` and `bash scripts/rollback.sh` are **owner-run only**. Apply preflights every destination first and labels each `CREATE`, `OK` or `CONFLICT` — one conflict refuses the whole batch, with no link made, no backup taken and no manifest written, and a missing `core/target/release/cattinum-core` exits `3`. Each pair installed by this repo is recorded as one `state`, `source`, `destination` row in `$XDG_STATE_HOME/cattinum/bootstrap-manifest.tsv`; `rollback.sh` unlinks exactly those, only while the target still resolves inside the repo, and is not `git checkout main -- paths`. Until the owner applies it, `hypr/` is a repo directory and the session in use keeps its own `$XDG_CONFIG_HOME/hypr`.
- Docs: `docs/SPEC.md` (Vietnamese, authoritative, verbatim), `docs/HOUSE_RULES.md` (vibe v1.12, verbatim), `docs/TASKS.md` (registry), `docs/architecture.md` (process model, generated targets, install location), `docs/keybinds.md` (Vietnamese keybinding reference), `docs/ipc-protocol.md` (the bus contract), `docs/adr/` (decision records).

## Check command

`bash tools/verify.sh` is the single gate; CI runs the same script as the required `verify` job.

- `bash tools/verify.sh` — headless verdict. Each check prints `PASS`, `FAIL` or `SKIP (<reason>)`; the last line is the verdict.
- `bash tools/verify.sh --live` — adds on-session probes (never run on CI).
- `bash tools/verify.sh --break "<row>"` — plants the row's fault in `tools/out/` fixtures, runs the gate, requires that row to print `FAIL` (`GATE: FAIL`, exit 1) and cleans up. Never mutates tracked files.

Verdict lines (stdout, literal):

| Condition | Literal | Exit |
| --- | --- | --- |
| No `FAIL` (`PASS` and `SKIP (reason)` only) | `GATE: PASS (<a> pass, <s> skip)` | `0` |
| At least one `FAIL` | `GATE: FAIL (<N> check(s) failed, <a> pass, <s> skip)` | `1` |
| Repository has no commit | `GATE: SKIP (pre-init)` (nothing can be judged) | `2` |

`SKIP (<Tnnn> chưa DONE)` is read from the `Status` cell of that row in `docs/TASKS.md` — never inferred from which files exist. A missing artifact of a started (`DOING`/`DONE`) row is `FAIL`. `FAIL` wins over `SKIP`.

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Success (`GATE: PASS`) |
| `1` | General failure / `GATE: FAIL` |
| `2` | `GATE: SKIP (pre-init)` — no commit; not green |
| `3` | Missing tool or required artifact — `screenshot.sh` without `grim`/`wl-copy`, `bootstrap.sh` without the release binary |
| `4` | Stale tree (`theme check`) |

Unallocated codes must be recorded in this table before any code returns them. `tools/verify.sh` never uses `3`.

### Law index

Which house law the gate enforces where, and from which task (`docs/HOUSE_RULES.md` v1.12; `SR#5` is the repo's name for L25).

| Law | Gate enforcement | From task |
| --- | --- | --- |
| L02 | Missing required artifact = `FAIL`; step of a not-started row = `SKIP (<Tnnn> chưa DONE)`; no commit = `SKIP (pre-init)` exit `2`; registry `docs/TASKS.md` has exactly four columns `ID`, `Task`, `Status`, `Notes/PR` with `Status` in {TODO, DOING, DONE, DROPPED} | T001 (minimal audit), T013 (full) |
| L03 | Verdict prints real counts (`<a> pass, <s> skip`); claims are checked against on-disk state | T001 |
| L04 | Self-test on injected leaks; `--break` mandatory for the injected-leak self-test, secret/machine-path scan and required audit | T001, T008, T013, T018, T021 |
| L05 · L06 | CI and local run the same gate script; the `verify` job is a required check with no top-level `paths:` filter | T001, T013 |
| L07 | `--break` fixtures live in `tools/out/` or a temp dir, never in measured trees | T001 |
| L08 · L09 | Registry row = one line + one citation, evidence in `docs/tasks/`; tracked text is English, user-facing text is Vietnamese | T001, T005 |
| L14 | Law numbers, paths, flags and interface names are verified before they are written | every task |
| L15 | Scanner: absolute machine paths, repo-escaping relative paths and secret patterns over tracked files | T001 |
| L17 | Missing secret scanner is `FAIL`, not skip; the same gate runs in CI on every PR and push to `main` | T001 |
| L18 | New crate needs an explicit yes + licence note; `cargo tree -e features` | T003 |
| L19 | `bootstrap.sh` dry-run default, manifest, conflict guard, `rollback.sh` undoes | T012 |
| L20 · SR#5 | Due ADRs exist in `docs/adr/` (missing = `FAIL` naming the owning task; not yet due = `SKIP (<Tnnn> chưa DONE)`); unmeasured numbers keep an explicit placeholder flag, unchosen commands keep `—` | T002, T016, T005 · every task |
| L21 | No restating code, no change narration, no commented-out code, no `TODO` without a task ID | every task |
| L10 · L12 · L13 · L16 | Not enforced by the gate; text lives in `docs/HOUSE_RULES.md` and is not repeated here | every task |

## Licence

All Rights Reserved — see [LICENSE](LICENSE). Nothing here may be copied, modified or redistributed without prior written permission from the copyright holder.

Reasoning, and the rule that keeps the GPL-3.0-derived visual reference out of the tree: [ADR 0004](docs/adr/0004-licence-all-rights-reserved.md).
