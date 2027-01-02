# T011 — The notification surface and the guard that decides whether it may own the bus name

> **Status: `DONE` on `main`, with a regression fixed separately.** The row merged, but the shipped tree never showed a card: a `WlrLayershell.namespace` on the OSD's `FloatingWindow` aborted the config cascade before this surface existed, and the stack was never given an implicit size. Both are fixed on `fix/t011-osd-namespace-and-card-size` (**PR #12**), which also corrects the falsified measurements in this file — see *Regression* at the bottom. `docs/TASKS.md` is unchanged.

## Delivered

- `quickshell/notifications/Notifications.qml` (190 lines) + `quickshell/notifications/qmldir` — a `PanelWindow` on the top-right that hosts nothing until a notification arrives, and the one guard §214 asks for: **before the server object exists**, the file asks the session bus `org.freedesktop.DBus.ListNames` and only if `org.freedesktop.Notifications` is not in the answer does it let the server be constructed. If the name already has an owner, the shell yields, logs, and leaves the other server alone — no replace-owner, no second notification daemon on the session.
- The interface name in one literal, `Notifications.qml:38`: `readonly property string iface: "org.freedesktop.Notifications"`. The ask, the decision and the log line all read that property; §245 requires the name to be greppable in the file and recorded here.
- `quickshell/shell.qml` — one `Notifications {}` mount, next to the bar and the OSD. The surface owns its own window, so the shell stays a list of surfaces rather than a place that reasons about a bus answer.
- `tools/verify.sh` (+~200) — a new row `notification claim` in the existing group `Autostart parity` (§5's group list is closed, and §200 puts this AC there), plus the `nc_*` helpers, a fourteen-plant `--break "notification claim"` case, and the `Process {}` ban in `OSD sources` scoped to a named exception (see below).
- The interface, as §214 and §245 name it: **`org.freedesktop.Notifications`**, claimed by QuickShell's `NotificationServer` object rather than by a Rust process. The owner's ruling: the server lives in QML, so `docs/ipc-protocol.md` and `core/` do not change and no dependency is added.

## The trap this row is judged on

§245 closes when `notification claim` prints `PASS` and the interface name is greppable and written in the task doc. A row that only greps for the name would be green while the shell stamped on another desktop's notification daemon — which is the failure §214 names ("name đã có chủ thì nhường + log, không replace-owner") — and green while the guard asked a question it never read the answer to. So the row grades the *order* (ask → read the answer → only then permit the construction), the *shape* of the answer (a whole quoted token, not a substring), the *narrowness* of the ask (a read of `ListNames`, with no name-ownership argument in it and no `RequestName` anywhere in the file), and it runs the ask against a session bus of its own.

## Measured while writing

1. **`Quickshell.Services.Notifications.NotificationServer` owns the name for as long as the object lives.** There is no `claim()` to call and no "already owned" error to catch, so deferral has to be a *construction* order: the object goes under a `Component` that a `Loader` opens only when the guard has answered (`Notifications.qml:88-109`). `keepOnReload: false` is part of the same fact — a reload that kept the old server would hold the name twice.
2. **QuickShell gives QML no way to read a D-Bus reply.** So the guard needs one subprocess, which is the exact thing `OSD sources` bans. Rather than delete the law or move it, the ban is now scoped through a list that skips one path by name (`*/notifications/Notifications.qml`), the reason is written in the row's comment, and `--break "OSD sources"` gained a `spawn-outside-exempt` plant that puts a `Process` in `bar/Bar.qml` and must name the spawn guard. The exception is one file wide, and the plant is what proves it is not a category.
3. **`dbus-run-session` writes its socket into the system temporary directory** and ignores `TMPDIR`. That would both break the isolation contract and trip `no-machine-paths` on the row's own source, so the row manages the bus directly: `dbus-daemon --session --address=unix:path=$OUT/notification-claim/bus --fork --print-pid`, everything inside `tools/out/`, `env -i` with only `PATH`, `HOME`, `XDG_RUNTIME_DIR` and `DBUS_SESSION_BUS_ADDRESS` set.
4. **No dependency-free way to hold a name exists on this host** — measured, and it is the reason the sandbox is split in two. `busctl call … RequestName` answers `u 1` (primary owner) and releases as it exits; `gdbus call` and `dbus-send` do the same; `busctl --user interface` is not a subcommand in this version; a `.service` file with `Exec=` only activates on demand, so `NameHasOwner` stays false until someone asks. Owner's ruling: **real bus for the half a real bus can answer, a stub `busctl` first on `PATH` for the half it cannot** — the same idiom T007 uses for a missing binary, and deterministic on CI without adding a package.
5. **The real half proves three things the stub cannot.** On the private bus, the file's own argv answers with `org.freedesktop.DBus` present as a *quoted token* (positive control: the shape the guard tests for is the shape a real reply has), `org.freedesktop.Notifications` absent, and `RequestName` for it returning `u 1` — so the path the guard opens really is a legal claim. Then the same argv again, after the requester exited: the name is absent again, which is the release-on-exit behaviour stated in point 4, measured rather than asserted.
6. **The taken half is built from the real reply, not from a typed string.** The stub prints the captured `ListNames` answer with the interface token appended, and it logs its own argv first, so the row proves the ask that reached the bus is the argv extracted from the file (T007's `/proc/cmdline` argument, in bus form). A decoy reply carries `org.freedesktop.Notifications.Echo` instead: the whole-token rule must ignore it, which is what a substring match would get wrong.
7. **`--break`'s `wrong-bus-target` plant is the one that grades the sandbox rather than the source.** It changes the *call interface* to `org.freedesktop.DBus.Unknown`, leaving every source law green — so if the row still printed PASS, the live half would be a formality. It fails, because a real bus refuses a method it does not have and the ask comes back empty.
8. **The linter caught a member that does not exist.** `probe.stdout.text` fails as *Member "text" not found on type "DataStreamParser"*: `Process.stdout` is declared with the base parser type, so the collector needs its own id (`Notifications.qml:121-124`) and the read goes through that. Same class of bug `QML parameters` exists to catch, found in the file that row does not grade.
9. **`UntypedObjectModel` is opaque in this module's type info.** `server.trackedNotifications.values` and `.count` both fail lint even though the `.qmltypes` XML declares them, so the model is used only as a `model:` and never through its members; the visible window count comes from the `notification`/`closed` signals instead (`Notifications.qml:75-81`).
10. **`ComponentBehavior: Bound` plus an implicit `modelData` is an unqualified access.** The delegate takes `required property var modelData` and refers to `card.modelData`, matching `bar/Bar.qml`. `var` rather than `Notification` on purpose — see yellow-light 1.

## Evidence

The two answers the private bus actually gave, in the shape the guard reads (one `as` reply, then the claim result):

```
as 2 "org.freedesktop.DBus" ":1.0"
u 1
```

`org.freedesktop.DBus` is the positive control — a name the bus genuinely owns, arriving as one quoted token — and `org.freedesktop.Notifications` is absent from the same reply, which is the free case. `u 1` is `DBUS_NAME_REQUEST_PRIMARY_OWNER`.

Full gate on this branch: `GATE: PASS (28 pass, 5 skip)` — one row added, and `OSD sources` still green with the subprocess law now scoped to its exception. The two rows' own lines:

```
PASS | OSD sources | OSD sources | osd sources: 8 QML files clean under qmllint, Pipewire sink+source and both backlight attributes watched, baseline guard before the card call site in Osd.qml, no shell subprocess outside the one named exception, no repeating timer, no inline colour
PASS | Autostart parity | notification claim | notification claim: org.freedesktop.Notifications named once in quickshell/notifications/Notifications.qml and recorded in docs/tasks/T011-notifications.md; the ask is a busctl ListNames on org.freedesktop.DBus by name with no ownership argument and no RequestName in the file; a private session bus owned by this row answered that argv with an owned token and without the interface, and RequestName returned primary owner; through a stub busctl the same argv returned the real reply shape with the name held, which the token rule reports as taken and ignores as org.freedesktop.Notifications.Echo; the server is constructed once inside a deferred Component, the loader opens it only after the ask answered, the yield logs and returns before the claim, and no bus process is left
```

`--break "notification claim"` — fourteen plants on a fresh copy of the guard file and its task doc under `tools/out/break/notification-root/`, each naming the guard it is there to trip (no `never fired` line in the run):

```
FAIL | Autostart parity | notification claim | no-file -> quickshell/notifications/Notifications.qml is missing while T011 is open ; no-iface -> quickshell/notifications/Notifications.qml declares no 'iface' string literal, so §245's greppable interface name is not there to grep ; dup-iface -> org.freedesktop.Notifications is written as a literal 2 times, expected 1: the ask, the decision and the log must read one name ; no-doc -> docs/tasks/T011-notifications.md is missing, so the interface the shell claims is recorded nowhere ; abs-path-ask -> the bus ask names a path (/usr/bin/busctl) instead of a binary the session resolves ; wrong-verb -> the ask does not carry ListNames, so it is not the question §214 names ; claim-in-ask -> the ask also carries a name-ownership argument: RequestName ; claim-before-answer -> quickshell/notifications/Notifications.qml permits the claim before it records that the ask answered, so a name that is taken would still be claimed ; ungated-loader -> the server's loader is not gated on the flag the ask sets, so the guard decides nothing at runtime ; no-component -> NotificationServer is constructed outside the deferred Component, so it is built at config load whatever the bus answers ; timer-ask -> quickshell/notifications/Notifications.qml re-asks on a repeating timer ; substring-match -> the guard matches the reply by substring: indexOf( ; bare-equality -> the guard does not compare a reply token against the interface name wrapped in the quote characters busctl prints ; wrong-bus-target -> the private bus gave no answer to the ask the file runs (Call failed: org.freedesktop.DBus does not understand message ListNames )
GATE: FAIL (1 check(s) failed, 27 pass, 5 skip)
```

`--break "OSD sources"` after the subprocess law was scoped — four plants, the new one proving the exception is one path wide:

```
FAIL | OSD sources | OSD sources | bad-member -> Warning: …/tools/out/break/qml-root/quickshell/shell.qml:39:21: Member "osdVisivle" not found on type "Ui" [missing-property] ; no-prime -> the baseline guard does not precede the card call site in Osd.qml ; hex-colour -> 1 inline hex colour(s) outside the generated palette ; spawn-outside-exempt -> the shell spawns a process in 1 file(s)
```

**CI is not this machine**, and this row is the first to need a tool outside §200's optional list. Measured on this PR's own `verify` job: `dbus-daemon` and `busctl` are present on the runner, and the row ran for real there —

```
PASS | Autostart parity | notification claim | notification claim: org.freedesktop.Notifications named once in …
GATE: PASS (24 pass, 9 skip)
```

against this host's `28 pass, 5 skip`. The four-row delta is the same tooling-only set §217 requires to print `SKIP` rather than `FAIL` (`hyprland-verify-config`, `terminal trio`, `fonts-vietnamese`, and `OSD sources`' `qmllint` half), so no row is lost between the two machines and no runner needed a package installed. Had the two D-Bus binaries been absent the row would have printed `FAIL` naming them — §200's optional list has no row for them, and adding one is an owner decision rather than something this row may do to itself.

## After merge: the surface was 100x100 and floating (2027-01-02)

The owner's third live run reached the render and the shell's surfaces were wrong on screen: `hyprctl layers` listed this row's `PanelWindow` (and the bar's) as `910 570 100 100` on a 1920x1200 output — centred, not top-right, and a fixed small box.

