# T006 — NDJSON contract written before the widgets, and the daemon that serves it

## Delivered

- `docs/ipc-protocol.md` — the frame grammar: two transports, the 64 KiB cap, the two requests, every reply field with its source, the three error codes with the cause each one covers, the start/stop order, and the stale-socket rule. It is the prose half of `core/src/protocol.rs`; a frame exists in one place and is greppable in both.
- `core/src/protocol.rs` — `Request`, `Reject`, `Rejection`, `Frame` built only by `hello`/`snapshot`/`reject`, so no caller can put a frame on the wire the schema does not describe. `PROTOCOL = 1`, `MAX_FRAME_BYTES = 64 * 1024`.
- `core/src/bus.rs` — `Framer` (bytes → whole lines, half-line kept, over-cap refused) and `bus::answer` (frames in, the exact bytes to write back).
- `core/src/dispatch.rs` — one request in, the reply it earns. Every field a reply states is measured by the daemon; nothing is echoed from the request except the correlation `id`.
- `core/src/env.rs` — `$XDG_RUNTIME_DIR` with no fallback, `cattinum/core.sock` assembled here, `0700` directory that refuses a symlink, a non-directory, or a group/other-writable leftover.
- `core/src/server.rs` — the poll loop (`--stdout` and socket, one parser, one dispatch), `bind_fresh`, and the shutdown order §2 fixes. `main.rs` gains `daemon [--stdout]` and its usage lines.
- `core/tests/{protocol,bus,dispatch,daemon}.rs` — 54 tests green across 8 targets; `daemon.rs` spawns the real binary, so the contract is proven over a pipe and over a socket, not over a mock.
- `tools/verify.sh` — the `Core IPC + lifecycle` section: a new `daemon lifecycle` row keyed to T006, a `--break daemon lifecycle` fixture, and `docs/adr/0007-*` added to the due-docs map.
- `docs/adr/0007-daemon-poll-loop-and-libc.md` — the owner's two rulings (a signal crate; one poll-based event loop) and the `std`-only clause they supersede.
- `core/Cargo.toml` — `libc` + `signal-hook`, each with the rule it is paid for in a comment, and the `[lints.cargo] unused_dependencies = "allow"` block **deleted**: `serde_json` now earns its place.
- `AGENTS.md` + `docs/architecture.md` — the dependency claims and the "daemon not written yet" lines corrected to what is on disk.
- `docs/SPEC.md` — **two lines, both on the owner's written instruction for this PR.** §2's clause "daemon chỉ dùng `std` (không `libc`)" now records the ruling (`std` + exactly two system crates, with the ADR pointer), and the §8 open-items row that asked the same question is brought into agreement with it: the three parts T006 answers read **đã chốt**, the `threading size / channel type / timeout` part stays **chưa đo** because there is no thread and no channel to size. Every other line of the spec is untouched, and §2's remaining `chưa đo` / `chưa chốt / chờ owner` markers are carried verbatim.

## The trap this row is judged on

§6: *"Thứ tự docs có ý nghĩa: isolation → ipc-protocol → widgets; đảo thì daemon và shell khớp nhau bằng thử-và-sai thay vì bằng hợp đồng, nên T006 là bước rẻ nhất và đáng giá nhất của roadmap."* The cheap failure mode is a doc written after the QML client, describing whatever both sides happened to settle on. So:

- **The doc is the contract, the code is checked against it.** `docs/ipc-protocol.md` was written first and the exact frame strings in it are asserted byte-for-byte in `core/tests/protocol.rs`; §8's reserved names (`subscribe`, `set_profile`) stay reserved and unemitted, and a row may not read one before its own PR.
- **§2's `chưa chốt / chờ owner` items were asked, not inferred.** Two of them — how the signals get caught without a crate, and how a live socket is told from a corpse — were put to the owner with their tradeoffs, and the answers (add a signal crate; one poll-based event loop) are what ADR 0007 records. The rest (`threading size`, `channel type`, `timeout`) stay `chưa đo`, because this design has no thread and no channel to size.
- **The closing literal is `… -- daemon --stdout` → snapshot + reply + error codes, no process left**, and the gate row asserts that string's parts: hello reply, snapshot reply, `parse_error`, `unknown_type`, no `socket` field in stdio mode, and every daemon it starts exited *and reaped* (`daemon_stop` waits and requires exit `0`).

