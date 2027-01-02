# T007 — The session launcher: one daemon, one signature, one handoff

## Delivered

- `scripts/start-session.sh` (mode 755) — claims `$XDG_RUNTIME_DIR/cattinum/`, resolves the backlight, ensures exactly one daemon, owns `hypr.sig`, hands off to `start-hyprland`, and tears all of it down on exit. `--stamp` is the in-session branch; `--backlight-sysfs DIR` is the test seam; anything else fails closed with the usage line.
- `hypr/hyprland.lua` — the stamp callback appended to the hand-written entry config: derive this file's own directory, and call the launcher with `--stamp` through `hl.exec_cmd` when a signature exists in the environment.
- `tools/verify.sh` — a `launcher handoff` row keyed to T007 (checks 1–9), its `--break` fixture with four plants, and `check_launcher_handoff` registered in place of `check_unimplemented`. `cat`, `mv` and `rmdir` joined `REQUIRED_BINS` (15 → 18) because the launcher calls them and their absence must read `required binary missing`. The `hyprland-verify-config` step is corrected too: its `XDG_*` sandbox paths were doubled (`$PWD/$sb` over an already-absolute `$sb`), which sent the new stamp write outside `tools/out/` and had the `eco` pass reading no profile file since T003; the step now also requires the stamp it produces to match the environment.
- `docs/TASKS.md` — `T006 → DONE | PR #6` carried in on the owner's written permission for this PR (the T004-in-T005 precedent); `T007 → DOING | PR #7` until the owner merges.
- `docs/architecture.md` — the scripts line, the `core.pid` writer row, and a *Session launcher and handoff* section.
- `docs/isolation-and-testing.md` — `/sys/class/backlight/*` and `/proc/<pid>/cmdline` gain T007 as a user, `PATH` name resolution gets its own row, `core.pid` gets a writer row, and the launcher sandbox seam is written down.
- `docs/SPEC.md` — **not touched.** §8's `-- --config` row stays **chưa đo**, and the gate's PASS literal is worded so it does not claim otherwise.

## The trap this row is judged on

§6 puts the launcher between the daemon (T006) and the widgets (T008+): it is the row that decides *who owns the runtime directory*, and the failure mode is a launcher that works once and then leaves the next session with a stale signature, a second daemon, or a pidfile pointing at somebody else's process. So:

- **Liveness is the socket's, not the pidfile's.** `core.pid` names the process this launcher started; the arbiter of "is a daemon serving" is `bind_fresh`'s `connect` probe from T006. A pidfile is trusted only when `/proc/<pid>/cmdline`'s `argv[0]` basename is the daemon binary, and the pid itself is validated `^[0-9]+$` first, because a recycled pid passes `kill -0`.
- **Both directions are graded.** Check 6a plants a pidfile naming a live `sleep 300`: the launcher must start its own daemon *and leave the decoy alive* (`the launcher stopped a process it did not start` reddens if it does not). Check 6b pre-starts a daemon whose argv matches, puts its pid in `core.pid`, and requires that no second daemon appears in the log while the first still receives `SIGTERM`.
- **A signature from a dead session must not survive.** The stale `hypr.sig` is unlinked *before* the handoff, and check 4 asserts it is gone while the session stub is still blocked — after teardown it would be indistinguishable from the normal cleanup.
- **`--stamp` cannot write a signature that cannot name a session.** Empty, whitespace and embedded-newline values are refused with a non-zero exit and the previous file byte-identical (`sentinel`), not truncated to a 0-byte claim.
- **A refusal that does not stop is worse than no refusal.** `SESSION_DIR="$(ensure_session_dir)"` carries the subshell's exit status, and `die` inside `$(...)` ends only that subshell — so an unchecked assignment leaves `SESSION_DIR` empty and turns `rm -f -- "$SESSION_DIR/hypr.sig"` into an unlink at `/`. Check 9 runs both branches with `XDG_RUNTIME_DIR` absent and empty, and demands: non-zero exit, the variable named on stderr, no stub spawned, the sentinel untouched, and no `mktemp`/`rm`/`rmdir` argv recorded at all. That last part comes from `mktemp`, `rm` and `rmdir` shims placed first on `PATH`, so the verdict is the command the launcher asked for rather than whether `/` happens to be writable by whoever runs the gate.

## Measured while writing