Two causes, both in the window declaration rather than in the guard:

1. **`anchors: ["top", "right"]` anchors nothing.** QuickShell's `anchors` is the value type `Anchors` with four `bool` members (`quickshell-window.qmltypes:17-20`); assigning a JS array to it is accepted, silently does nothing, and an unanchored wlr layer surface is centred by the compositor. The list form is what both windows in this repo used.
2. **No `implicitWidth`/`implicitHeight`, so the Qt default stands**: a QuickShell window sizes from its implicit size, and left unset that is 100x100. `width`/`height` on a window are worse than useless — QuickShell 0.3.2 logs a deprecation and ignores them.

**Neither is something `qmllint` can report.** The value-type-vs-list assignment produces no diagnostic against the installed type info, and a clause that was never written has no location to point at. Every other row that reads this file grades bindings, members, clause placement or the guard's order — none of them looks at what geometry the surface is handed. So the fix is bundled into this PR by owner ruling and the class is closed by a new static gate step.

The window now reads `anchors.top: true` / `anchors.right: true` with `implicitWidth: stack.implicitWidth` and `implicitHeight: stack.implicitHeight`, so a stack of cards sizes the surface instead of being clipped by it; `exclusiveZone: 0` keeps a card from pushing any window, and `visible: root.live > 0` keeps an empty bus from leaving an invisible top-right surface that would eat clicks. The gap below the bar is `topPadding` on the stack rather than the window's `margins.top`, because `Margins` is exported `isTypeOpaque: true` — a `margins.top` binding reads as `[missing-property]` under the very lint this row depends on, and an invisible clause cannot be graded. `WlrLayershell.namespace: "cattinum-notifications"` is added so the next `hyprctl layers` read names its owner.

