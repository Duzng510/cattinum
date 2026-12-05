## Summary

<!-- What changed and why. -->

## Task

`TNNN` — task doc: `docs/tasks/TNNN-*.md` (a tiny change needs no ID: write "tiny, no Task ID")

## Scope

- [ ] Rust (`crates/`)
- [ ] UI (`shell/`) — the UI tiers only run on the dev machine
- [ ] Docs / repo / tooling / CI

## Validation

| Tier | Result | Evidence / command |
|---|---|---|
| Tier 1 repository laws (`cargo test -p laws`) | Not Run | |
| Tier 2 Rust (fmt, clippy, test) | Not Run | |
| Tier 3 UI headless (qmllint, shell/test) | Not Run | |
| Tier 4 Hyprland (`--verify-config`) | Not Run | |
| Tier 5 nested (`tools/nested-test.sh`) | Not Run | |
| Full `./bin/cattinum check` | Not Run | |

A missing prerequisite is **FAIL with `MISSING <tool>`**, never a skip. CI (the `headless` workflow) can only
run the laws and the Rust tier; the UI/Hyprland/capture tiers run locally and their real result goes here.

## Evidence

<!-- UI change that alters what is drawn: image in docs/evidence/ + sha256 + witness log. -->

## Risk / known issues

-

## Checklist

- [ ] Scope is focused, no drive-by changes.
- [ ] The user's uncommitted changes were left alone.
- [ ] SPDX + copyright header (LA2) on every new source file.
- [ ] `docs/TASKS.md` / `docs/FEATURE_MATRIX.md` edited only where the facts changed.
- [ ] Laws report, they do not repair; a missing prerequisite is FAIL, not skip.
- [ ] No other desktop session touched (`instanceName: cattinum`, `$XDG_RUNTIME_DIR/cattinum`).
