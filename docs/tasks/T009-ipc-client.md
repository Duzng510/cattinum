# T009 — The bus client: three sources of the same contract, and one daemon that has to answer

## Delivered

- `quickshell/services/CoreClient.qml` (78 → 105 lines) — the three gaps the owner named are closed in the shipped file, not in a copy: `expectedProtocol` pinned so a daemon on another revision is a *displayed fact* (`protocolMismatch`) rather than data to interpret; a `waiting` table of ids the client actually issued, so an answer with an unknown `id` cannot declare the daemon alive and a refusal cannot strand one; and a reconnect that rides an existing wake-up (`refresh()` writes `bus.connected = true`) instead of a timer, because §0 forbids the poll.
- `tools/verify.sh` (+~330) — `IPC client` (T009) registered in place of `check_unimplemented`, with the extraction helpers (`ipc_section`, `ipc_table_rows`, `ipc_doc_*`, `ipc_rs_*`, `ipc_qml_*`, `ipc_frame`, `ipc_reserved_hits`) and seven `--break` plants.
- The same file, moved by the owner's ruling: the Reserved-name scan and the request-name-∈-doc check left `OSD sources` (T008) for this row, since AGENTS.md keys a gate step to the row that owns the artifact and the frame vocabulary belongs to the client row. `OSD sources` keeps sources/priming/timer/colour, its PASS literal was reworded, and its `reserved-frame` plant moved here.
- `tools/verify.sh` — `daemon_binary()` extracted from `check_daemon_lifecycle_impl`, so the built `cattinum-core` has one home for both rows. The `daemon lifecycle` row was re-run after the refactor (below).
- `docs/ipc-protocol.md` — which row enforces what, plus the client-side rules the document only implied (id matching, the pinned revision, the event-driven reconnect). `docs/architecture.md` — a "The bus client (T009)" section with the three rules and the honest limit. `docs/isolation-and-testing.md` — the new sandbox and the measured claim that stdio mode creates no runtime directory.

## The trap this row is judged on

§243 accepts the client when its frames "khớp docs/ipc-protocol.md, không tự định nghĩa lại"; §273 names the failure — each side inventing its own frame, and a client that concatenates a socket path instead of using `env.rs`. A grep of the QML for the strings `hello`/`snapshot` would print PASS while the contract rotted in three places at once, so the row is a **three-way agreement plus a live round trip**:

- Names, kinds, envelope keys, request keys, error codes, reply fields and the socket suffix are read out of the document, out of `core/src/protocol.rs` and out of `CoreClient.qml`, and compared pairwise. Nothing in the row is a frame name typed by hand: the Reserved list, the `absent in stdio mode` qualifier, `MAX_FRAME_BYTES` and `PROTOCOL` all come out of the artifacts too.
- Every extraction is required non-empty *before* any comparison, because an empty set equals an empty set.
- Then the frames the extraction assembles are sent to the **built binary** over stdio, and the answers are checked field by field against the document's table — including that each error code the doc promises is actually produced, and that a frame over the size limit is refused while the *same* connection still answers the next request.

## Measured while writing

