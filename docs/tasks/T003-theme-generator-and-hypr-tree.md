# T003 — theme source, core renderer, modular Hyprland tree

## Delivered

- `theme/catppuccin-mocha.toml` — the single colour source: 26 Catppuccin Mocha entries verified against `catppuccin/palette` v1.8.0 (flavor `mocha`), 12 semantic roles, appearance geometry, font pair, 4 animation curves, 16 animation leaves and the two profiles. Every colour in the shell resolves through this file or nothing does.
- `core/` — the crate spec §2 describes: `Cargo.toml` (package, lib `cattinum_core`, bin `cattinum-core`, three dependencies), `Cargo.lock`, `src/theme.rs` (strict typed reader + validator), `src/render.rs` (deterministic emitter), `src/lib.rs`, `src/main.rs` (`theme render` / `theme check`, exit `0`/`1`/`4`), `tests/render.rs` (13 integration tests).
- Generated tree, produced by the renderer and never hand-written: `hypr/config/appearance.lua`, `hypr/config/animations.lua`, `hypr/config/profiles/beauty.lua`, `hypr/config/profiles/eco.lua`, `quickshell/theme/Theme.qml`. Each carries the generated-by/source banner.
- `hypr/hyprland.lua` — hand-written entry config: requires the two shared modules and the profile module named by `$XDG_STATE_HOME/cattinum/profile`, falling back to `beauty`.
- `tools/verify.sh` — the seven `Rust · theme · host tools` rows owned by T003 now measure instead of calling `check_unimplemented`, each with a `--break` fixture; `cargo` joined `REQUIRED_BINS` (11 → 12 binaries).
- `README.md` — status, toolchain requirement and the regenerate/check commands; `docs/isolation-and-testing.md` — the state-file read source and the two probe-isolation clauses.
- `docs/TASKS.md` — T001 and T002 rolled to `DONE` on the owner's instruction to carry the flip into this PR; T003 `TODO` → `DOING`.

## Gate slice registered at T003

| Row | What it actually measures |
| --- | --- |
| `cargo-fmt` | `cargo fmt -- --check` over `core/` |
| `cargo-clippy` | `cargo clippy --all-targets -- -D warnings` over `core/` |
| `cargo-test` | `cargo test` over `core/` |
| `render byte-stable` | two renders into two `tools/out` sandboxes, then `diff -r`; the five expected files must exist and be non-empty, so a renderer that writes nothing cannot pass |
| `generated-in-sync` | `theme check --root .` against the tracked tree |
| `theme check` | the exit-code contract on a sandbox: `0` in sync, `4` for an edited file, a deleted file and an unowned profile file, `1` for a broken theme source (and never `4`) |
| `hyprland-verify-config` | `hyprland --verify-config --config hypr/hyprland.lua` for both profiles with `XDG_STATE_HOME`/`XDG_RUNTIME_DIR` aimed at `tools/out` |

A missing `cargo` fails the first three rows and `tooling-audit` rather than skipping them: the spec's skip table has no "Applies when" clause for `cargo`, and inventing one is an owner decision. `hyprland` is host-optional, so that row alone prints `SKIP (hyprland binary absent)` — which is what CI will show.

## Yellow-light choices