The gate law is T008's new static row **`window geometry`** (full write-up, plants and verdicts in `docs/tasks/T008-bar-and-osd.md`); it needs no binary, so nothing joined `REQUIRED_BINS`, and it runs for real on CI. Its `no-implicit-size` and `deprecated-size` plants edit `shell.qml`, so this row's own window is covered by the same law that grades the bar's.

## Yellow-light choices

1. **The delegate's model role is `var`, not `Notification`.** A `required property` whose type does not materialise aborts the whole config load, which on a live session is a black screen rather than one missing card. QML cannot be executed on this host (T009: QuickShell's plugins are static linktargets, `qs` has no `--check-only`), so the failure mode is unmeasurable here and the conservative binding is the one that can only lose a card.
2. **The ask runs once, at config load.** §5 bans a periodic wake-up in QML and `--break`'s `timer-ask` plant enforces that here; a name that changes hands mid-session is a `qs -c` reload's business. That also means the guard's answer is only as current as the last load — stated, not hidden.
3. **The row cannot run the QML.** What the live half measures is the ask the file declares and the reply shapes a real bus produces; the whole-token rule is graded against the file by two source laws (no substring operation, and a comparison against the name wrapped in the quote characters busctl prints) and mirrored by `nc_holds`, which the plants `substring-match` and `bare-equality` keep from drifting. Whether a live session shows the cards is a `--live` observation on the owner's machine, listed below.
4. **`console.warn` is the log**, because QuickShell 0.3.2's type info has no `Quickshell.log`; it is a one-line record of the yield, which is what §214 asks to be left behind. **Where it actually lands, measured 2027-01-02:** QML `console.*` goes to QuickShell's own per-instance log `/run/user/1000/quickshell/by-id/<id>/log.log` (plain text) and to the structured `log.qslog` beside it, which GNU grep reports as binary unless read with `-a` or `strings`. A capture of the process's stderr — the `shell.log` an isolated probe redirects — does **not** contain it, so "the log has no `already has an owner` line" read off stderr is not evidence that the yield branch ran; the first version of this doc drew exactly that wrong conclusion (see the regression section). QML *compile and load* failures are the other half: those do reach stderr, as `ERROR: Failed to load configuration` / `caused by @file[line:col]` / `WARN scene: @file[line:col]`.
5. **No `subscribe`, no `set_profile`, no new frame.** The row is QML and D-Bus only; `docs/ipc-protocol.md` is untouched, so the daemon still owns nothing about notifications.

