# T012 — The installer: dry-run by default, refuse-all on a conflict, undo only what it made

## Delivered

- `scripts/bootstrap.sh` (338 lines) — `plan` (default) · `--apply` · `--status` over the settled half of the install table. One `PLAN` entry today (`hypr/` → `$XDG_CONFIG_HOME/hypr`); every destination is labelled `CREATE` / `OK` / `CONFLICT` in a preflight that finishes before the first write, and the manifest at `$XDG_STATE_HOME/cattinum/bootstrap-manifest.tsv` holds one `state<TAB>source<TAB>destination` row per pair, timestamp-free.
- `scripts/rollback.sh` (158 lines) — undo scoped to that manifest: unlinks only a row it recorded as `linked` whose target still resolves inside the repo, keeps an `adopted` pair, refuses a retargeted link and a real directory at exit `1` with the row left in place, deletes the manifest with its last pair. No git, no recursive `rm`.
- `tools/verify.sh` (+607/−4) — the row `Bootstrap + session entry / bootstrap` (`§199 already cites `bootstrap` to that group, so no group is minted), the `boot_*` helpers, `check_bootstrap_impl`, and an 18-plant `--break "bootstrap"`.
- Docs: `docs/isolation-and-testing.md` gains the sandbox bullet, the manifest's single-writer row and T012 on the XDG read-source row; `docs/architecture.md` §Install location records the manifest and the two provenance states; `README.md` drops "(later task)" and documents the three commands; `AGENTS.md` names the two scripts under `scripts/`.

## The trap this row is judged on

`docs/SPEC.md` §264: the conflict guard has to bite, the manifest has to hold every source→dest pair, a second `--apply` must not break anything, and `rollback.sh` is not `git checkout main -- paths`. §215 adds the sharper halves: a plan that is inert, an apply that is byte-stable, foreign content refused **while nothing is written**, an exact undo, and a fake `sudo` on `PATH` that is never called — "that is how the law proves itself". An installer whose conflict message prints but whose exit code is `0`, or whose undo deletes a directory the owner wrote, is green under a row that only greps for the word `CONFLICT`. So the row never trusts a sentence: it hashes the fabricated `$HOME` before and after every mode, and each plant has to name the guard it trips.

## Measured while writing

1. **The row as first written ran `cargo build --release`.** §312 keeps that command behind a named yes, so the gate would have put an owner-gated build inside every PR check — and on CI it cannot run anyway. It now stages a copy of the tree and puts a stub executable at `core/target/release/cattinum-core`, because §317's artifact rule is only that a binary exists at that path. `cmp -s` between the staged scripts and the tracked files is what makes the stage honest; the row refuses to measure a fixture.
2. **The exit-3 half needs real absence**, which a stage with a stub cannot provide. A second copy holding only `scripts/` and `hypr/` is where `--apply` is asked for the artifact, so the refusal is measured against a disk that genuinely lacks it, not against a flag.
3. **The row that proves "nothing was written" wrote a byte first.** The conflict loop resolved the destination from the *already-applied* home, where `.config/hypr` is a symlink into the stage, so `mkdir -p "$dest/owner-file"` landed inside the staged `hypr/`. Each scenario now resolves its destination from its own fresh home. A fixture must never reuse a tree the code under test has already linked.
4. **Thirteen plants reported `the staged script is not the tracked file` at once.** I had pointed the stage at `$ROOT` while `cmp` compared against `$repo`, and in break mode `$repo` is the fixture copy. In the real gate both are the checkout; the mismatch only shows when the two names are allowed to differ.
5. **`plan-extra-dest` stayed green because the plant was overwritten.** The anchor inserted `PLAN+=(…)` *above* the `PLAN=(…)` assignment, so the shipped line replaced the fault a moment later. Then it tripped the *wrong* guard: the extra source was `docs`, the stage holds no `docs/`, so the dry run hit a real `CONFLICT` and exited `1` before the count was ever read. The plant now targets `scripts`, which the stage does contain, and names `the plan carries 2 destination(s) but the install table settles 1`.
6. **`printf` re-loops its format, so a corrupted PASS literal is silent.** A stray third argument after the two intended ones duplicated a fragment of the line instead of erroring, and an earlier edit had eaten a clause of it in the same pass. The row's PASS text is the verdict string §246-style checks depend on, so it got read back, not just written.
7. **The plan's output shape is now a machine contract.** The row parses it by field (`$3 == "->"` for a destination line, `source:` for the next), so rewording `CREATE hypr -> dest` into prose would quietly turn a green row into a vacuous one. Same on the doc side: `docs/architecture.md`'s install table is parsed for rows shaped `$XDG_*` + `yes`, which is what makes script and ruling unable to drift in either direction — `plan-drift-source`, `plan-drift-dest` and `plan-extra-dest` are the three directions of that drift.
8. **System stderr leaked into verdicts.** For `plan-drift-dest` the undo scenarios called `rm` on a path that was a real directory, so the row failed with `rm: cannot remove …` rather than with its own assertion. Those removals are now guarded by `[ -L "$dest" ]` and the manifest read through a helper that returns empty for an absent file.
9. **`sed -i` and a redirect in one command cost me the gate file.** `sed -i … tools/verify.sh > tools/out/harness.sh` truncated the harness *and* rewrote the real `run_gate` call into my debug line. Caught by `git diff --stat` plus a grep for the call, restored from the diff, then re-verified. Worth recording because `tools/verify.sh` is the one file a bad write cannot diagnose.

## Evidence

Full gate on this branch: `GATE: PASS (32 pass, 4 skip)` — the four skips are `T016`/`T017`/`T018`/`T021`, none of them this group's `bootstrap`. The row's own line:

```
PASS | Bootstrap + session entry | bootstrap | bootstrap: 1 settled destination(s) from docs/architecture.md matched pair-for-pair by the plan, which follows an explicit XDG_CONFIG_HOME; the dry run and the status call leave a fabricated $HOME byte-identical; --apply links the destination to the staged tree, records it as linked, and a second --apply moves neither the tree nor the manifest hash; --apply with no artifact at that path refuses at exit 3 having written nothing; a real directory and a foreign link are both labelled CONFLICT and refuse the whole batch with no manifest and no byte changed; rollback unlinks only what it recorded as linked, keeps an adopted pair, refuses a retargeted link and a replaced directory at exit 1, and leaves --status clean afterwards; a stale manifest row cannot cost a recreated link its provenance; the counting sudo and git stubs on PATH were never called, the scripts the row ran are byte-identical to the tracked files, and the checkout tree is untouched
```

`--break "bootstrap"` — 18 plants, each on a fresh copy of the two scripts plus the install table under `tools/out/break/bootstrap-root/`, each naming its guard, and no plant caught for a reason that is not its own:

```
FAIL | Bootstrap + session entry | bootstrap | sudo-call -> scripts/bootstrap.sh reaches for sudo, which §7 keeps out of the install path ; git-call -> …shells out to git… ; recursive-remove -> …removes a whole tree… ; checkout-undo -> …undoes with checkout… ; plan-drift-source -> the table settles a link from hypr but the plan carries no CREATE row for that source (it reads 'none') ; plan-drift-dest -> the plan links '…/tools/out/bootstrap/dryrun/.config/hyprland' where the table settles …/tools/out/bootstrap/dryrun/.config/hypr ; plan-extra-dest -> the plan carries 2 destination(s) but the install table settles 1 ; dry-run-writes -> the dry run changed the fabricated $HOME… ; status-writes -> the status call changed the fabricated $HOME ; artifact-guard -> --apply without core/target/release/cattinum-core exits 0, §7 reserves exit 3 for that refusal:   CREATE   hypr -> …/tools/out/bootstrap/nobin/.config/hypr ; conflict-label -> a real directory at …/tools/out/bootstrap/conflict-dir-0/.config/hypr is not labelled CONFLICT: bootstrap: plan (mode=plan, writes=no) ; conflict-accepted -> --apply over a colliding …/tools/out/bootstrap/conflict-dir-0/.config/hypr reports success… ; auto-backup -> --apply copied the colliding destination aside instead of refusing it ; manifest-unstable -> the manifest is not byte-stable across two applies… ; stale-provenance -> a pair this run created is recorded as 'adopted'… ; adopted-removed -> rollback removed …/tools/out/bootstrap/adopted/.config/hypr, an adopted pair this repo never created ; retargeted-removed -> rollback exited 0 while leaving a link it could not undo in place ; script-missing -> scripts/rollback.sh is missing while T012 is open
GATE: FAIL (1 check(s) failed, 31 pass, 4 skip)
```

The §246 close chain — `bash scripts/bootstrap.sh` · `--apply` · `bash scripts/rollback.sh` · `--status` — run by hand against a fabricated `$HOME` (`…` is the sandbox root; the home starts holding only `.config/` and `.local/state/`, and `# home now:` lists every path under it with its type):

```
$ bash scripts/bootstrap.sh
bootstrap: plan (mode=plan, writes=no)
  CREATE   hypr -> …/.config/hypr
           source: …/stage/hypr
bootstrap: 1 to link, 0 already linked, 0 conflict(s)
bootstrap: manifest: absent
[exit 0]
# home now: d .config|d .local|d .local/state

$ bash scripts/bootstrap.sh --apply
  CREATE   hypr -> …/.config/hypr
           source: …/stage/hypr
bootstrap: linked …/.config/hypr -> …/stage/hypr
bootstrap: manifest: …/.local/state/cattinum/bootstrap-manifest.tsv (1 row(s))
bootstrap: applied: 1 linked, 0 already in place
[exit 0]
# home now: d .config|d .local|d .local/state|d .local/state/cattinum|f .local/state/cattinum/bootstrap-manifest.tsv|l .config/hypr

$ bash scripts/bootstrap.sh --status
bootstrap: status (mode=status, writes=no)
  LINKED      …/.config/hypr
bootstrap: manifest: …/.local/state/cattinum/bootstrap-manifest.tsv (1 row(s))
bootstrap: the plan, the disk and the manifest agree
[exit 0]

$ bash scripts/rollback.sh
rollback: removed …/.config/hypr — it pointed at …/stage/hypr
rollback: manifest: …/.local/state/cattinum/bootstrap-manifest.tsv removed with its last pair
rollback: 1 removed, 0 already absent, 0 adopted and left in place, 0 not undoable
[exit 0]
# home now: d .config|d .local|d .local/state|d .local/state/cattinum

$ bash scripts/bootstrap.sh --status
bootstrap: status (mode=status, writes=no)
  ABSENT      …/.config/hypr
bootstrap: manifest: absent
bootstrap: the plan, the disk and the manifest agree
[exit 0]
```

The same chain against a home where the owner already keeps a hand-written `hypr/` (one file inside it, contents named below): the dry run exits `1` on the label, `--apply` refuses the batch, and the home's path-and-type hash is the same string on both sides of it — `manifest: absent`, the owner's file still holding the bytes that were in it.

```
bootstrap: plan (mode=plan, writes=no)
  CONFLICT hypr -> …/.config/hypr
           a real file or directory already sits there
bootstrap: 0 to link, 0 already linked, 1 conflict(s)
[exit 1]

  CONFLICT hypr -> …/.config/hypr
           a real file or directory already sits there
bootstrap: refusing the batch: nothing linked, no backup taken, the manifest is untouched
[exit 1]
```

**Nothing was ever linked on this machine.** The `--apply` above ran in a sandbox `$HOME` under `tools/out/`; the live `$XDG_CONFIG_HOME/hypr` belongs to the session in use and stays untouched until the owner runs the installer themselves.

**CI:** the row is grep, hash and `env -i` over a staged copy — no cargo, no `qmllint`, no daemon, no session — so it runs for real on the `verify` job rather than skipping there. Measured on this PR's own job, which logs the row's PASS line verbatim and ends `GATE: PASS (27 pass, 9 skip)` against this host's `32 pass, 4 skip`; the five-row delta is the tooling-only set (`hyprland-verify-config`, `terminal trio`, `fonts-vietnamese`, `OSD sources`' qmllint half, and `singleton names`' `qmltestrunner`) that §217 requires to print `SKIP` rather than `FAIL`.

## Yellow-light choices

- **The script holds the plan; the doc holds the ruling; the row keeps them equal.** Parsing `docs/architecture.md` at install time would let a markdown edit decide what gets symlinked into `$HOME`, which is exactly what the dry run exists to make auditable before `--apply`.
- **`adopted` vs `linked` is the whole undo law.** §324 lets rollback remove only what this repo added, and the disk cannot tell the two apart — a correct pre-existing link and one this installer made look identical. Provenance therefore lives in the manifest, and a row this run created wins `linked` again even when a stale `adopted` row still describes it (`stale-provenance`).
- **A colliding directory is refused, not merged or copied.** §317: directory symlinks do not merge, and §317 also forbids an automatic backup — an installer that renames the owner's `hypr/` to `hypr.bak` has already written.
- **Width one.** Only `hypr/` is settled, so the batch clauses (name *every* conflict, one manifest row per pair) are exercised over a single pair. The loops are written for n and `plan-extra-dest` is what shows the count is real.
- **`sudo`/`git` have no dedicated plant** because the dynamic half already proves the more than the static scan: the counting stubs on `PATH` stayed silent across every mode. The scanner is the second, cheaper net.

## Open, left open

- The four unsettled sources (`quickshell/`, `terminal/ghostty/`, `terminal/starship.toml`, `terminal/fastfetch/`) join the plan only when the owner settles a destination: one `PLAN` line plus one table row. Because the row parses the table, a script change without the doc change and a doc change without the script change both redden.
- §302's post-cutover row — refuse any writer that touches `$XDG_CONFIG_HOME/hypr` without going through the manifest — belongs to the cutover, not here: nothing is linked yet, so there is nothing to guard.
- `session entry` in the same group stays `SKIP (T021 chưa DONE)`; `install-session-entry.sh` will own its plants, and ADR 0006 already rules its single privileged write is owner-run.
- `--status` is the print §302 wants before every post-cutover write. It is read-only and idempotent by measurement, but no row yet requires anything to call it.

## For the owner

Three rulings, as chosen: the gate measures the installer against a staged tree with a stub artifact (so no `cargo build --release` is implied); `adopted` pairs are recorded but never removed; a conflict refuses the whole batch with no backup and no manifest write. Merge is squash; `T012` flips to `DONE` only on `main` after the merge.

The first real install stays owner-run (`docs/SPEC.md` §304). Recipe, in order:

| Command | Expected observable |
| --- | --- |
| `cargo build --release --manifest-path core/Cargo.toml` | `core/target/release/cattinum-core` exists and is executable — without it the next line is the interesting one |
| `bash scripts/bootstrap.sh --apply` | exit `3`, naming the artifact and the build command, nothing linked |
| `bash scripts/bootstrap.sh` | exit `1` while the live session owns `$XDG_CONFIG_HOME/hypr`: `CONFLICT … a real file or directory already sits there`, `nothing linked` |
| move that directory aside, then `bash scripts/bootstrap.sh` | `CREATE hypr -> …/.config/hypr`, `1 to link, 0 already linked, 0 conflict(s)`, and the `$HOME` unchanged |
| `bash scripts/bootstrap.sh --apply` | `linked`, one manifest row at `.local/state/cattinum/bootstrap-manifest.tsv` |
| `bash scripts/bootstrap.sh --apply` again | `OK` on every pair, `applied: 0 linked, 1 already in place`, manifest bytes unchanged |
| `bash scripts/bootstrap.sh --status` | `LINKED …` and `the plan, the disk and the manifest agree` |
| `bash scripts/rollback.sh` | `1 removed, 0 already absent, …`, manifest gone, and `--status` back to `ABSENT` + `agree` |

The cutover itself — what the session loads once `hypr/` is linked — is not this row's question: `docs/SPEC.md` §8 keeps it open, and the shell is only adopted by a session the owner starts on purpose.

## Rollback

Revert the commits on this branch: `scripts/bootstrap.sh` and `scripts/rollback.sh` are deleted, `tools/verify.sh` loses the `boot_*` helpers, the `bootstrap` registration, `break_supported` and `break_eval` cases; `docs/isolation-and-testing.md` loses the sandbox bullet, the manifest row and T012 from the XDG row; `docs/architecture.md` §Install location loses the manifest paragraph; `README.md` and `AGENTS.md` return to the pre-T012 wording; the registry row returns to `TODO`; this file is deleted. Nothing outside the repo changes — the agent never ran `--apply` against a live `$HOME`, so there is no link to undo.