- **Profile selection without a new variable.** `docs/SPEC.md` §7 keeps runtime state in `$XDG_STATE_HOME/cattinum/`, so the entry reads the active name from `.../cattinum/profile` (XDG fallback to `$HOME/.local/state`, default `beauty`) instead of a new `CATTINUM_PROFILE`. Only `beauty` and `eco` are accepted; anything else falls back rather than leaving the session with no profile. The state file itself is written by `scripts/toggle-profile.sh` (T022) — until that row lands nothing writes it and every session starts on `beauty`.
- **One writer per generated file.** `appearance.lua` owns `general` + `decoration.rounding*`; the profile files own `animations.enabled`, blur, shadow (including its colour) and opacity. `layout` therefore moved into the theme source instead of staying in a hand-written file, so no key has two authors.
- **`[lints.cargo] unused_dependencies = "allow"`.** `serde_json` backs the NDJSON bus, not the theme generator, so cargo reports it unused until T006 lands. The dependency set is pinned now, on purpose, with the reason recorded in the manifest rather than each crate being added by the task that first needs it.
- **`dwindle:split_color` is not in the tree.** Hyprland 0.57.2 has no such option (checked against the installed binary's option strings); the theme carries border colours under `general:col` only.
- **Fonts.** `Noto Sans` for UI, `Iosevka Nerd Font` for mono — both installed here with Vietnamese coverage per `fc-list :lang=vi`. The row that scores font coverage belongs to T004 and still skips.
- **`toml = "0.8"` stays.** The lock resolves 0.8.23 while crates.io carries 1.2.3. The version comes from `docs/SPEC.md` §2, so this PR does not upgrade it — ruled in § Owner rulings.
- **`cargo` added to `REQUIRED_BINS`.** Spec §5 lists it in the mandatory group, and a gate that skips its own Rust checks because a tool vanished is the failure mode that group exists to prevent. It changes the `tooling-audit` row (owned by T001, now `DONE`) from 11 to 12 binaries.
- **The entry requires only what exists.** `variables.lua` and `keybinds.lua` are later rows; requiring them now would make `--verify-config` fail on a missing module.
- **`qmllint` was run once, by hand, on the generated `Theme.qml`: 0 warnings.** No row was created for it — the QML rows belong to T008.

## Evidence

Toolchain measured on the target machine: `rustc 1.101.0 (4fe83d837 2026-12-22) (Arch Linux rust 1:1.101.0-1)`, `cargo 1.101.0 (6b5fa4792 2026-12-16)`. The MSRV floor `rust-version = "1.85"` is satisfied by that toolchain; the crate was never compiled against 1.85 itself, so the floor is declared rather than measured, and stays tracked debt (§ Owner rulings).

Normal run, with every file of this PR staged (19 files changed):

```
PASS | Hygiene | tooling-audit | 12 required binaries present
PASS | Hygiene | no-machine-paths | 28 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-escaping-paths | 28 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-secrets | 28 tracked files scanned for secret patterns and env files
PASS | Hygiene | no-gitkeep-or-empty-dirs | no .gitkeep and no empty directories
PASS | Hygiene | required-skeleton-files | 13 required skeleton files present
PASS | Hygiene | registry-format | registry has exactly four columns and valid statuses
PASS | Hygiene | self-test | planted leaks caught (machine-path, escaping-path, secret, env-file); clean control silent
PASS | Hygiene | licence | LICENSE starts with 'All Rights Reserved'; README '## Licence' first word matches
SKIP (T005 chưa DONE) | Hygiene | docs map
PASS | No polling | no-polling | no tracked shell scripts to scan
PASS | Rust · theme · host tools | cargo-fmt | rustfmt clean over core
PASS | Rust · theme · host tools | cargo-clippy | clippy --all-targets -D warnings clean over core
PASS | Rust · theme · host tools | cargo-test | cargo test: 4 target(s), 13 passed, 0 failed
PASS | Rust · theme · host tools | render byte-stable | 5 generated files written twice, byte-identical
PASS | Rust · theme · host tools | generated-in-sync | generated tree under . matches the theme source
PASS | Rust · theme · host tools | theme check | theme check exits 0 in sync, 4 on drift (edited, deleted, unowned profile), 1 on a broken source
PASS | Rust · theme · host tools | hyprland-verify-config | hyprland --verify-config prints config ok for beauty and eco in an isolated XDG_RUNTIME_DIR
SKIP (T004 chưa DONE) | Rust · theme · host tools | terminal trio
SKIP (T004 chưa DONE) | Rust · theme · host tools | fonts-vietnamese
SKIP (T006 chưa DONE) | Core IPC + lifecycle | daemon lifecycle
SKIP (T009 chưa DONE) | Core IPC + lifecycle | IPC client
SKIP (T016 chưa DONE) | Core IPC + lifecycle | telemetry
SKIP (T008 chưa DONE) | OSD sources | OSD sources
SKIP (T007 chưa DONE) | OSD sources | launcher handoff
SKIP (T008 chưa DONE) | QML parameters + view clauses | QML parameters
SKIP (T008 chưa DONE) | QML parameters + view clauses | view clauses
SKIP (T017 chưa DONE) | Screenshot + pidfile | screenshot
SKIP (T018 chưa DONE) | Autostart parity | autostart
SKIP (T011 chưa DONE) | Autostart parity | notification claim
SKIP (T012 chưa DONE) | Bootstrap + session entry | bootstrap
SKIP (T021 chưa DONE) | Bootstrap + session entry | session entry
GATE: PASS (17 pass, 15 skip)
```

Exit code `0`.

The same script on the CI runner (`verify`, clean clone, nothing installed by hand): `GATE: PASS (16 pass, 16 skip)`, exit `0` — one pass fewer than locally because Hyprland is absent there and the row prints `SKIP (hyprland binary absent)`, which is the closed-list reason the spec allows, not a skipped `T` row.

Each new row proved red against its own fixture (`bash tools/verify.sh --break "<row>"`, exit `1` in every case, tracked files untouched):

```
FAIL | Rust · theme · host tools | cargo-fmt | rustfmt wants changes in tools/out/break/rust-clone/core: ; Diff in tools/out/break/rust-clone/core/src/lib.rs:3: ;  pub mod render; ;  pub mod theme;
FAIL | Rust · theme · host tools | cargo-clippy | clippy reported: ; error: unused variable: `unused` ; error: unneeded `return` statement ; error: could not compile `cattinum` (lib test) due to 2 previous errors
FAIL | Rust · theme · host tools | cargo-test | cargo test exited 101: ; test gate_break_fails ... FAILED ; thread 'gate_break_fails' (398222) panicked at tests/render.rs:363:5: ; error: test failed, to rerun pass `--test render`
FAIL | Rust · theme · host tools | render byte-stable | two renders of one theme source differ: ; diff -r tools/out/break/render-a/hypr/config/profiles/beauty.lua tools/out/break/render-b/hypr/config/profiles/beauty.lua ; 19c19 ; <             color = "rgba(11111bee)",
FAIL | Rust · theme · host tools | generated-in-sync | theme check exited 4: ; stale: hypr/config/appearance.lua
FAIL | Rust · theme · host tools | theme check | edited generated file exited 0, expected 4 deleted generated file exited 0, expected 4 unowned profile file exited 0, expected 4 unreadable theme source exited 0, expected 1 and never 4
FAIL | Rust · theme · host tools | hyprland-verify-config | hyprland --verify-config rejected the tree: beauty exited 1: tools/out/break/hypr-tree/hypr/config/appearance.lua:4: unknown config key 'general.total_nonsense_key' eco exited 1: tools/out/break/hypr-tree/hypr/config/appearance.lua:4: unknown config key 'general.total_nonsense_key'
```

Every cargo break runs against a throwaway clone of `core/` under `tools/out/break/` that also carries copies of `theme/`, `hypr/` and `quickshell/`, so the crate's own path-dependent tests still pass there and the planted fault is the only failure. `theme check` goes red through a blind checker — the fixture substitutes a checker that always exits `0`, which is precisely the inertness the row exists to catch.

The exit-4 contract is also asserted inside the crate: `the_cli_renders_then_reports_a_fresh_tree` runs the built binary, expects `0` on a fresh sandbox, plants a hand edit and expects `4` with `stale: hypr/config/animations.lua` on stderr.

Hyprland measured directly, outside the gate, in `tools/out` sandboxes only:

```
profile=beauty rc=0 (config ok)
profile=eco    rc=0 (config ok)
baseline copy (beauty)                         rc=0  config ok
unknown key in appearance.lua (beauty)         rc=1
missing module                                 rc=1
unknown key in eco.lua (eco)                   rc=1
unknown key in eco.lua (beauty)                rc=0  config ok
state file says lunar (eco broken too)         rc=0  config ok
state file says lunar, tree clean              rc=0  config ok
state file absent                              rc=0  config ok
```

The pair "broken in `eco.lua` only: `rc=1` when the state file says `eco`, `rc=0` when it says `beauty`" is the proof that the profile file named by state is the one actually loaded — a `require` that silently resolved to a single module would pass both. Nothing was written to the live session: the probe's `XDG_RUNTIME_DIR` stayed empty afterwards and no stray log appeared.

Dependencies: 21 packages in `Cargo.lock` (the crate plus 20). Licences from the crates' own manifests in the local registry cache — `Apache-2.0 OR MIT` for all but `memchr` (`Unlicense OR MIT`), `winnow` (MIT), `zmij` (MIT) and `unicode-ident` (`(MIT OR Apache-2.0) AND Unicode-3.0`). `cargo tree -e features` shows zero occurrences of `preserve_order`, so `default-features = false` on `serde_json` does what spec §2 claims. One measured correction to that reasoning: `indexmap` (with `hashbrown`) is in the tree anyway, pulled by `toml_edit`, not by `preserve_order` — the surface is still closed, but the crate list is not as small as the spec's justification implies.

`core/target/` occupies 159M; it is gitignored and never committed.

## Owner rulings (2027-01-01)

- **`toml` stays at `0.8`.** No 1.2.3 upgrade inside this row; if the version moves at all it is a separate later task carrying its own lockfile evidence. `Cargo.lock` pins `toml 0.8.23` and the transitive set that comes with it.
- **MSRV stays declared, not proven.** `rust-version = "1.85"` stands as spec §2 writes it and no 1.85 toolchain was installed for this PR. Recorded as tracked debt in plain terms: **the floor has never been compiled against a real 1.85** — every measurement here ran on `rustc 1.101.0`. The first honest proof is an MSRV job (a pinned-toolchain step or a CI matrix entry), which is a later row's call and is not claimed in this one.
- **Merge strategy stays squash.** The shape block's rule is unchanged and PR #1/#2 keep the merge commits they landed with — no history is rewritten. From PR #3 onward, squash is the intended path.
- **Dependency reasoning corrected against measurement.** Spec §2 defends `default-features = false` on `serde_json` partly by suggesting the crate list is thereby smaller. Measured: `preserve_order` occurs zero times in `cargo tree -e features`, so the flag is not there to drop it — and `indexmap` plus `hashbrown` sit in `Cargo.lock` anyway, pulled by `toml_edit` under `toml 0.8.23`. What the flag does lock is `serde_json`'s own feature surface, nothing more. `docs/SPEC.md` is the owner's verbatim copy and is never edited inside the repo, so the reworded clause travels into the owner's spec source separately; this doc holds the measurement until that lands.
- Unchanged by the rulings and still open: the gate compiles `core/` on every run, so a cargo cache step in `gate.yml` is the cheap fix that touches no check. One candidate noted but deliberately not done here: `--locked` on the cargo rows, which would turn a stale `Cargo.lock` into a red row instead of a silent re-resolve.

## Rollback

Reverting this PR's merge commit removes `core/`, `theme/`, `hypr/`, `quickshell/theme/Theme.qml`, the seven gate rows and the two binary-group/doc edits; those rows return to `SKIP (T003 chưa DONE)` and `GATE: PASS` again with 10 pass. One caveat to handle by hand: the registry flip of T001/T002 rides in this commit, so a revert reopens those two rows in `docs/TASKS.md` even though their PRs are merged — restore both cells to `DONE` in the revert, or land the flip separately first. Nothing outside the repository is written by this task except `$XDG_STATE_HOME/cattinum/profile`, which no code here creates yet.