## Open, left open

- The notification *cards* render summary and body only. Icons, images, actions and inline replies are §6's later UI work; `Notification.actions` exists in the type info and is unread here.
- No D-Bus *sender* check: any client on the session can post a card, which is how the freedesktop interface works. Filtering by sender would need the name-owner queue, and nothing in SPEC asks for it yet.
- The guard answers once per load, so a notification daemon started *after* this shell has both the name and no card until the next reload. Recorded rather than designed around.

## For the owner

Four rulings, as chosen: keep the full row (§349 stays); the server lives in QML rather than in the daemon; grade the claim against a real private bus with a stub `busctl` on `PATH` for the already-owned half; and scope the `Process {}` ban to a named exception instead of dropping it. Merge is squash; `T011` flips to `DONE` only on `main` after the merge.

## Rollback

Revert the commits on this branch: `quickshell/notifications/` (file + `qmldir`) and the `Notifications {}` mount and its import in `quickshell/shell.qml` go; `tools/verify.sh` loses the `nc_*` helpers, the `notification claim` registration and its break case, and the `Process {}` ban returns to scanning every hand-written file with its old PASS literal. `docs/architecture.md` drops "The notification guard (T011)", `docs/isolation-and-testing.md` drops the private-bus source row and the sandbox bullet, and this file is deleted. Nothing in `core/`, `docs/ipc-protocol.md` or any generated file changes, and no third-party package is installed by anything here.