## Measured while writing

Five defects the tests and the gate found, in the order they showed up:

1. **A hung-up stdio peer is invisible to a `POLLIN`-only check.** `stdin` closing arrived as `POLLHUP` with no `POLLIN`, the read gate skipped it, and `cattinum-core daemon --stdout` never exited — it burned a core instead of stopping. The read mask now takes `POLLIN | POLLHUP | POLLERR | POLLNVAL`; the flush mask drops `POLLHUP` (a hung-up fd still has to be drained, and `flush` on it errors, which is what removes the peer).
2. **`thread 'main' panicked at src/server.rs:130:27: index out of bounds: the len is 1 but the index is 1` (exit 101).** A peer accepted during a round is pushed into `peers` after `fds` was built, so its slot does not exist yet. `fds.get(index + offset)` with a `continue` instead: the next `poll` cannot miss data already queued on it.
3. **An inode is not evidence of a takeover, and the same trap sat in two places.** Both the gate step and `core/tests/daemon.rs` first waited for `core.sock`'s **inode** to change after a re-bind, on the theory that "the file is still there" proves nothing. Measured on this filesystem (ext4, `/dev/nvme0n1p2`): five consecutive corpse→takeover cycles reused inode **`8265907` every time** — a filesystem hands a freed number straight back, so the wait can spin forever while the daemon works correctly. Both checks now ask the OS the question the daemon itself asks: does a **live listener** own the name? In the gate the takeover is graded by what the takeover run *does* (`tools/verify.sh` step 4a: the next start runs to `timeout`'s 124 with an empty log, which only a daemon that entered `poll()` can do), and the live-listener claim is then made by a second start refusing with `held by a running daemon` (step 4b). The test waits on `UnixStream::connect(path).is_ok()` before it converses and asserts a real snapshot reply over the rebound socket. Frame serving over that socket stays the test's job, not the gate's: the gate never opens `core.sock` — only the daemon's own `connect` probe in `bind_fresh` does.
4. **`core.sock` planted by a closed in-process listener is not a crashed daemon.** A test that bound a `UnixListener`, dropped it, then expected `connect()` to refuse was flaky red under CPU load: sometimes the connect succeeded. A 20,000-iteration `bind`/`close`/`connect` loop in Python returned **0** successes, so the kernel does refuse a dead socket — something in that test process was still answering on the path, and the cause was never pinned. The test now does the real thing: start a daemon, `kill -KILL` it, assert the socket survives, then require the next start to take it over. The guard that owns the sandbox holds `&mut self` so its `Drop` cannot delete the runtime directory out from under the assertion still using it.
5. **My own fix for trap 3 created a race.** Once the inode check was gone, the strengthened step asked for the second-start refusal *as the readiness predicate* — but the refusal is produced by starting a daemon, and while 4a's corpse still owned the name that probe was the likeliest thing to bind next. It took the bus from the daemon it was checking, the checked daemon exited on `held by a running daemon`, and a working tree read `FAIL`. The step now clears the corpse it knows `timeout` left behind before starting the daemon under test, so a socket on that path can only be the one it bound; the refusal is asserted afterwards, against a live listener, where it is evidence instead of a coin-flip. `git log` for this row shows only the first version of that bug, so it is written here.

Feasibility was run, not argued: a program calling `listener.ready()` / `stream.ready()` fails with two `error[E0599]: no method named 'ready'` — `std`'s Unix sockets have no readiness query, only `set_nonblocking`, and a loop that tries each fd in turn has to sleep between rounds, which is the shape the `no-polling` law reddens. That is the bill ADR 0007 pays `libc` for.