1. **`/proc/<pid>/cmdline` reports the interpreter, not the script — and that is the launcher being right.** The first stub daemon failed the trust rule, and the reason is that a `#!/usr/bin/env bash` script shows `argv[0]="bash"`. A real `cattinum-core` is an ELF whose `argv[0]` is its own path, so the rule inspects the right thing and the *fixture* was the liar. The stub now re-execs under its own name (`exec -a "$0" bash "$0" "$@"`, guarded by an env flag so it happens once), and check 4 reads `/proc/<pid>/cmdline` back to prove the launcher ran the file on `PATH` rather than a binary sitting in the tree.
2. **The row read the machine's real backlight.** With no `--backlight-sysfs`, a launch-mode run logged `env=intel_backlight` — the host's device. `launcher_run` now injects a fabricated sysfs tree on **every** call, which is also what makes the row runnable on a CI box with no panel at all.
3. **A bare `wait` hung the gate.** `wait "$pid"` on a child the launcher had not stopped blocked the whole run in a harness that has no timeout of its own. All three join sites go through `launcher_join`: a bounded `for` of `DAEMON_TICKS` × 50 ms, then `kill -KILL`, then reap. (A bounded loop with a sleep is legal under the `no-polling` law; a `while true` containing one is not.)
4. **My own assertion was the bug, not the launcher.** `[ ! -s "$LAUNCH_LOG" ]` reported "a second daemon started while the pidfile named a live one" while a `bash -x` trace of the same scenario showed the launcher adopting the pid correctly. The stub *compositor* writes its handoff line into the same log, so the file was never empty. The check now asks for a `core` line specifically — and also requires a `hyprland` line, so the case cannot go vacuous by never reaching the handoff.
5. **Writing `core.pid` raced the stub's own `exec`.** The pidfile was written before the re-exec finished, so the launcher saw `bash`, rejected it, and started a second daemon — a red that looked like a logic bug in the trust rule. The fixture now waits for the stub's log line, which is the first thing the stub writes *after* the exec, before it writes the pidfile.
6. **A claim I made in this task was wrong before it was right, and the wrong version found a real bug.** The first probe of the stamp chain reported nothing written, and I concluded `hl.exec_cmd` does not run under `--verify-config` — but that probe had patched the call out to write a marker instead, so it was measuring its own edit. Re-running the gate's own `hyprland --verify-config` showed the opposite: the launcher **is** spawned, and it had been writing its signature into a stray `home/…` tree at the repo root. Cause: `check_hyprland_verify_impl` composed `XDG_RUNTIME_DIR="$PWD/$sb/runtime"` while `$sb` is already absolute (`OUT="$ROOT/tools/out"`), so the value was the same path twice. `XDG_STATE_HOME` had the same doubling, which meant the config's profile read missed its file and the `eco` iteration had been verifying `beauty` ever since T003. Both assignments now use `$sb` directly, and the step requires the stamp it produces to be the environment's signature, so a write that lands outside the sandbox reddens the row instead of littering the tree.
7. **The owner's audit found the fail-open guard; my first plant of it went green, and that was a finding too.** With `|| exit 1` removed from the assignment but the caller's own `[ -n "$SESSION_DIR" ] || die` still standing, check 9 passed the planted script: the subshell had already printed `XDG_RUNTIME_DIR is unset or empty`, stderr named the variable, no stub started and nothing was created — a correct refusal for a reason the check was not testing. The plant now takes all four layers out (assignment, caller check, `session_dir_set`, the `write_atomic` directory guard) and the row reddens on the argv the shims recorded: `mktemp /.hypr.sig.XXXXXX`. A guard is only graded when the fault reaches the writer.

## Evidence

`--break launcher handoff` plants four faults, each in a fresh copy of the launcher under `tools/out/break/launcher-root/` (the plants delete lines, so a copy is the restore):

```
FAIL | OSD sources | launcher handoff | pidfile-argv -> a pidfile whose argv is not cattinum-core started no daemon ; stale-sig-unlink -> the launcher handed off with a stale hypr.sig still in place ; stamp-guard -> --stamp accepted a empty signature ; session-dir-guard -> XDG_RUNTIME_DIR unset, --stamp: asked the shell for mktemp /.hypr.sig.XXXXXX
GATE: FAIL (1 check(s) failed, 21 pass, 10 skip)   exit 1
```

