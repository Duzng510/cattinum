# T001 — skeleton, headless gate, CI workflow

Task row: `docs/TASKS.md` T001 · spec `docs/SPEC.md` §1, §5, §6 · branch `chore/t001-skeleton-and-gate`.

## Delivered

Skeleton in the spec §1 order: `AGENTS.md`, `docs/HOUSE_RULES.md` (verbatim copy, md5 `2745141c0b437faef632ac62c85f35fd`), `README.md` (quickstart, gate verdicts, exit codes, law index, licence, umbriel-dots credit line), `CONTRIBUTING.md`, `LICENSE`, `SECURITY.md`, `.editorconfig`, `docs/TASKS.md` (four-column registry, T001–T023), `docs/isolation-and-testing.md`, `tools/verify.sh`, `.gitignore`, `.github/workflows/gate.yml`, plus `docs/SPEC.md` copied verbatim (md5 `2a347793d39869b7fc5e579f0b608738`).

`tools/verify.sh` — pure Bash + POSIX tools (no `jq`, no `python3`): states `PASS`, `FAIL`, `SKIP (<reason>)`; verdict lines `GATE: PASS (<a> pass, <s> skip)` / `GATE: FAIL (<N> check(s) failed, <a> pass, <s> skip)`; `GATE: SKIP (pre-init)` exit 2 when `git rev-parse HEAD` fails; exit 1 on any FAIL; never exits 3.

`gate.yml` — job `verify` (bare job name is the check-run name), triggers `pull_request`, `push` to `main`, `workflow_dispatch`; no top-level `paths:` filter; `permissions: contents: read`; runs `bash tools/verify.sh`; never `--live`.

## Gate slice registered at T001

Steps are registered up front for the nine §5 groups and keyed to their owning registry row: `TODO`/`DROPPED` prints `SKIP (<Tnnn> chưa DONE)`, `DOING`/`DONE` runs the step for real, and a step whose row is missing from the registry is a gate error (`FAIL`). A started row whose check body does not exist yet fails with "registered … no check body yet" — the body arrives with the row.

Checks live at T001: `tooling-audit`, `no-machine-paths`, `no-escaping-paths`, `no-secrets`, `no-gitkeep-or-empty-dirs`, `required-skeleton-files`, `registry-format`, `self-test`, `no-polling` (all T001); `licence` (T002), `docs map` (T005); 22 further rows registered as `check_unimplemented` for T003–T021.

Toolset the gate needs at this point: `bash git mktemp chmod grep sed awk find sort wc printf`, plus `command -v` (shell builtin). `tooling-audit` FAILs naming any missing binary. The full binary audit lands in T013.

## Yellow-light choices made

- **Closed content-scan exclusion list** — `docs/SPEC.md`, `docs/HOUSE_RULES.md` (verbatim owner copies; they contain the banned path examples as law text), `tools/verify.sh` (holds the scanner regexes). Everything else from `git ls-files` is scanned.
- **DOING runs a row's steps** — the row's "Đóng khi" clauses require `PASS` while the row is still `DOING` (before merge), so steps run on `DOING` and `DONE`, and skip on `TODO`/`DROPPED`.
- **Scanner prints `file:line` only**, never the matched text, so transcripts and logs cannot carry a real token or path.
- **`--break <row>`** plants the fault under `tools/out/break/` (gitignored), runs the full gate with the target row redirected to the fixture, expects `GATE: FAIL` exit 1, then removes `tools/out/break/`. Tracked files are never touched.
- **Verdict literals** carry no colon after `GATE`; spaces around `|` in row lines; row detail joined with ` ; `.
- **Copyright holder line** in `LICENSE`: `Copyright (c) 2027 Duzng510`.
- **Empty directories**: no `.gitkeep`; `docs/adr/` appears with ADR 0004 (T002).

## Evidence

### `bash tools/verify.sh` — exit 0