## Evidence

`--break daemon lifecycle` plants two faults in a clone of the crate and requires the row to redden for each: the unlink on the shutdown path, and the `connect` probe in `bind_fresh` made to answer "corpse" every time.

```
FAIL | Core IPC + lifecycle | daemon lifecycle | unlink -> core.sock survived SIGTERM ; live-probe -> a second daemon took the bus from the live one
GATE: FAIL (1 check(s) failed, 20 pass, 11 skip)   exit 1
```

A fixture that stopped after the first plant would have nothing to say about the second, and the second is the half the stale-socket step rests on; if either plant leaves the row green the fixture prints `the row stayed green with <fault> planted` and reports `PASS`, which is this harness's way of saying the check is blind.

The due-docs direction, measured twice on the committed tree by moving one artifact aside and putting it back (`docs/ipc-protocol.md`, then `docs/adr/0007-daemon-poll-loop-and-libc.md`) — each run reddens on one row and nothing else moves:

```
FAIL | Hygiene | docs map | missing due docs: docs/ipc-protocol.md (T006)
FAIL | Hygiene | docs map | missing due docs: docs/adr/0007-* (T006)
GATE: FAIL (1 check(s) failed, 20 pass, 11 skip)   exit 1   (either one, run alone)
```

With both files back and the docs reconciled:

```
PASS | Rust · theme · host tools | cargo-test | cargo test: 8 target(s), 54 passed, 0 failed
PASS | Core IPC + lifecycle | daemon lifecycle | daemon: stdio replies+errors, SIGTERM and SIGINT clean, core.sock unlinked, stale socket taken over by a live listener, 1 unsafe site
GATE: PASS (21 pass, 11 skip)
```

Exit `0`. The row reads `SKIP (T006 chưa DONE)` while the registry cell says `TODO`, and at the flip commit `5732815` — `git ls-tree` shows `docs/ipc-protocol.md` absent there while the cell already says `DOING` — `docs map` had to read `FAIL` for exactly that file, the same bidirectional check T005 recorded.

That `PASS` was not the first one this row produced, and it was not clean either: because the scanners walk the index rather than the worktree, `no-machine-paths` only reached these files once they were staged, and it reddened on a world-readable scratch socket path used as a test fixture and on the rollback note in this doc (then, once, on the sentence describing that fix). Both were reworded rather than exempted; the socket example the test and the doc use is `/run/user/1000/cattinum/core.sock`.

What the gate does **not** check, stated rather than implied: `daemon lifecycle` grades the stdio frames and the process lifecycle, and deliberately never opens `core.sock` — a socket client belongs to T009, and connecting from the gate would be a new read source needing a row in `docs/isolation-and-testing.md` first. Socket frames, the two-client case, the hung-up peer, and the takeover are proven by `cargo test`, which runs in the same sandbox the gate builds. `poll_ready` is the crate's one `unsafe` site and the row counts the `#[allow(unsafe_code)]` attributes rather than trusting the lint.

## Yellow-light choices

- **`libc` instead of `nix`/`mio`.** One syscall, no async runtime, and the `unsafe` stays in one function with a `# Safety` block the row counts. The alternative that needed no new crate at all — a thread per peer with blocking reads — is the shape §2's *no process left* rule makes expensive to shut down.
- **No self-pipe.** §2 suggested one as the preferred direction for releasing a blocked `accept()`, but the loop does not block in `accept()`: it blocks in `poll()` with an infinite timeout, and a delivered signal is what makes that return `EINTR`. Adding a pipe would be a second fd to keep in sync for a wake that already happens.
- **`clients` counts the asker.** Reporting "peers connected right now" is what the daemon can measure at the moment it answers; a number that silently excludes the reader would be the kind of field a later row has to reinterpret.
- **`docs/adr/0007-*` joined the due-docs map.** A new required artifact is a change to what the gate demands, and it is this row's own; if the owner would rather 0007 stay unenforced, delete the map line and the ADR keeps its word without a red on it.
- **The refusal frames carry no `id`.** When the line could not be parsed at all there is nothing to correlate against, so `{"type":"error","code":"parse_error",…}` has no `id` key rather than `"id":null`.