Two lines from the green gate (22 pass, 10 skip, exit `0` — T007's row is the new pass, `tooling-audit` is at 18 binaries, and `docs map` counts 9 present, 2 deferred):

```
PASS | OSD sources | launcher handoff | launcher: stub on PATH proven by /proc argv, hypr.sig stamped+refused+cleared before handoff, handoff argv recorded, SIGTERM teardown reaps the daemon and removes the runtime dir, pidfile trusted by argv both ways, backlight resolved, unknown flag refused, absent or empty XDG_RUNTIME_DIR refused in both branches with no create/delete argv recorded
PASS | Rust · theme · host tools | hyprland-verify-config | hyprland --verify-config prints config ok for beauty and eco in an isolated XDG_RUNTIME_DIR
```

The second row is also the end-to-end proof of the stamp: that run parses the real `hypr/hyprland.lua`, the config spawns the launcher, and `tools/out/hypr-verify/runtime/cattinum/hypr.sig` comes back `0600` holding the environment's signature inside a `0700` directory — with no file created anywhere outside the sandbox (the stray tree item 6 describes is what "outside" looked like before the fix).

The quoting half was measured separately on a copied tree whose path contains a space, with `hypr/hyprland.lua` patched in that copy only to emit the string it would hand to `hl.exec_cmd`:

```
command: [bash '<scratch>/cattinum space probe/repo/scripts/start-session.sh' --stamp]
sh -c sig=[probe-sig-7c4d] mode=[600] dir=[700]
```

The config derives an absolute path from `debug.getinfo(1, "S").source`, single-quotes it, and skips the call entirely when the path contains a `'` — POSIX single quotes cannot hold one, and an unquotable path is inert rather than split. What that command *would* do is proven by check 1, which runs the same branch for real.

## Yellow-light choices

- **`wait` + `trap` instead of `exec start-hyprland`.** `exec` is one line shorter and hands the daemon to no one: the session's exit would leave a daemon and a runtime directory behind until a row that has not been written yet removes them. Keeping the shell alive means `SIGTERM`/`SIGINT` teardown is owned by this script and graded by check 5 (`core-term` logged, `core.pid` gone, directory gone, launcher exit code passed through).
- **`$PATH` is the first candidate for `cattinum-core`.** ADR 0006 left the priority order **chưa chốt / chờ owner**; the owner settled it in this task's rulings — name first, then `release` → `debug`, then stop and report — with the isolation consequence that the gate's stub is reachable *because* it is on `PATH`, and check 4 proves the launcher ran that file. Nothing here installs the binary onto `PATH`; that stays ADR 0006's rule.
- **`core.pid` is deliberately weak.** It records the launcher's own child and nothing more. A hand-run daemon holding `core.sock` with a missing or foreign `core.pid` is handled by the daemon: the newcomer's `bind_fresh` refuses with `held by a running daemon` and the launcher's child exits, exactly as T006 shipped it. Making the pidfile authoritative would be a second, contradicting source of truth.
- **`chmod 700` is asserted after creation, not only before.** A directory that already existed with loose modes is tightened and re-read rather than trusted.
- **`--backlight-sysfs` is a real flag, not a test hook.** It is the only seam that lets the backlight branches be graded at all, and it is documented in `usage()` next to `--stamp`.

## Open, left open

- **`-- --config` reaching a real `start-hyprland` is still chưa đo** (§8). The row proves the launcher's argv against a stub; nobody has yet watched a compositor started this way load this config. That observation belongs to the first `--live` probe, and `--live` still says it adds none.
- QuickShell itself is not launched here — §1's `--shell`/config location is **chưa chốt / chờ owner**.
- Teardown removes `core.pid`, `hypr.sig` and the directory, but a daemon that survived a `kill -KILL` of the launcher leaves its own `core.sock` for the next `bind_fresh` to arbitrate; no reaping of foreign processes is attempted here.
- The machine this ran on has a `core.sock` corpse in the live `$XDG_RUNTIME_DIR/cattinum/` from an earlier session (checked, not deleted: it is outside the repo and the launcher never runs against the live dir from the gate). First real launch either adopts or takes it over per T006.

## For the owner

- Merge, then flip T007 → `DONE`. Nothing about a live session changed: the launcher was never pointed at `$XDG_RUNTIME_DIR=/run/user/1000`, and the only real Hyprland process run was `--verify-config` against a copy outside the repo.
- `T006 → DONE` rides in this PR's `docs/TASKS.md` on the owner's earlier written permission (the T004-in-T005 precedent), so `origin/main` still reads `T006 DOING | PR #6` until this squash lands. The owner has since put that ride-off under separate review; no further registry change was made here.
- Two decisions to confirm or undo, both recorded above: the `PATH`-first resolution order (it supersedes ADR 0006's `chưa chốt` half without a new ADR — say the word if you would rather 0006 get amended), and the `wait`/`trap` lifecycle instead of `exec`.
- The row that made this PR honest is the one that caught me: item 6 above retracts a claim from earlier in this task, and the gate's PASS literal is worded to claim only what the sandbox measures.

## Rollback

Reverting this PR's squash commit removes: `scripts/start-session.sh`, the stamp block in `hypr/hyprland.lua`, the `launcher handoff` row plus its break case and `break_supported` entry in `tools/verify.sh`, this doc, and the T007 lines in `docs/architecture.md` / `docs/isolation-and-testing.md`. `docs/TASKS.md` goes back to `T006 DOING | PR #6` and `T007 TODO |`, which turns the row into `SKIP (T007 chưa DONE)` and puts the count back to 21 pass / 11 skip; `docs map` is unaffected because no new artifact joined `DOCS_MAP_ITEMS`. `hypr/hyprland.lua` then no longer stamps, so `scripts/toggle-profile.sh` (T022) has nothing to compare against once it lands. Reverting also brings back the doubled `XDG_*` sandbox paths in `hyprland-verify-config`, so the step goes back to verifying `beauty` twice — the row stays green either way, because its own assertion is about `config ok`. Nothing outside the repo is touched by any of this: every launcher run used `XDG_RUNTIME_DIR`, `XDG_STATE_HOME`, `XDG_CONFIG_HOME` and `XDG_DATA_HOME` under `tools/out/launcher/` in the gate, or a scratch directory outside the tree for the quoting probe, and no `core.sock` in the live runtime dir was opened, created or removed.
