# IPC protocol

The NDJSON contract between `cattinum-core` and everything that talks to it. `docs/SPEC.md` §2 fixes the transport (one JSON value per line, socket `$XDG_RUNTIME_DIR/cattinum/core.sock`) and leaves the frames to this file. It was written **before any widget existed** (§6's ordering: isolation → ipc-protocol → widgets), so a consumer is written against a contract instead of a guess, and a producer cannot rename a field to match whatever the client happened to read.

`core/src/protocol.rs` is the schema and this document is its prose. **One frame is defined in one place**: a QML client that invents its own field names is a regression to trial-and-error (§6's note on T009), and so is a daemon that answers a name no widget reads. Names here are grep-visible in both.

## Consumers today

| Consumer | Row | Reads |
| --- | --- | --- |
| `quickshell/bar/Bar.qml` through `quickshell/services/CoreClient.qml` | T008 | the `hello` and `snapshot` replies, and today only `daemonAlive` from them |
| the same client's CPU/RAM cells | T016 | the telemetry fields, once a snapshot carries them |

Nothing else. §8 lists "the bus currently feeds only a bar" as an open item owned by the owner, and T008, which put that bar on disk, does not settle it: the message set below is the plumbing a daemon needs to answer a request, not a feature surface. `subscribe`, `set_profile` and any other name live in *Reserved* until the row that produces them exists, and a row may not emit or read a Reserved name before its own PR. The `IPC client` row (T009, the row that owns `quickshell/services/CoreClient.qml`) reads this file's *Requests*, *Replies* and *Errors* tables and requires the client, `core/src/protocol.rs` and the document to name the same sets, then sends the frames it assembled to a real daemon and requires the answers to match the field table; it scans the same Reserved list out of the code. So a name cannot enter the client before it enters this file, and a field this file promises but the daemon never emits cannot stay promised.

## Transport

| Mode | Command | Reads | Writes | Socket file |
| --- | --- | --- | --- | --- |
| stdio | `cattinum-core daemon --stdout` | stdin | stdout | none |
| socket | `cattinum-core daemon` | `$XDG_RUNTIME_DIR/cattinum/core.sock` | same | created at start, unlinked at shutdown |

Both modes run the same loop, the same parser and the same dispatch; only the peer differs. A client connects with `UnixStream::connect` (`socat - UNIX-CONNECT:"$XDG_RUNTIME_DIR/cattinum/core.sock"` is enough to probe by hand). The socket mode serves several clients at once; a reply goes back to the client that asked, never to everyone.

## Framing

- One JSON **object** per line, UTF-8, `\n` terminated, no embedded newlines.
- A frame is at most **64 KiB** (`protocol::MAX_FRAME_BYTES`). The limit exists so a stuck writer cannot grow the daemon's buffer without bound; over it the line is refused with `frame_too_long` and the connection stays open. The number is a chosen parameter, not a measurement.
- An inbound line is parsed, dispatched, and answered before the next line from that client is read.
- A client that closes its end is dropped silently; it is not an error. In stdio mode the one peer closing is the whole bus closing, so stdin EOF takes the shutdown path below and the daemon exits `0`.
- A line that is not valid UTF-8 is a `parse_error`, not a disconnect; the bytes are dropped with the line that carried them.
- `\n` is the only delimiter. Whitespace before it belongs to JSON, so `echo`-style clients and a stray `\r` still parse — measured, and asserted in `core/tests/bus.rs`. A client must not rely on that: it is the parser being generous, not a second framing rule.

## Requests

Every request carries `"type"`; the closed set the daemon answers today is `hello` and `snapshot`. An optional `"id"` (integer or string) is echoed back into the answer so a client that pipelines requests can match them — the daemon never allocates one and never interprets it. Matching is the client's job and it has to be a real match: `CoreClient.qml` keeps the ids it has asked and not been answered for, and drops a reply whose `id` it never issued, so a torn or foreign line cannot be read as a live daemon. The release happens before the client looks at the body, because an `error` answer echoes an id too and has no reply to dispatch. The `IPC client` row requires both halves.

| Request | Purpose |
| --- | --- |
| `{"type":"hello","id":1}` | handshake: does this daemon speak this protocol |
| `{"type":"snapshot","id":2}` | everything the daemon knows right now |

Unknown fields inside a known request are ignored, so a newer client can send more. An unknown `"type"` is refused.

## Replies

`{"type":"reply","id":<echoed>,"reply":{<one kind>:<object>}}`

```json
{"type":"reply","id":1,"reply":{"hello":{"protocol":1,"version":"0.0.0","mode":"stdio"}}}
{"type":"reply","id":2,"reply":{"snapshot":{"pid":4242,"protocol":1,"version":"0.0.0","mode":"socket","uptime_ms":1203,"socket":"/run/user/1000/cattinum/core.sock","clients":1}}}
```

| Field | Present in | Meaning |
| --- | --- | --- |
| `protocol` | both | integer protocol revision, `protocol::PROTOCOL` |
| `version` | both | the crate version from `Cargo.toml` |
| `mode` | both | `"stdio"` or `"socket"` |
| `pid` | snapshot | the daemon's own pid |
| `uptime_ms` | snapshot | milliseconds since the loop started |
| `socket` | snapshot | the socket path, absent in stdio mode |
| `clients` | snapshot | peers connected to the socket right now, the asker included; `0` in stdio mode, which has no listener |

A snapshot carries **no telemetry and no profile** yet: `/proc` sampling is T016 and the active-profile fact is a state file read by the config loader (`docs/architecture.md`). A field is added here in the same PR that produces it, never in the PR that plans to.

## Errors

`{"type":"error","id":<echoed or absent>,"code":"<code>","message":"<one English line>"}`

| `code` | Cause | Connection |
| --- | --- | --- |
| `parse_error` | the line is not a JSON object | kept open |
| `unknown_type` | JSON object, but `"type"` is missing, is not a string, or is not in the closed set | kept open |
| `frame_too_long` | the line exceeds `MAX_FRAME_BYTES` | kept open |

Three codes, three reachable causes, no code that no input produces. The set is closed: **a new code gets a row in this table before any `Err` arm returns it** — the same rule §5 states for process exit codes, which are a different namespace and are not reused here.

## Lifecycle

Start: resolve paths through `env.rs` (never string-concatenate a socket path at a call site), create `$XDG_RUNTIME_DIR/cattinum` as `0700` refusing a symlink, a non-directory, or a directory group/other may write to, bind, then enter the loop. The loop blocks in one `poll()` with no timeout, watching the listener and every peer (`POLLOUT` only for a peer with unwritten bytes); nothing wakes on a clock (§0's zero-polling principle). A signal is not an fd on that list: it arrives as `EINTR` from `poll`, which the loop reads as "check the stop flag and block again" — see `docs/adr/0007-daemon-poll-loop-and-libc.md`.

Stop — `SIGTERM` and `SIGINT` take this one path: stop accepting → mark sources stopping → join reader threads → close the socket → **unlink `core.sock`** → exit `0`. In T006 the loop is single-threaded (the owner's ruling, ADR 0007), so the join step is deliberately a no-op until a row adds a thread, and *no process left* is structural rather than cleaned up afterwards. `$XDG_RUNTIME_DIR/cattinum/` itself belongs to `start-session.sh` (T007).

A stale `core.sock` left by a killed daemon does not block the next start: `bind` fails, one `connect` probe distinguishes the cases — success means a live daemon owns the name and the new process exits `1` rather than stealing it, `ECONNREFUSED` means a corpse, so the file is unlinked and the bind is retried once. Only a socket-shaped file at that path is ever removed: a regular file or a directory is reported and left alone. No polling, no sleep, no blind unlink.

## Versioning

`protocol` is a single integer, bumped in `protocol::PROTOCOL` and here in the same commit. Adding an optional field or a new request type does not bump it; renaming, removing, or changing what a field means does. `hello` is how a client asks before it trusts an answer.

A client pins the revision it was written against instead of adopting whatever answers it: `CoreClient.qml` declares `expectedProtocol`, and the `IPC client` row requires that literal to equal `protocol::PROTOCOL`. On a mismatch the client sets `protocolMismatch`, keeps the socket open, and interprets nothing else from that daemon — the fact belongs on the bar, not as a shell that stops. The literal is written out because QML cannot import a Rust constant, which is exactly why the row compares the two numbers rather than trusting either alone.