## Open, left open

- **`docs/SPEC.md` is edited on two lines and nowhere else.** `AGENTS.md` still calls SPEC a verbatim owner copy that is "never edited here"; this row edited it twice, each on the owner's written instruction, and both line diffs are in the PR report rather than buried here. The §8 row was left asking the question §2 had just answered until the owner approved that second line, so the spec no longer contradicts itself about the crate.
- `sources.rs` is still absent on purpose (ADR 0003 pins its definition, not this row). `telemetry.rs` and `/proc` sampling are T016; `snapshot` carries **no** telemetry and **no** profile today, and the doc says a field is added in the PR that produces it.
- `$XDG_RUNTIME_DIR/cattinum/` itself belongs to `scripts/start-session.sh` (T007) — the daemon only owns `core.sock` inside it.
- The unpinned cause behind item 4 above, and the fact that `--live` still has no daemon probe: T009's client is what will exercise the socket from outside the test harness.

## For the owner

- Merge, then flip T006 → `DONE`. M3 ("daemon ⇄ shell khớp nhau bằng hợp đồng") is met on the daemon side from here; the shell side is T009.
- Both `docs/SPEC.md` edits are in: §2 carries the ruling, §8's row now agrees with it and keeps only `threading size / channel type / timeout` as **chưa đo**. `AGENTS.md` no longer claims §2 says `std`-only.
- ADR `0007`'s number and its place in the due-docs map, plus `stat` / `sleep` / `timeout` in `REQUIRED_BINS`, are **confirmed by the owner** for this PR; `0005` is still reserved for T016. `stat` is not vestigial — `tools/verify.sh:944` grades `stat -c '%a'` on the socket directory, which is the only place the `0700` rule is checked.
- Carried from T003/T004 and untouched here: MSRV `1.85` is declared but never compiled against, `toml = "0.8"` sits a major below the registry, and `gate.yml` has no cargo cache or `--locked`.

## Rollback

Reverting this PR's squash commit removes: `docs/ipc-protocol.md`, `docs/adr/0007-daemon-poll-loop-and-libc.md`, this doc, `core/src/{bus,dispatch,env,protocol,server}.rs`, `core/tests/{bus,daemon,dispatch,protocol}.rs`, the `daemon` subcommand from `core/src/main.rs`, the `libc`/`signal-hook` lines from `core/Cargo.toml` (the `unused_dependencies` lint allow comes back with the revert, since it was deleted here), the `Core IPC + lifecycle` section, its break fixture and the `docs/adr/0007-*` due-docs entry from `tools/verify.sh`, and the `AGENTS.md` / `README.md` / `docs/architecture.md` corrections. It also puts `docs/SPEC.md` §2 back to "daemon chỉ dùng `std` (không `libc`)" and §8's row back to **chưa chốt / chờ owner**, which re-opens the contradiction ADR 0007 exists to settle. `docs map` then reads `FAIL | … missing due docs: docs/ipc-protocol.md (T006) docs/adr/0007-* (T006)` while the row stays `DOING`, or `SKIP (T006 chưa DONE)` if the registry cell is rolled back with it; `daemon lifecycle` reddens on `cargo build` because `main.rs` no longer names the modules. Nothing outside the repo is touched — the daemon ran only against `XDG_RUNTIME_DIR` under `tools/out/daemon/` and one throwaway scratch directory outside the tree, `bind` never reached the live `$XDG_RUNTIME_DIR`, and no live Hyprland or D-Bus socket was opened.
