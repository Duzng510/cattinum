# T002 — README §Licence + ADR 0004

## Delivered

- `docs/adr/0004-licence-all-rights-reserved.md` — why the repo is All Rights Reserved rather than MIT/Apache, and why the GPL-3.0-derived visual reference can never contribute a file.
- `README.md` §Licence — the sentence the gate compares against `LICENSE`, plus a pointer to ADR 0004. The copy-only rule is stated once in the ADR; the README points there instead of restating the ban list that `docs/SPEC.md` §7 already owns.
- `docs/TASKS.md` — T002 `TODO` → `DOING`.
- `LICENSE` untouched: it landed with the T001 skeleton and this row deliberately does not recreate it (`docs/SPEC.md` §6, T002).

## Gate slice registered at T002

`licence` (group `Hygiene`) already ships from T001 and reads two facts: `LICENSE`'s first line equals `All Rights Reserved` exactly, and the first word of the line under `## Licence` in `README.md` matches it case-insensitively with punctuation stripped. Nothing in `tools/verify.sh` changed, so no new `--break` row was required; the existing row is re-proved red below.

## Yellow-light choices

- **Scope of §Licence in README.** Three sentences: the licence name, that reuse needs written permission, and the ADR link. `docs/SPEC.md` §7 remains the source for the full prohibition list, so the README does not duplicate it.
- **Credit line stays where it is.** `README.md` already credits the visual reference at the top of the file; ADR 0004 repeats the "layout rhythm only" boundary instead of moving the line, so there is one link and one explanation of it.
- **ADR numbering.** `docs/adr/0004-*` is T002's own file per the numbering map; `0001`–`0003`/`0006` belong to T005 and `0005` to T016, so the folder starts at `0004` on purpose and no placeholder files stand in for the missing numbers.
- **Status date.** `accepted (2027-01-01)` — the day the owner chose the licence, not a future-dated target.

## Evidence

Normal run, with the four files above staged (gate executed as the last step):

```
PASS | Hygiene | tooling-audit | 11 required binaries present
PASS | Hygiene | no-machine-paths | 13 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-escaping-paths | 13 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | no-secrets | 13 tracked files scanned for secret patterns and env files
PASS | Hygiene | no-gitkeep-or-empty-dirs | no .gitkeep and no empty directories
PASS | Hygiene | required-skeleton-files | 13 required skeleton files present
PASS | Hygiene | registry-format | registry has exactly four columns and valid statuses
PASS | Hygiene | self-test | planted leaks caught (machine-path, escaping-path, secret, env-file); clean control silent
PASS | Hygiene | licence | LICENSE starts with 'All Rights Reserved'; README '## Licence' first word matches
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
GATE: PASS (10 pass, 22 skip)
```

Exit code `0`.

`licence` proved red through the documented injection, which plants a sandbox `LICENSE` opening with a different licence name and leaves the real files alone:

```
FAIL | Hygiene | licence | LICENSE first line is 'MIT License', expected 'All Rights Reserved'
GATE: FAIL (1 check(s) failed, 9 pass, 22 skip)
```

Exit code `1`.

`licence` proved red on the README half as well. That half has no `--break` fixture, so it was shown out-of-tree: a copy of the repository in a scratch directory, the line under `## Licence` rewritten to start with a different word, `bash tools/verify.sh` run inside the copy, then the copy deleted.

```
mutation lines: 1
FAIL | Hygiene | licence | README '## Licence' first word 'proprietary' does not match LICENSE first word 'all'
GATE: FAIL (1 check(s) failed, 9 pass, 22 skip)
gate exit=1
```

`docs/TASKS.md` on the branch shows `T002 | ... | DOING`; `main` still carries `T001 | ... | DOING | PR #1` because only the owner flips a row to `DONE`.

## Rollback

Revert the merge commit of this PR: ADR 0004 and the task doc disappear, README §Licence returns to the single line, the registry row returns to `TODO`. `LICENSE` is unaffected, so the gate's `licence` row still passes either way — reverting cannot strip the licence grant from the repository.
