# 0007. The daemon waits on one `poll()`, so `libc` and `signal-hook` enter `core/`

Status: accepted (2027-01-02) · decided by the owner in two rulings during T006 (`docs/tasks/T006-ipc-and-daemon.md`) · recorded in T006. This ADR **deviates from `docs/SPEC.md` §2's line "daemon chỉ dùng `std` (không tokio, không `nix`, không `libc`)"**, which is a requirement written as a requirement; SPEC is a verbatim owner copy and is not edited in this repo, so the override lives here and the §2 wording needs the owner's amendment.

## Context

§2 fixes several things at once: the loop may never wake on a clock, one blocked step has to release in a bounded number of steps when a stop signal arrives, `SIGTERM` and `SIGINT` share one shutdown path, and the crate denies `unsafe`. It lists the mechanism as **chưa đo** and the signal-catching approach as **chưa chốt / chờ owner** — so T006 had to settle both, and it could not do it from the spec text alone.

What `std` actually offers, measured rather than assumed:

- `UnixListener` and `UnixStream` have **no readiness query**. `rustc --edition 2021` on a program calling `listener.ready()` / `stream.ready()` fails with two `E0599: no method named 'ready'` errors. The only non-blocking lever is `set_nonblocking`, which turns a wait into a spin: a loop that tries each fd in turn has to sleep between rounds to avoid burning a core, and that is exactly the shape §"No polling" forbids.
- Serving a listener *and* N peers from one thread needs a call that blocks on all of them at once. `std` has no such call at any level of abstraction.
- `std` has no signal API at all: no handler registration, no signalfd, no self-pipe helper. Which is why §2 asked the owner rather than answering itself.

The options on the table were: a thread per peer with a blocking read and a channel (multiple threads to join, and `accept()` still blocks alone), a non-blocking spin with a sleep (banned), `mio`/`nix` (a large dependency for one syscall), or `libc::poll` with one event loop.

## Decision

- **One poll-based event loop, single-threaded** (the owner's ruling). `poll()` with an infinite timeout watches the listener and every peer; `POLLOUT` is requested only for a peer that has unwritten bytes. A peer accepted mid-round is served by the next `poll`, which cannot miss data already queued.
- **`libc` is a dependency for that one call.** Everything else in the crate stays `std`.
- **`signal-hook` (`default-features = false`) carries the signals** (the owner's ruling), through `flag::register` onto an `AtomicBool`. Handlers allocate nothing; the daemon owns no signal-handling `unsafe`.
- **`poll()` is the crate's only `unsafe` site**, documented with a `# Safety` block, and the crate keeps `unsafe_code = "deny"` with one `#[allow(unsafe_code)]`. The `daemon lifecycle` gate row counts the allow sites and fails on a second one.
- **No self-pipe.** A delivered signal makes the blocked `poll` return `EINTR`, which the loop treats as "look again", so the stop flag is read one step after the signal — §2's bounded release, without a wake-up descriptor to keep in sync.
- **A stale `core.sock` is distinguished by one `connect`** (§2's other open question): success means a live daemon owns the name and the newcomer exits `1` instead of stealing the bus; a refused connect plus a socket file type means a corpse, so the name is unlinked and bound once more. A regular file or directory at that path is refused, never deleted.

## Consequences

- `core/`'s dependency set is five crates, not the three `AGENTS.md` recorded; the manifest comment on `libc` and `signal-hook` says which rule each one is paid for, and the gate has no dependency law to keep that honest — a future row is the place to add one. What the two crates actually drag in, measured: `signal-hook` brings `signal-hook-registry` and `errno`, and the host `cargo tree -e normal` carries **no** Windows entry, though `Cargo.lock` records `windows-sys` and `windows-link` for targets this project never builds.
- SPEC §2's parenthetical is now false as written. It is left in place because SPEC is the owner's verbatim document; the divergence is stated here, in the task doc, and in the T006 report so §2 can be amended by the owner rather than silently rewritten by a row.
- The single-threaded loop means a slow peer stalls the round: `flush` writes what the peer takes now and keeps the rest for the next `POLLOUT`. A peer that never drains slows the others rather than being killed — acceptable for a bar and an OSD, and the first thing to revisit if a consumer ever streams.
- `join reader threads` in §2's shutdown order is a deliberate no-op today. It becomes real in the row that adds the `/proc` sampler (T016), and the ordering rule itself is unchanged.
- Threading size, channel type and timeouts stay **chưa đo** on purpose: this design has no thread and no channel, so writing numbers for them would be inventing a threshold.
