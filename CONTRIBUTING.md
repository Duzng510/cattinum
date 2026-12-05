# Contributing

Solo-maintained Hyprland desktop project. `AGENTS.md` carries the rules; this file is only the
entry sequence and repeats nothing.

## Before changing files

- Read `AGENTS.md` (baseline, conventions, gate, working mode).
- This is a live desktop: never touch another compositor session (`instanceName: cattinum`,
  `$XDG_RUNTIME_DIR/cattinum`), no `sudo`, no package installs — a root step prints the
  command instead.
- Stage only the files of one change; review `git diff --cached` before committing.

## Workflow

Registered work lives in `docs/TASKS.md`: a `TNNN` ID links branch, commits, task doc and PR.
Branch `<type>/tNNN-<kebab-slug>` off an up-to-date `main`, one PR per task, and the agent
**stops at the PR** — the owner merges, then the row flips to `DONE` with the merge sha
(`L-R1` checks it against `main`). A tiny change finished in one chat needs no ID.

## Commits

`<type>(<scope>): imperative summary` — types `feat` `fix` `refactor` `perf` `test` `docs`
`chore` `ci`. Summary and body are Vietnamese, the working-log language; collaboration
documents are English. No trailing period, no `wip`, and never claim a tier that did not run.

## Validation

`./bin/cattinum check` (= `tools/verify.sh`) is the single gate, six tiers: repository laws →
Rust → UI headless → Hyprland config → nested capture → runtime orchestration
(`tools/cattinum-test.sh`, offline against a fake core and a fake `qs`). A docs-only change runs tier 1
(`cargo test -p laws`). A missing prerequisite is **FAIL with `MISSING <tool>`**, never a skip,
and every PASS/FAIL line is read — the exit code is not the claim.