```text
PASS | Hygiene | tooling-audit | 11 required binaries present
PASS | Hygiene | no-machine-paths | 11 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-escaping-paths | 11 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-secrets | 11 tracked files scanned for secret patterns and env files
PASS | Hygiene | no-gitkeep-or-empty-dirs | no .gitkeep and no empty directories
PASS | Hygiene | required-skeleton-files | 13 required skeleton files present
PASS | Hygiene | registry-format | registry has exactly four columns and valid statuses
PASS | Hygiene | self-test | planted leaks caught (machine-path, escaping-path, secret, env-file); clean control silent
SKIP (T002 chưa DONE) | Hygiene | licence
SKIP (T005 chưa DONE) | Hygiene | docs map
PASS | No polling | no-polling | no tracked shell scripts to scan
SKIP (T003 chưa DONE) | Rust · theme · host tools | cargo-fmt
SKIP (T003 chưa DONE) | Rust · theme · host tools | cargo-clippy
SKIP (T003 chưa DONE) | Rust · theme · host tools | cargo-test
SKIP (T003 chưa DONE) | Rust · theme · host tools | render byte-stable
SKIP (T003 chưa DONE) | Rust · theme · host tools | generated-in-sync
SKIP (T003 chưa DONE) | Rust · theme · host tools | theme check
SKIP (T003 chưa DONE) | Rust · theme · host tools | hyprland-verify-config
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
GATE: PASS (9 pass, 23 skip)
```

### `bash tools/verify.sh --break <row>` — every breakable row, exit 1

```text
break[tooling-audit] exit 1: FAIL | Hygiene | tooling-audit | required binary missing: awk
break[tooling-audit] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[no-machine-paths] exit 1: FAIL | Hygiene | no-machine-paths | tools/out/break/leak-machine-path.txt:1
break[no-machine-paths] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[no-escaping-paths] exit 1: FAIL | Hygiene | no-escaping-paths | tools/out/break/leak-escaping-path.txt:1
break[no-escaping-paths] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[no-secrets] exit 1: FAIL | Hygiene | no-secrets | tools/out/break/leak-secret.txt:1
break[no-secrets] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[no-gitkeep-or-empty-dirs] exit 1: FAIL | Hygiene | no-gitkeep-or-empty-dirs | ./nested/empty_leaf
break[no-gitkeep-or-empty-dirs] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[required-skeleton-files] exit 1: FAIL | Hygiene | required-skeleton-files | missing required skeleton file(s): AGENTS.md docs/HOUSE_RULES.md README.md CONTRIBUTING.md LICENSE SECURITY.md .editorconfig docs/SPEC.md .github/workflows/gate.yml docs/TASKS.md docs/isolation-and-testing.md tools/verify.sh .gitignore
break[required-skeleton-files] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[registry-format] exit 1: FAIL | Hygiene | registry-format | bad Status for T001: IN PROGRESS
break[registry-format] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[self-test] exit 1: FAIL | Hygiene | self-test | machine-path scanner missed its planted leak; escaping-path scanner missed its planted leak; secret scanner missed its planted leak
break[self-test] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
break[licence] exit 1: FAIL | Hygiene | licence | LICENSE first line is 'MIT License', expected 'All Rights Reserved'
break[licence] exit 1: GATE: FAIL (1 check(s) failed, 9 pass, 22 skip)
break[docs map] exit 1: FAIL | Hygiene | docs map | missing due docs: docs/architecture.md (T005) docs/keybinds.md (T005) docs/ipc-protocol.md (T006) docs/benchmarks.md (T016) docs/adr/0001-* (T005) docs/adr/0002-* (T005) docs/adr/0003-* (T005) docs/adr/0004-* (T002) docs/adr/0005-* (T016) docs/adr/0006-* (T005)
break[docs map] exit 1: GATE: FAIL (1 check(s) failed, 9 pass, 22 skip)
break[no-polling] exit 1: FAIL | No polling | no-polling | unbounded loop with sleep in: tools/out/break/poll.sh:3
break[no-polling] exit 1: GATE: FAIL (1 check(s) failed, 8 pass, 23 skip)
```

The `licence` and `docs map` rows run only under `--break` right now (their owner rows T002/T005 are `TODO`); their break runs show 9 pass, 22 skip because the broken row leaves the skip set.

### Pre-init — exit 2

Run from a directory that holds only `tools/verify.sh`, once without a git repo and once after `git init` with no commit:

```text
SKIP (pre-init) | gate | repository has no commit yet
GATE: SKIP (pre-init)
exit 2
```

### Required binary missing from `PATH` — `GATE: FAIL`, exit 1, no skip in place of a check

Sandbox `PATH` with every required binary except `awk`:

```text
FAIL | Hygiene | tooling-audit | required binary missing: awk
FAIL | Hygiene | registry-format | registry format check could not run (awk exit 127)
GATE: FAIL (2 check(s) failed, 7 pass, 23 skip)
path-sandbox exit 1
```

The 23 `SKIP (Tnnn chưa DONE)` rows remain registry-driven; none of them replaces a missing binary.