Three things ride here that are not T011, and reverting them is a separate decision: the one-line fix in `quickshell/bar/Bar.qml` (T008's artifact, the defect that stopped the owner's first live run — removing it puts the config-load abort back), the `positioner size` row with its `QML_POSITIONER_AWK` scanner, self-test fixtures and break case in `tools/verify.sh`, and the `Palette` → `CatPalette` rename (theme singleton file, `qmldir`, 32 reads in the three widgets, two `tools/verify.sh` plant literals, and the docs) with the `singleton names` row and its break case — all keyed to T008, so they print `SKIP (T008 chưa DONE)` only if T008's registry status changes, never because of this row. The cards themselves read the palette at `Notifications.qml:153,154,168,169,170,177,178,179`, so this rename is what makes steps 1–3 observable as colour rather than as library defaults.

A fourth rides here too, also T008-keyed: the `window geometry` row (`QML_WINDOW_AWK`, its registration and its three-plant break case) and the anchors/implicit-size rewrite of both `PanelWindow`s and the `FloatingWindow` namespace. Reverting it puts `anchors: [...]` and the 100x100 default back on this surface as well, and it is the geometry the live check below now reads.

## Live check (owner's machine)

0. `qs -p quickshell/shell.qml` → the config loads with no `Failed to load configuration`. `-p` is the flag that takes a path; `-c` names a config *directory* and reports `Could not find "…" config directory in any valid config path` for this file. The first live attempt (2027-01-02) stopped one step short of this row: `@bar/Bar.qml[18:21]: Invalid property assignment: "implicitHeight" is a read-only property` aborted the whole config, so no widget mounted, notifications included. That is T008's artifact; the fix and a new `positioner size` gate step ride this PR, and `docs/tasks/T008-bar-and-osd.md` records them. **The second run got past the load and into the render**, and its log is the reason steps 1–3 have to be read again: one `Unable to assign [undefined] to QColor` / `to QString` / `to double` per colour and font clause (`Bar.qml[55:9,56:9,57:9,62:9,63:9,64:9,69:9,70:9,71:9]`, `Osd.qml[122:9,140:17,141:17,142:17,147:17,148:17,149:17]`, then `Bar.qml[41:17]` repeatedly once workspaces arrived). It was not the delegate and not `modelData` — `import QtQuick` owns the identifier `Palette`, so the theme singleton was never reached and every palette read was `undefined`; the measurements, the rename and the new `singleton names` row are in `docs/tasks/T008-bar-and-osd.md`. A card that yields correctly while colourless satisfies §214 but not the look, so steps 1–3 belong to the tree with the rename in it.
1. In a session with no other notification daemon, `notify-send "cattinum" "ok"` → a card appears top-right; the shell's stderr contains no `already has an owner` line. The session does not have to be reconfigured for this: `dbus-run-session -- bash -c 'qs -p quickshell/shell.qml & sleep 2; notify-send "cattinum" "ok"; wait'` gives the shell a private bus where the name is free, which is also how step 2 can be run again without touching whatever daemon holds the real one. **Measured 2027-01-02, then re-read 2027-01-02:** that recipe printed no `already has an owner` line. The first reading of that capture — "the guard was asked and got a reply" — was wrong: the line is absent because the guard never ran at all, and the capture was stderr, which is not where `console.warn` writes (yellow-light 4). Read from `log.log` on the fixed tree, a free bus still prints no yield line, and this time `asked`, `mayClaim` and the server object all say why. The same capture showed `quickshell.io.socket: Socket error … QLocalSocket::ConnectionRefusedError` until `cargo run --manifest-path core/Cargo.toml -- daemon` came up in another terminal, and the spam stopped there: that is `CoreClient.refresh()` reconnecting, not a bus fault, and it is the reason the shell's own bus guard stayed quiet. **Caveat, corrected 2027-01-02 (the first version of this paragraph was falsified):** the claim *does* land on a `dbus-run-session` bus, and a card does appear there — measured on the fix branch, `busctl --address=<private address> status org.freedesktop.Notifications` answered the `qs` pid itself. `busctl --user` is not a second bus: it honours `DBUS_SESSION_BUS_ADDRESS`, so inside `dbus-run-session` it talks to that session's own `dbus-daemon` (measured: `status org.freedesktop.DBus` named the private daemon's pid). What actually kept a card from appearing was two defects in the tree, not the recipe: `shell.qml` carried a `WlrLayershell.namespace` on the OSD's `FloatingWindow`, which silently aborted the config cascade before `Notifications {}` was ever created, and the delegate was never marked `tracked`, so the model stayed empty and the surface collapsed to its own padding. Both are written up under *Regression* below; with them fixed, step 1 closes the card as well as the read branch.
2. Start the same session with another daemon holding the name (GNOME/KDE session, or `busctl --user call org.freedesktop.Notifications …` while a daemon runs) → the shell logs `cattinum: org.freedesktop.Notifications already has an owner, so the shell leaves it alone` and that other daemon keeps delivering; `busctl --user status org.freedesktop.Notifications` still names the original owner. **Measured 2027-01-02:** the owner's own session, where serpentinum's `quickshell` holds the name - the shell printed the yield line and `notify-send` still reached serpentinum.
3. Click a card → it dismisses; a notification that expires on its own leaves the stack without a timer in the shell.
4. Geometry, which is what the third run was measuring when it found the 100x100 surface: with no card up, `hyprctl layers` lists **no** `cattinum-notifications` entry on any monitor (the window is not visible, so it is not mapped at all). With a card up it should list `cattinum-notifications` anchored top-right, sized to the stack rather than 100x100, while `cattinum-bar` spans the monitor width and reserves its own height; a card must not shift any window.

