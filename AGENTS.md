# AGENTS.md — cattinum

- **Edition:** `vibe` (`HOUSE_RULES_VIBE.md` v1.12)
- **Profile:** `UI app (web / desktop)` — `quickshell/**` · `CLI / script` — `core/` + `scripts/**`
- **Host / OS / Shell:** GitHub (public), EndeavourOS/Arch, zsh + GNU Bash, Hyprland 0.57
- **Merge method:** squash
- **Check command:** `bash tools/verify.sh`
- **Language:** tracked files, commits, PRs and gate output in English; user-facing text (OSD, picker, notifications, `docs/keybinds.md`) and owner reports in Vietnamese
- **Commit attribution:** `Co-Authored-By` and any AI credit trailer are forbidden

## Pointers

- `docs/SPEC.md` — authoritative design spec (Vietnamese, verbatim owner copy; never edited here).
- `README.md` — operative working rules: quickstart, gate verdicts, exit codes, law index, licence.
- `docs/HOUSE_RULES.md` — verbatim copy of `HOUSE_RULES_VIBE.md` v1.12; never edit inside the repo.
- `docs/TASKS.md` — the registry; its `Status` column is the only source the gate reads for skips.
- `docs/isolation-and-testing.md` — live-machine safety, allowed read-only sources, isolated testing, rollback.

## Layout and dependencies

- `core/` — Rust crate (`cattinum_core` lib, `cattinum-core` bin) with `core/tests/`; daemon, NDJSON IPC, theme generator, telemetry. Dependencies: `serde`, `serde_json`, `toml`, plus `libc` and `signal-hook` for the daemon's one `poll()` loop and its stop signals (ADR 0007; `docs/SPEC.md` §2 records that ruling and §8's open row points at it). Never depends on shell/QML code.
- `hypr/` — Hyprland Lua config: `hyprland.lua` entry; `keybinds.lua`, `variables.lua` hand-written.
- `quickshell/` — QuickShell 0.3.2 QML shell: bar, OSD, notifications, control centre, wallpaper, UI state, core client.
- `scripts/` — session entry (`start-session.sh`: daemon + `hypr.sig` + `start-hyprland` handoff), the UI helper scripts invoked from Hyprland keybinds, and the installer pair: `bootstrap.sh` (plan / `--apply` / `--status`, refuse-all preflight, writes `$XDG_STATE_HOME/cattinum/bootstrap-manifest.tsv`) and `rollback.sh` (unlinks exactly the `linked` rows of that manifest). `--apply` and `rollback.sh` are owner-run only.
- `theme/` — single colour source `catppuccin-mocha.toml`.
- `terminal/` — ghostty, starship, fastfetch config, all generated from the theme source (nothing here is linked into `$XDG_CONFIG_HOME` yet).
- `tools/` — `verify.sh` gate plus gitignored `out/` scratch and fixtures.
- `docs/` — spec, house rules, registry, design docs, ADRs, task evidence (`docs/tasks/`).
- Generated files (never hand-edit; change the generator and regenerate): `hypr/config/appearance.lua`, `hypr/config/animations.lua`, `hypr/config/profiles/*.lua`, `quickshell/theme/Theme.qml`, `terminal/ghostty/config`, `terminal/ghostty/profiles/*.conf`, `terminal/starship.toml`, `terminal/fastfetch/cattinum.jsonc`.

## Commands

- Gate: `bash tools/verify.sh` (verdict only; last line is the literal verdict; exit code per `README.md`).
- `bash tools/verify.sh --live` — adds on-session probes (never on CI).
- `bash tools/verify.sh --break <row>` — plants a fault in `tools/out/` fixtures and requires that row to print `FAIL`.
- Daemon: `cargo run --manifest-path core/Cargo.toml -- daemon --stdout` (NDJSON on stdin/stdout) or `-- daemon` (socket).
- Session: `bash scripts/start-session.sh` (daemon + runtime dir + handoff); `bash scripts/start-session.sh --stamp` is the in-session branch `hypr/hyprland.lua` calls. Never run it against the live `$XDG_RUNTIME_DIR` from the gate.
- Install: `bash scripts/bootstrap.sh` (plan) and `... --status` are read-only and safe to run; `bash scripts/bootstrap.sh --apply` and `bash scripts/rollback.sh` are **owner-run only** — never invoke either against the real `$HOME`.

## Repo conventions

- One registry row = one branch = one PR, base `main`: `<type>/tNNN-<slug>`; the owner merges; never push `main`.
- Row stays `DOING` with `PR #N` in `Notes/PR` while the PR is open; only the owner flips `DONE` on `main` after merge.
- Gate steps are keyed to their owning registry row: `TODO`/`DROPPED` prints `SKIP (<Tnnn> chưa DONE)`; `DOING`/`DONE` runs the step for real; a missing artifact of a started row is `FAIL`.
- Content scanners skip exactly three tracked paths: `docs/SPEC.md` and `docs/HOUSE_RULES.md` (verbatim owner copies) and `tools/verify.sh` (the scanner's own source).
- A new external read source gets a row in `docs/isolation-and-testing.md` before any code reads it.

## Skill routing

- `.rs` or `Cargo.toml` -> `rust-quality`; the repo gate is the verdict, no bare `clippy --fix` or `--all-features`.
- `.qml` -> no skill installed for this stack — say so plainly, do not substitute another stack's skill; match QuickShell 0.3.2 APIs only.
- `hypr/**/*.lua` or `scripts/*.sh` -> no skill; read-only probes; never mutate the live session.
- Generated theme files -> change the generator and regenerate; never hand-edit.
- `README.md` and `docs/SPEC.md` win over any skill.
