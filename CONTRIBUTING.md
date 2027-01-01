# Contributing

Solo project that runs like a small serious engineering project.

## Workflow

1. Take the first row that is not `DONE` in `docs/TASKS.md` (the registry is the queue).
2. Branch from `main`: `<type>/tNNN-<slug>`, `type` in `feat|fix|docs|chore|test|perf|refactor|ci|art` (e.g. `chore/t001-skeleton-and-gate`).
3. Do the work; run `bash tools/verify.sh` before pushing.
4. Commit: `<type>(<scope>): imperative summary` — no trailing period, no `wip`, no `Co-Authored-By` or AI credit trailers.
5. Push the branch and open one PR per row, base `main`. The owner merges (squash); agents never push `main` or merge.
6. While the PR is open the row stays `DOING` with `PR #N` in `Notes/PR`. After merge the owner flips the row to `DONE` on `main`.

## Gate evidence

- Behavior changes get a failing-first test (L04); prose and pure styling edits are exempt.
- Security checks and hard gates that are added or changed must prove they can fail: run `bash tools/verify.sh --break "<row>"` and record the failing output in the PR summary.
- `--break` fixtures live in `tools/out/` (gitignored); never mutate tracked files to prove a failure.

## PR body

```markdown
## What changed

- `<file/area>`: <one-line reason>

## Yellow-light choices made

- <none | concise default chosen and why>

## Risk / rollback / new deps

- <none | undo note + package name & licence>

## Verified

- RED before GREEN: <failing output before the change | n/a>
- `<command>` -> `<short result>`
```

## Language

Tracked files, commits, PRs and gate output are English. User-facing text (OSD, picker labels, notifications, `docs/keybinds.md`) and owner reports are Vietnamese.
