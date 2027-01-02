# Architecture

Map of the running system: what each process owns, where a fact may be read, and which file is allowed to change what. `docs/SPEC.md` (Vietnamese, the owner's verbatim copy) stays authoritative; the `§` citations below point into it. Decisions are recorded in `docs/adr/`, and the working rules plus gate contract live in `README.md` and `AGENTS.md`.

Status: the theme generator, the Hyprland config tree, the terminal trio, the daemon (`theme render` / `theme check` / `daemon`, both bus modes), the session launcher and the first two shell widgets are on disk and measured. Nothing has been *displayed*: no row launches QuickShell, so the QML is judged by type info and static scan only. The control centre, notifications, wallpaper UI and session entry are specified but not written, so the sections below that describe them are boundaries a later row must not cross, not behaviour you can run today.

## Principles

- **Zero polling shell loop** (§0, §5). Periodic work lives only in the daemon, on an interval that releases immediately when a stop is requested. No `while true; do … sleep` in a script, no QML `Timer` spawning a subprocess to read state, no polling the D-Bus or Hyprland socket from shell code. The gate's `no-polling` row greps for exactly those shapes.
- **One colour source** (§0, §2). `theme/catppuccin-mocha.toml` is the only place a colour decision is made; every surface, including the terminal, is generated from it. Inline hex in a tracked file is what the gate is built to catch.
- **One writer per fact** (§3). Each runtime file has exactly one process that creates it and, where the spec says so, removes it. See the state table below.
- **Repo independence** (§7). Nothing outside the tree is read or written: not the running Hyprland config, not the ghostty/starship/fastfetch configs in daily use. `docs/isolation-and-testing.md` keeps the closed list of permitted read-only sources, and a new one needs a row there before code opens it.
- **Every claim is measured or labelled** (§8). `chưa đo` and `chưa chốt / chờ owner` are carried forward verbatim rather than resolved by inference.

## Process model

| Process | Owns | Must not |
| --- | --- | --- |
| Hyprland 0.57.2 | windows, workspaces, input, key bindings, the config tree under `hypr/` | — |
| `cattinum-core` (daemon, `core/`) | NDJSON bus, `/proc` telemetry, the socket at `$XDG_RUNTIME_DIR/cattinum/core.sock` | hold a D-Bus connection, spawn a UI, or wake on a clock (§2's `std`-only rule is superseded by ADR 0007, which spends the two added crates on one syscall and two signals) |
| QuickShell 0.3.2 shell (`quickshell/`) | bar, OSD, notifications, control centre, wallpaper UI, desktop-bus reads | run a periodic wake-up, register a global shortcut (the API does not exist) |
| Scripts (`scripts/`, later rows) | the handoff between a key press and a state file | poll, or write outside the repo and `$XDG_STATE_HOME/cattinum/` before adoption |

Keys reach the shell only through Hyprland bindings that call scripts, and the shell reacts to the resulting state or device change (`docs/adr/0003`). `docs/keybinds.md` is that contract in the user's language.

## Tree (§3)

```
core/          Cargo.toml · Cargo.lock · src/{lib,main,render,theme}.rs · tests/render.rs
               T006: src/{bus,dispatch,env,protocol,server}.rs · tests/{bus,daemon,dispatch,protocol}.rs
               planned: src/{sources,telemetry}.rs · tests/{sources,telemetry}.rs
hypr/          hyprland.lua (hand-written entry) · config/{appearance,animations}.lua · config/profiles/*.lua (generated)
               planned, hand-written: config/{keybinds,variables}.lua (T015)
quickshell/    shell.qml (T008) · bar/Bar.qml · osd/Osd.qml · theme/Theme.qml (generated) ·
               services/CoreClient.qml · state/Ui.qml · theme/CatPalette.qml (the last three singletons with a qmldir)
               planned: controlcenter/ · notifications/ · wallpaper/
terminal/      ghostty/config · ghostty/profiles/*.conf · starship.toml · fastfetch/cattinum.jsonc (generated)
theme/         catppuccin-mocha.toml          ← single source of truth for colour
scripts/       start-session.sh (T007)
               planned: terminal · toggle-profile · set-wallpaper · screenshot · bootstrap · rollback · install-session-entry · bench
tools/         verify.sh · out/ (gitignored: fixtures, sandboxes, logs)
docs/          SPEC · HOUSE_RULES · TASKS · architecture · keybinds · isolation-and-testing · ipc-protocol (T006) · benchmarks (T016) · adr/ · tasks/
```

Directories appear with their first real file, never as placeholders; `.gitkeep` and empty directories are a gate `FAIL` (§1).

## Generated vs hand-written (§3)

The classification is by authorship, not by location, and the lists are closed. `theme render` writes ten files; `theme check` exits `4` on drift, and the gate's `generated-in-sync` and `render byte-stable` rows grade the same list:

| Generated | Hand-written |
| --- | --- |
| `hypr/config/appearance.lua` · `hypr/config/animations.lua` · `hypr/config/profiles/*.lua` · `quickshell/theme/Theme.qml` · `terminal/ghostty/config` · `terminal/ghostty/profiles/*.conf` · `terminal/starship.toml` · `terminal/fastfetch/cattinum.jsonc` | `theme/catppuccin-mocha.toml` · `hypr/hyprland.lua` · `hypr/config/keybinds.lua` · `hypr/config/variables.lua` · `tools/verify.sh` · `scripts/**` · every `.qml` under `quickshell/` except `theme/Theme.qml` |

Changing a generated file means changing `core/src/render.rs` and regenerating. A generated output edited by hand is drift even if it renders correctly, and an extra profile file (`config/profiles/lunar.lua`, `ghostty/profiles/lunar.conf`) is drift too, because the profile set is owned by the theme source.

## Colour, profiles and the no-re-login toggle

`theme/catppuccin-mocha.toml` carries `[meta]`, `[palette]` (Catppuccin Mocha, verified against catppuccin/palette 1.8.0), `[semantic]` roles, `[appearance]`, `[font]`, `[terminal]` + `[terminal.ansi]`, the animation curves and leaves, and `[profile.beauty]` / `[profile.eco]`. Both profile tables hold the same keys, so one renderer serves both; the difference is animations, blur, shadow and opacity — the parts an iGPU actually pays for.

The active profile is a fact on disk, read at config load:

| State | Single writer | Readers |
| --- | --- | --- |
| `$XDG_STATE_HOME/cattinum/profile` | the generator and `scripts/toggle-profile.sh` (T022) | `hypr/hyprland.lua` (falls back to `beauty` on anything unreadable) |
| `$XDG_RUNTIME_DIR/cattinum/hypr.sig` | `scripts/start-session.sh` (T007) — the only writer in a session's life | `scripts/toggle-profile.sh`, which **only compares** it and refuses to reload on a mismatch or a missing file |
| `$XDG_RUNTIME_DIR/cattinum/core.sock` | the daemon (creates on start, removes on shutdown) | `quickshell/services/CoreClient.qml` (written in T008, owned by the `IPC client` row in T009) — the only client today, and `docs/ipc-protocol.md` is its contract |
| `$XDG_RUNTIME_DIR/cattinum/core.pid` | `scripts/start-session.sh` (T007) — writes on start, removes on teardown | `scripts/start-session.sh` only, and by argv, not by `kill -0` |
| `$XDG_STATE_HOME/cattinum/wallpaper-candidates`, `picker` | `scripts/set-wallpaper.sh` (T019/T020) | `Wallpaper.qml`, `WallpaperPicker.qml` |

A toggle is therefore: write the profile name, regenerate, reload Hyprland's config — no re-login (§0). The signature is what makes the reload safe: a stale `hypr.sig` from a crashed session simply does not match the next instance, so a reload is refused rather than aimed at whoever owns the socket today. Teardown removes `$XDG_RUNTIME_DIR/cattinum/`.

**Known gap (§3):** the profile keys call the script, not the daemon, so the active profile is agreed by a state file rather than by one process. The intended shape is to route the toggle through the bus (`set_profile`) so daemon, shell and keybind agree, with `toggle-profile.sh` left as the fallback and the state-file writer. That is its own task, not part of T022; until then this line and the note in the T009 task doc are where the gap is recorded — not in `AGENTS.md`.

## Terminal trio (T004)

Direction chosen: **the trio is generated**, not resolved at run time (§3's open fork, settled by measurement in `docs/tasks/T004-terminal-trio.md`). Starship takes one TOML file and has no include mechanism, fastfetch would have to be handed a file installed into the live user config dir, and ghostty cannot resolve a palette reference — so a run-time indirection has nothing to attach to without writing outside the repo. Consequences: the closed generated list grew from five files to ten, `[terminal.ansi]` is the 16-slot ramp that a terminal addresses by number, and starship is emitted with `[palettes.cattinum]` so the prompt references semantic roles only.

Repo-side only, still. Where these files are installed is undecided (`docs/SPEC.md` §7's plan table), and launching ghostty with a profile layer belongs to `scripts/terminal.sh` (T014).

## Daemon and shutdown model (§2)

Event-driven, one JSON value per line over NDJSON: `cattinum-core daemon --stdout` speaks the bus on stdin/stdout, `cattinum-core daemon` serves the socket. Both are implemented in T006 — the binary is now `theme render` / `theme check` / `daemon`, and `docs/ipc-protocol.md` was written **before** any widget consumes it. The loop is a single-threaded `poll()` (ADR 0007), which is why `core/` carries `libc` and `signal-hook` next to the three crates §2 assumed; the frame grammar, the refusals and the readiness rules live there, not here.

Shutdown order is fixed by §2: stop accepting → mark sources stopping → join the `/proc` and socket reader threads → close the socket → **remove `core.sock`** → exit, with no thread and no process left behind. SIGTERM and SIGINT take the same path. A blocked `poll()` releases on the signal itself (`EINTR`), so the stop is one step rather than a wake-up descriptor; the join step is a no-op until a row adds a thread. A stale socket is told apart from a live one by one `connect`, not by a sleep. Still **chưa đo**, and deliberately not given numbers here: the `/proc` sampler's interval and channel (T016), thread count once threads exist, and any timeout.

## Session launcher and handoff (T007)

`scripts/start-session.sh` is the only thing that starts a daemon and the only writer of the two runtime files, in this order: claim `$XDG_RUNTIME_DIR/cattinum/` (refusing a symlink, a foreign owner, or a group- or world-writable directory, then `chmod 700`), resolve the backlight, ensure one daemon, delete a stale signature, hand off.

- **An absent `$XDG_RUNTIME_DIR` stops the script, twice over.** `session_dir` refuses when the variable is unset or empty, the caller refuses the assignment's exit status, and every writer of `$SESSION_DIR` refuses an empty path. The redundancy is the point: `die` inside `$(ensure_session_dir)` ends only that subshell, so a single-layer guard leaves `SESSION_DIR` empty and turns `rm -f -- "$SESSION_DIR/hypr.sig"`, `rmdir -- "$SESSION_DIR"` and the temp-file `mktemp` into operations on the filesystem root.
- **Binary resolution** — ADR 0006 left the priority order **chưa chốt**; the owner settled it in T007: the name on `$PATH` first, then the closed list `core/target/release/cattinum-core` → `core/target/debug/cattinum-core`, then stop and report. Nothing installs the binary onto `$PATH`; the gate's stub sits there on purpose, which is the same lookup with a different answer.
- **`hypr.sig` is stamped from inside the session.** `hypr/hyprland.lua` calls the launcher with `--stamp` through `hl.exec_cmd`, because the compositor is the one place `$HYPRLAND_INSTANCE_SIGNATURE` is known for certain. The env guard is load-bearing, not defensive: `hyprland --verify-config` parses the same file and *does* run its exec queue, so with no signature in the environment (CI) an unguarded call would write an empty one. The write is atomic (temp file in the same directory, `umask 077`, then `mv`), and an empty or whitespace-containing signature is refused without touching the file that is already there.
- **`core.pid` is provisional; the socket is the arbiter.** The pidfile names the process the launcher started, and a stale entry is trusted only when `/proc/<pid>/cmdline`'s `argv[0]` is the daemon binary — `kill -0` alone passes on a recycled pid. Whether a daemon is *serving* is `bind_fresh`'s `connect` probe (T006), never the pidfile.
- **Lifecycle: background handoff, `wait`, then teardown.** `exec` would leave the daemon with no one to stop it, so the launcher stays alive to send `SIGTERM` when the session exits, then removes `core.pid`, `hypr.sig` and the directory. Cleanup is therefore not deferred to a later row.
- **Backlight** follows §0 note 3 branch by branch: a preset is validated as a bare device name, candidates rank raw > platform > firmware, several names tied at the best rank leave the variable unset and log them, and no branch of it can abort a launch.

Still **chưa đo** (§8): `-- --config` reaching a real `start-hyprland`. The gate row proves the launcher's own argv against a stub, so the handoff string is a thing to run once, not evidence that it was run.

## Shell widgets (T008)

`quickshell/shell.qml` is the config entry and stays in the repo: no row installs it into `$XDG_CONFIG_HOME`, and the rows that launch it (T018, T021) own the argv. Two widgets hang off it — a `PanelWindow` holding `bar/Bar.qml` and a `FloatingWindow` whose `visible` follows `state/Ui.qml`'s `osdShown` — plus `notifications/Notifications.qml` from T011, which brings its own window because whether it is visible depends on a bus answer that arrives after the config loads, and one `Connections { target: Hyprland }` that asks the daemon for a fresh snapshot when the focused workspace changes. `services/CoreClient.qml` and `state/Ui.qml` are singletons carried in early on the owner's ruling that this row ships the minimum bar and OSD need; T009 and T010 extend them, and neither gets to rename what `docs/ipc-protocol.md` fixes.
Each of those windows writes its anchors as the value type's own booleans (`anchors.top: true`) and names `implicitWidth` and `implicitHeight` at its own level: QuickShell accepts a string list into `anchors` and anchors nothing with it, and a window with no implicit size keeps the toolkit's 100x100 default, so the geometry is graded statically by the `window geometry` row rather than left to a live run.

Ownership, in the only directions the later rows may use:

| Object | Owns | Reads | Must not |
| --- | --- | --- | --- |
| `bar/Bar.qml` | layout and strings | `Hyprland.workspaces`, `CoreClient.daemonAlive`, `SystemClock`, `CatPalette.*` | read a file, spawn a process, invent a snapshot field |
| `osd/Osd.qml` | the flash decision | `Pipewire.defaultAudioSink`/`defaultAudioSource`, two backlight `FileView`s, `CATTINUM_BACKLIGHT` | call `Ui.showOsd` for a first read or an unchanged value |
| `services/CoreClient.qml` | the socket and the last reply | `hello`, `snapshot` | send a name the protocol doc has not agreed to |
| `state/Ui.qml` | that a card was asked for | — | read a device |
| `notifications/Notifications.qml` | the notification cards and the bus-name guard | `NotificationServer.trackedNotifications`, one `busctl` `ListNames` answer, `CatPalette.*` | construct the server before the ask answers, or claim a name the reply says is owned |

The OSD is device-driven, not key-driven (ADR 0003): the card appears because a value changed, so a change made by a slider app or a hardware key flashes it just the same, and a missing tool or an unchanged value flashes nothing. The two halves of that rule are graded in `OSD sources` — the sources watched, and the baseline guard ordered before the `Ui.showOsd(` call site in `Osd.qml`. Counting that call site is not one of them: it belongs to `UI state`, the row that owns `state/Ui.qml`.

Bar's CPU/RAM cells print `—`. The snapshot answers today carry no telemetry (`docs/ipc-protocol.md`), and a field is added in the PR that produces it, so T016 lands the sampler and the reader together.

The bar's height is not written down anywhere. `bar/Bar.qml` is a `Row`, and a Positioner computes its implicit size from its children plus `padding`, so that number is what `shell.qml`'s `exclusiveZone` reads; assigning `implicitHeight` there would be a read-only error that aborts the entire config load, which `qmllint` does not report. The `positioner size` row scans for it.

A shell singleton may not take a name `QtQuick` already exports. `import QtQuick` brings a type named `Palette` with it, and that ambient name wins over a singleton of the same name declared by an imported directory — the widget still mounts while every member read arrives as `undefined`, which is how the palette reached the live session as invisible pills. The theme singleton is therefore `CatPalette`, and the `singleton names` row asks the Qt6 runtime whether each declared name is free.

How the QML is judged, and where that judge is blind, is in `docs/isolation-and-testing.md`; §7's rule that `qmllint` + `theme check` are the only automatic judges of appearance is unchanged, and looking like the mood board is still **Manual AC**.

## The bus client (T009)

`services/CoreClient.qml` is the shell's one connection, and the `IPC client` row owns it. Three rules from `docs/ipc-protocol.md` now live in its code:

| Rule | Shape in the client | Why the daemon cannot be trusted to cover it |
| --- | --- | --- |
| revision | `expectedProtocol`, and a mismatch sets `protocolMismatch` instead of being interpreted | a client that adopts whatever version answers it has nothing to check |
| correlation | a `waiting` table of ids it issued; an answer whose id is unknown is dropped, and the id is released before either answer kind is dispatched | a torn or foreign line would declare the daemon alive, and a refusal that keeps its id waiting strands a request the client will never re-send |
| recovery | `refresh()` writes `bus.connected = true` when the socket is closed, so the next event that already wakes the shell is the connect attempt | a daemon that died and came back leaves a closed fd, and §0 forbids a timer that polls for it |

The row reads the frame names out of the document, out of `core/src/protocol.rs` and out of this file, requires the three sets to be equal, then sends the frames it assembled to the built daemon and checks each answer field by field — which is how a promise in the table that the code never keeps becomes a red row instead of a live bug.

What it cannot prove is stated in the file rather than assumed: whether a running session actually recovers through the third rule is a `--live` observation, because QML cannot be executed here (QuickShell's plugins are static linktargets, so no runner can import `Quickshell.Io`). The gate proves the write accessor exists, that the reconnect is event-driven, and that the frames on the wire are the documented ones.

## The state singleton (T010)

`state/Ui.qml` is the record that a card was asked for, and the `UI state` row owns it. It is deliberately the smallest object in the shell, and the row is what keeps it that way:

| Rule | Shape in the file | What the alternative would cost |
| --- | --- | --- |
| one asker | exactly one `Ui.showOsd(` call site across the hand-written QML, and it is in `osd/Osd.qml` | a second caller means a second widget decides flash policy, and the record stops being one record |
| no dead state | every declared property is read outside the file and every declared function is called from a widget | a value only its own writer believes in is a contract with no counterparty; `osdRequestId` was deleted for exactly this reason |
| no writer but the singleton | an assignment from a widget (`Ui.osdKind = …`) is not a read | a widget that writes the state directly owns it twice, and the ordering `showOsd` exists to guarantee disappears |
| no device | no `Quickshell`, `Pipewire`, `FileView`, `Hyprland`, `Socket`, `Process` or `Timer` in the file | a bar that dims on `osdShown` would then depend on a device read it never asked for |
| resolvable | `pragma Singleton` plus `singleton Ui 0.0 Ui.qml` in `state/qmldir` | an unregistered singleton is an unresolved name at session start, which is a black screen and not a lint error |

The row is grep-and-count over repo files, so it needs no host tool and runs on CI — unlike the `OSD sources` row it sits beside in the same group, whose `qmllint` half is host-only.

## The notification guard (T011)

`notifications/Notifications.qml` is the shell's notification surface, and it is also the only place in the shell that decides something by asking an outside process. §214 sets the rule and §245 closes the row: the shell may hold `org.freedesktop.Notifications`, but only if nobody else already does — yield and log, never replace the owner.

QuickShell's `NotificationServer` takes the bus name for as long as the object exists, so the guard cannot be a flag on the server. It is a construction order:

| Rule | Shape in the file | What the alternative would cost |
| --- | --- | --- |
| ask before owning | one `Process` runs `busctl --user --no-pager call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ListNames`, by name, when the config loads | a shell that claims without asking is the second notification daemon on the session, which is the failure §214 names |
| decide from the answer | `asked` → `ownerTaken` → `mayClaim`, in that order in the file, and the row checks the order | a guard that asks and never reads the reply defers nothing; the three states also keep "no answer" from meaning "free" |
| whole tokens | a name counts as owned only as the quoted token `"$iface"`; no `indexOf`/`includes`/`startsWith` on the reply | `org.freedesktop.Notifications.Echo` would make the shell stand down in front of a server that is not there, and a bare equality never matches a real reply |
| construction is the claim | `NotificationServer` appears once, inside a `Component` whose `Loader` is `active: root.mayClaim` | an object declared as a child of the window would have taken the name at config load, whatever the bus answered |
| one name | `iface` is written once and the same string is recorded in `docs/tasks/T011-notifications.md` | two literals is two chances to disagree with the D-Bus spec, and §245 grades the name by grepping it |
| no re-ask | the ask runs once per load: no `repeat: true`, and the file's one `Timer` — the card deadline below — starts no process and re-asks nothing | §5 bans a periodic wake-up in QML, and a name that changes hands mid-session is a reload's business |
| the deadline is the shell's job | per card: `deadline` resolves `expireTimeout` (`< 0` → 5000, `0` → sticky, `resident` → none), one `Timer { repeat: false }` calls `expire()` | QuickShell 0.3.2 delivers the timeout and closes nothing itself (its `Notification` type has `expire()` but no scheduler), so a card asked to die in 3 s stayed up for 12 s — measured on the shipped tree before this row |

**The one named exception to the subprocess ban.** `OSD sources` forbids `Process {` in hand-written QML, because a spawn in the shell is a key route through a widget plus a process per event. Reading a D-Bus reply from QML has no other shape in QuickShell 0.3.2, so the ban now skips exactly one path by name (`notifications/Notifications.qml`) and `--break "OSD sources"` plants a `Process` in `bar/Bar.qml` to prove the exception is one file wide rather than a category. The exception is not a licence for the file to spawn freely: `notification claim` grades that single ask token by token and fails if it grows an ownership argument.

The daemon is not involved. Notification state stays out of `docs/ipc-protocol.md`, so `core/` gains no dependency and no frame; if a later row wants the daemon to own the name instead, that is a new ADR, not a change here.

`dbus-daemon` and `busctl` are not in §200's optional-tool list, which means a host (or a CI image) without them reads as `FAIL`, naming the two binaries — the row deliberately does not `SKIP` silently, and moving them into the optional list is an owner decision.

## Module ownership (§2)

| Module | Domain |
| --- | --- |
| `bus` · `dispatch` · `protocol` · `server` | the IPC domain: frames, routing, serving |
| `sources` · `telemetry` | daemon-side event sources and the `/proc` sampler (ADR 0003, ADR 0005) |
| `render` · `theme` | the theme generator: schema validation and emission |
| `env` | XDG and path resolution — a socket path is resolved here, never concatenated at a call site |

Two safeguards ride along:

- **Crate name.** The package is `cattinum`, the lib target is `cattinum_core`, the bin target is `cattinum-core`; all three are declared explicitly, because omitting `[lib]`/`[[bin]]` yields a binary named `cattinum`, and a lib named `core` would shadow the built-in `::core` (§2). The bin is never placed on `$PATH` (ADR 0006).
- **Dependency surface.** Five declared crates, each with a rule it is paid for: `serde` + `serde_json` + `toml` for the generator and the frames, `libc` for the one `poll()` call, `signal-hook` for SIGTERM/SIGINT (`std` has neither a readiness query nor a signal API — ADR 0007). `serde_json` is `default-features = false, features = ["std"]` and `signal-hook` is `default-features = false`, so a later feature cannot quietly widen them; `cargo tree -e features` is the proof. The narrowing has a limit worth stating: `signal-hook` still brings `signal-hook-registry` and `errno`, and the measured normal-dependency closure is 24 crates besides the package itself (`cargo tree -e normal`, counted 2027-01-02), most of it `toml` and the `serde` derive machinery. `unsafe_code = "deny"` with exactly one allow site is the gate's count. `rust-version = "1.85"` is a floor, not a target — this host builds on `rustc 1.101.0` (§2, measured).

## Install location (§7)

Nothing is installed. Cutover is an explicit owner-run `scripts/bootstrap.sh --apply` (T012) whose preflight labels every destination `CREATE`, `OK` or `CONFLICT` before a single write, and refuses the whole batch on any conflict: no partial symlink set, no silent backup. `scripts/rollback.sh` undoes manifest entries only, and is not `git checkout main -- paths`, which leaves new files on disk.

| Repo source | Destination | Decided |
| --- | --- | --- |
| `hypr/` | `$XDG_CONFIG_HOME/hypr` | yes — and it is the real collision with the session in daily use |
| `quickshell/` · `terminal/ghostty/` · `terminal/starship.toml` · `terminal/fastfetch/` | — | **chưa chốt / chờ owner** |
| `theme/catppuccin-mocha.toml` · `docs/**` | stay in the repo | yes, never symlinked |

The table is measured input, not prose: the `bootstrap` gate row parses it for rows whose destination is an XDG path and whose decision is `yes`, and requires the plan in `scripts/bootstrap.sh` to carry exactly those pairs, in both directions. Settling a destination therefore means adding the `PLAN` line and the table row in the same PR — one without the other is a `FAIL`.

`scripts/bootstrap.sh` records each pair it installs in `$XDG_STATE_HOME/cattinum/bootstrap-manifest.tsv`: a header comment line plus one tab-separated `state`, `source`, `destination` row per pair, no timestamp, so two applies of the same plan are byte-identical. The state is provenance, not health — `linked` means this repo created the link and `rollback.sh` may remove it, `adopted` means the link was already correct when this repo first looked and the undo leaves it alone. A hand-removed link recorded as `adopted` from an earlier run is re-earned as `linked` by the next apply.

After adoption the write mode changes and is re-declared: from that row on, `theme render` and `toggle-profile.sh` are editing a live session, every command that writes outside the repo and `$XDG_STATE_HOME/cattinum/` is owner-run, and `bootstrap.sh --status` is printed first (§7).

## Aesthetic spec (§7)

Catppuccin Mocha, two profiles, and the layout rhythm of the reference rice [ooNyxoo/umbriel-dots](https://github.com/ooNyxoo/umbriel-dots) — looked at, never copied. That repo is GPL-3.0-derived and this one is All Rights Reserved, so the ban is on terms, not taste: no shader, no animated wallpaper, no display font, no ported code, no `matugen`, with one credit line in `README.md`. Visually the target is the reference minus its ornament, re-expressed in the palette, and fonts are constrained by what the machine already has Vietnamese coverage for (the `fonts-vietnamese` row).

`qmllint` and `theme check` are the only automatic judges of appearance. Looking like the mood board is **Manual AC**: it is not a `DONE` signal for any row, and no gate output claims it.

## Verification

One command, one verdict: `bash tools/verify.sh` (`--live` adds on-session probes, `--break <row>` plants a fault in `tools/out/` and requires that row to print `FAIL`). Which house law is enforced by which row, from which task, is the law index in `README.md`; the skip semantics and the closed list of legitimate `SKIP` reasons are in §5 and in `docs/isolation-and-testing.md`. This document does not restate them, and where it disagrees with those files they are correct.

## ADRs

- [0001](adr/0001-desktop-shell-foundation.md) — desktop shell foundation: four processes, `std`-only daemon.
- [0002](adr/0002-hyprland-lua-config.md) — Hyprland configuration is a Lua tree, not one `.conf`.
- [0003](adr/0003-dbus-reads-live-in-the-shell.md) — desktop-bus reads live in the shell; what `sources.rs` may contain.
- [0004](adr/0004-licence-all-rights-reserved.md) — licence.
- 0005 — metrics sampler inside the daemon (lands with T016).
- [0006](adr/0006-session-entry-generated-one-privileged-write.md) — session entry generated into `$HOME`, one privileged write stays the owner's.