### Step 4 measured on the live session (2027-01-02)

Run as the operator's probe (`tools/out/live_step4*.sh`, gitignored), read-only against the compositor: a second instance was launched from the committed tree on a private session bus, measured, and torn down; the owner's own instance (`pid 716447`) was left running and untouched. Monitor `eDP-1 1920x1200`.

**The geometry half is proven, for every window the fix touches.**

| clause | measured |
| --- | --- |
| bar spans the monitor and sizes from content | `namespace: cattinum-bar, pid 785644 → xywh: 0 74 1920 34` (probe instance), `pid 716447 → xywh: 0 40 1920 34` (owner's instance) — width 1920, height 34 = the `Row`'s own implicit height, and the two bars stack without overlapping |
| no surface keeps the 100x100 default | every `hyprctl layers` read in the session, before, during and after, listed no `100 100` row for a cattinum namespace; the pre-fix capture of the same tree had two |
| a hidden OSD maps nothing | `cattinum-osd` rows: `0` while `Ui.osdShown` is false |
| an empty bus leaves no surface eating clicks | `cattinum-notifications` rows: `0` in every read with no card up, from both instances |

**The card half did not close in that run.** On the private bus the shell started on, `org.freedesktop.Notifications` never appeared in `ListNames`, and both `notify-send` and a direct `Notify` call produced no surface — `notify-send` reported `Error calling StartServiceByName for org.freedesktop.Notifications: Timeout was reached`. The surface that did eventually map was `16x50`, i.e. the stack's own padding with no card inside it.

Three claims from that read went into this file. **All three are false, and they are kept here as falsified rather than deleted,** because the first two are the reason the row's live check had to be re-measured instead of trusted:

1. ~~**The ask and the claim do not necessarily talk to the same bus.**~~ `busctl --user` resolves the systemd user bus while `NotificationServer` claims through `DBUS_SESSION_BUS_ADDRESS`, so a recipe that gives the shell its own bus splits them. **Falsified:** `busctl --user` reads `DBUS_SESSION_BUS_ADDRESS` like every other D-Bus client. Measured inside `dbus-run-session`: `busctl --user status org.freedesktop.DBus` named that session's own `dbus-daemon` pid.
2. ~~**Retargeting the ask is not sufficient on this host.**~~ With `busctl --user` shimmed onto the shell's own address the server still did not own the name. **Falsified:** the shim was never the missing piece — nothing downstream of `shell.qml:44` existed to run it (see *Regression*).
3. ~~`busctl --user status org.freedesktop.Notifications` naming `PID=1053`.~~ A mis-citation: that read was `status org.freedesktop.DBus`, whose owner is `systemd --user` (pid 1053). The notification name's owner was and is serpentinum's `quickshell`, **pid 1270**, on `/run/user/1000/bus` — unchanged across every capture in this doc.

What follows for this row: the geometry table above stands, and the card half is now closed on a private bus of its own rather than deferred to the adopted session. **No registry row was minted for it** — an agent may not do that; the fix rides its own branch off `main` and is written up next.

## Regression: the config cascade was aborted before the guard existed (2027-01-02)

Owner ruling after the re-check: `T011` stays `DONE` on `main` and its registry row is untouched; the fix goes on its own branch off `main` as its own PR — **PR #12** (`fix/t011-osd-namespace-and-card-size`), fix commit `f6c0ca8`. PR #11's description was rewritten with `gh pr edit` to drop the two falsified claims there too.

**Cause 1 — a `WlrLayershell` clause on a window that has no layer surface.** `shell.qml:44` wrote `WlrLayershell.namespace: "cattinum-osd"` inside the OSD's `FloatingWindow { }`. A `FloatingWindow` is an xdg toplevel, so there is no `zwlr_layer_surface` for the attachment to bind, and QuickShell 0.3.2 does not report that: the config cascade aborts **silently** — no `WARN scene`, no `ERROR`, `Configuration Loaded` still prints — and every object declared after that line never exists. `Notifications {}` is declared after it, so the guard, the ask, the `Loader` and the whole surface were absent; the `Process` probe never spawned, which is why `asked`, `ownerTaken` and `mayClaim` all sat at their declared `false` and no yield line was ever written. This is the same failure class `docs/SPEC.md` §263 records for a clause placed on the wrong object: the linter is silent and the loss is everything downstream. Measured by bisection on copies under `tools/out/` (configs A–I, each removing one clause): deleting only `shell.qml:44` restored the claim — `busctl --address=<private> status org.freedesktop.Notifications` → `PID=` the `qs` pid — and produced a `cattinum-notifications` layer row.

**Cause 2 — the delegate was never tracked, so the stack had nothing to size from.** QuickShell keeps a notification in `NotificationServer.trackedNotifications` only when the object is marked: `Notification.tracked` is a writable bool (`quickshell-service-notifications.qmltypes:28`), and `arrive()` never set it. Measured on an instrumented copy at the moment two notifications had arrived: `repeaterCount=0` with `model=UntypedObjectModel(0x…)`, and the window at `16x50` — that number is the stack's own `padding: 8` + `right` + `topPadding: topMargin + 8`, i.e. an empty `Column`. A `Rectangle` also has no implicit size of its own, so even a populated delegate would have contributed `0x0` to the positioner; the delegate now names `implicitWidth: 320` and `implicitHeight: body.implicitHeight + 20`, and the body `Text` wraps instead of eliding so a long message grows the card instead of losing its tail.

Both clauses are needed: `tracked` puts rows in the model, the implicit sizes make those rows measurable.

**Gate law.** The class is closed statically, in T008's existing `window geometry` row, so it runs on CI with no new binary in `REQUIRED_BINS`: `QML_WINDOW_AWK` now tracks each window block by brace depth, blanks quoted strings, `//` comments and — with a small state machine — `/* … */` blocks, and reports any `WlrLayershell.` written inside a `FloatingWindow { … }` body. `--break "window geometry"` gained a fourth plant, `layershell-on-floating`, which inserts `WlrLayershell.namespace: "probe"` into the OSD window of a fresh copy and requires the FAIL to name that guard:

```
FAIL | QML parameters + view clauses | window geometry | layershell-on-floating -> …/tools/out/break/qml-window-root/quickshell/shell.qml:43: FloatingWindow carries a WlrLayershell attachment, which has no layer-shell surface to bind and aborts the config load without an error
GATE: FAIL (1 check(s) failed, 30 pass, 5 skip)
```

Full gate on the fix branch after both fixes: `GATE: PASS (31 pass, 5 skip)`, exit `0`.

**Re-measured on a private bus (`dbus-run-session`, second instance, owner's instance `pid 716447` left untouched, monitor 1920x1200):**

| clause | measured |
| --- | --- |
| bar is a horizontal strip | `namespace: cattinum-bar, pid 904405 → xywh: 0 74 1920 34` |
| no card, no surface | `cattinum-notifications` rows: `0` before any notification |
| the guard's claim lands on the bus the shell serves | `busctl --address=<the private socket this run printed> status org.freedesktop.Notifications` → `PID=904405`, the `qs` pid |
| two cards, one short one long | `namespace: cattinum-notifications, pid 904405 → xywh: 1584 108 336 312` — width 336 ≥ the delegate's 320, height = 65 + 191 + spacing + padding, so neither card is clipped and the long body wraps rather than elides |
| no overlap with the bar | the bar reserves `74…108`; the surface starts at `y=108` and its own `topPadding` puts the first card below that |
| teardown | the row disappears with the process; `leftover probe qs: 0` |

The only line the fresh instance logged was `WARN quickshell.io.socket: Socket error … QLocalSocket::ServerNotFoundError` — `CoreClient` looking for a daemon this probe does not have — and no `WARN scene` / `ERROR` at all, which is the same log that was silent for the wrong reason before. `Connections { target: Hyprland }` at `shell.qml:62` is downstream of the removed line and therefore exists again: the objects after it (the `Notifications` mount at :55 and its `topMargin: bar.implicitHeight` binding, visible as the 42 px top padding above) all evaluated, and an instrumented copy reported `DBG osd window visible=false osdShown=false size=240x96`, so the OSD window is back and correctly unmapped. The workspace-change handler itself fires only on a real focus change and is left for the owner's live check.

**Rollback of this fix:** restore `WlrLayershell.namespace: "cattinum-osd"` inside the OSD `FloatingWindow` in `shell.qml`, drop `incoming.tracked = true` and the delegate's `implicitWidth`/`implicitHeight` in `Notifications.qml`, and remove the `layershell-on-floating` clause from `QML_WINDOW_AWK` plus its plant and `want` string from `tools/verify.sh`. Nothing in `core/`, `hypr/`, `scripts/` or any generated file is touched.