1. **QML cannot be executed on this host, so the row could not be "run the client".** QuickShell's Io/Hyprland plugins are `linktarget` modules with no `.so` beside them, and `/usr/lib/qt6/bin/qml` cannot import `Quickshell.Io`. That is why the grading is source + a live daemon, and why the alternative the owner rejected (an ES-module copy of the client executed under node) would have measured a reimplementation rather than the shipped file.
2. **`Socket.connected` is writable, which is what makes the reconnect expressible without a timer.** From the installed `.qmltypes`: the property carries both `read: "isConnected"` and `write: "setConnected"`. The gate can prove the accessor exists and that no `Timer` is involved; it cannot prove a live session recovers — see *Open*.
3. **The field scanner reported an empty schema.** `Request::Hello { id: Option<Value> }` (core/src/protocol.rs:25) shares its variant name with `Body::Hello`, so an unscoped scan hit the first one and stopped at its closing brace, yielding zero fields — the row would have said protocol.rs emits nothing. Now scoped `/^enum Body/,/^}/`.
4. **A markdown header was being read as an error code.** The Errors table's own header is `` | `code` | Cause | Connection | ``, which matched the code-row pattern, so the doc set became `[code frame_too_long parse_error unknown_type]` and the row failed against a table caption. Fixed with `ipc_table_rows` (body rows after the `| --- |` separator), now applied to all three tables so a header cell can never count as contract data.
5. **A grep that cannot match what it is looking for.** `"reply":{$kind:` found nothing in a file that visibly contains `"reply":{"hello":` — the daemon emits the closing quote before the colon, so the pattern needs `…":`. Isolated by counting matches for each prefix (`reply":{"hello` → 2, `reply":{"hello:` → 0). Both the per-kind and the surviving-frame greps were wrong in the same way.
6. **A refactor moved a cache into a subshell.** `bin="$(daemon_binary)"` captured the path but lost `DAEMON_BIN="$bin"`, and `daemon lifecycle` — a row this task was not supposed to touch — then died with `: command not found` at `daemon_start`. The caller assigns the global. Re-running the untouched row after the shared helper landed is what caught it.
7. **The `doc-drift` plant sed-edited a line that does not exist.** `/^| `{"type":"snapshot"`/d` assumed the table cell ends right after the name; the real row is `` | `{"type":"snapshot","id":2}` ``. The landing check reported `the fixture did not remove the request from the table` rather than the row silently grading four plants.
8. **The Reserved list comes out of prose, and prose runs on.** `ipc_doc_reserved` cuts the paragraph at ` live in` before taking backticked names, because the sentence continues on the same line with `` `OSD sources` ``-style citations. The row also refuses to run a scan that would contradict itself: a name in both the Requests table and Reserved is reported, not silently preferred.
9. **The socket suffix has exactly three legal spellings.** The doc's Transport row, `APP_DIR`/`SOCKET_NAME` in `core/src/env.rs`, and the client's literal must all give `cattinum/core.sock`, and no Rust file outside `env.rs` may write the name in code (comment lines are excluded, so the docs inside the code stay legal).
10. **The pending-id table leaked on every refusal.** The first version released an id inside the reply path, but the document's error shape echoes an `id` and carries no reply body at all — so each `parse_error`, `unknown_type` or `frame_too_long` answer stranded a key for the life of the session, in a shell that is meant to run for weeks. The release now happens before the dispatch, and the row grades the **order** (a plant that moves the release into the `hello` branch prints `a pending id is released only after the reply bodies are dispatched`) instead of accepting the guard's mere presence, which is the same lesson T008 learned about priming the OSD.

## Evidence

Full gate on this branch: `GATE: PASS (26 pass, 6 skip)` — one row moved from `SKIP (T009 chưa DONE)` to a graded PASS. The row's own line:

```
PASS | Core IPC + lifecycle | IPC client | ipc client: 2 request names, 2 reply kinds and 3 error codes agree across docs/ipc-protocol.md, core/src/protocol.rs and quickshell/services/CoreClient.qml; 3 envelope keys and 2 request keys pinned to the prose; live daemon answered both kinds with every field the doc declares, reproduced all 3 codes, refused a 65536-byte frame and kept the bus open; client reads only declared fields and releases a pending id before it dispatches a body; socket suffix cattinum/core.sock shared by doc, env.rs and client; protocol pin 1 equals protocol::PROTOCOL; no Reserved name in code
```

`--break "IPC client"` — seven plants, each on a fresh copy of `quickshell/`, the doc and `core/src/` under `tools/out/break/ipc-root/`; two guard lines per fault where a plant trips more than one comparison:

```
FAIL | Core IPC + lifecycle | IPC client | rename-request -> quickshell/services/CoreClient.qml sends [hello snapshots] but docs/ipc-protocol.md's Requests table lists [hello snapshot] ; protocol-pin -> the client expects protocol 2 while protocol::PROTOCOL is 1 ; invented-field -> the client reads snapshot.cpu_percent, which docs/ipc-protocol.md does not declare for that reply;the client reads snapshot.cpu_percent, which core/src/protocol.rs never emits ; socket-literal -> quickshell/services/CoreClient.qml concatenates cattinum/bar.sock but docs/ipc-protocol.md says cattinum/core.sock ; doc-drift -> protocol.rs answers [hello snapshot] but docs/ipc-protocol.md's Requests table lists [hello];quickshell/services/CoreClient.qml sends [hello snapshot] but docs/ipc-protocol.md's Requests table lists [hello] ; late-release -> a pending id is released only after the reply bodies are dispatched, so an error answer strands it ; reserved-frame -> quickshell/services/CoreClient.qml sends [hello snapshot subscribe] but docs/ipc-protocol.md's Requests table lists [hello snapshot];a Reserved frame name is used in code at quickshell/services/CoreClient.qml:58 
GATE: FAIL (1 check(s) failed, 25 pass, 6 skip)
```

`--break "OSD sources"` after the move — three plants, still each naming its own assertion, and the reserved frame is no longer this row's business:

```
FAIL | OSD sources | OSD sources | bad-member -> Warning: …/tools/out/break/qml-root/quickshell/shell.qml:27:21: Member "osdVisivle" not found on type "Ui" [missing-property] ; no-prime -> the baseline guard does not precede the card call site in Osd.qml ; hex-colour -> 1 inline hex colour(s) outside the generated palette
```

`daemon lifecycle` after the `daemon_binary` extraction: `PASS | Core IPC + lifecycle | daemon lifecycle | daemon: stdio replies+errors, SIGTERM and SIGINT clean, core.sock unlinked, stale socket taken over by a live listener, 1 unsafe site`.

**CI is not this machine** (unchanged from T008): this row needs `cargo`, coreutils and the repo's own files — no Qt6 tooling — so it runs on CI too, unlike the qmllint-backed rows that print `SKIP` there.

## Yellow-light choices

- The row greps source and spawns a daemon; it does not run the client. A QML *runtime* fault inside a handler body is out of reach — `qmllint` covers members and syntax, and the live round trip covers the wire.
- `expectedProtocol` is a literal because QML cannot import a Rust constant. The alternative (trust the answered `protocol`) is what the pin exists to prevent, so the duplication is kept and *graded* rather than removed.
- The live half uses stdio, per T006's rule that the gate never opens `core.sock`; a socket client would be a new read source on the live session.

## Open, left open

- Whether a session recovers after the daemon restarts — `bus.connected = true` actually re-establishing a connection — is a `--live` probe nobody has run yet. The row proves the mechanism is written and timer-free, not that it healed a dead socket.
- `clients` is asserted present and `0` in stdio, not its multi-client semantics; that belongs to the row that grows a second consumer.
- `version` is compared only for presence. Pinning it to `Cargo.toml` would make every release a gate fix, which §6 does not ask for.

## For the owner

The three rulings are implemented as chosen: the machine is three-way + round trip; all three client gaps are closed; the frame scans live in `IPC client` and `docs/ipc-protocol.md` says so. Merge is squash; `T009` flips to `DONE` only on `main` after the merge.

## Rollback

Revert the commit(s) on this branch: `quickshell/services/CoreClient.qml` returns to T008's version, and `tools/verify.sh` loses the `ipc_*` helpers, the `IPC client` registration and break case, and the `daemon_binary` extraction (`check_daemon_lifecycle_impl` goes back to building inline, and `OSD sources` regains the Reserved/request scans and its `reserved-frame` plant). The three docs return to their pre-PR text; no generated file and nothing outside the repo changes.
