# T011 — The notification surface and the guard that decides whether it may own the bus name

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
4. **`console.warn` is the log**, because QuickShell 0.3.2's type info has no `Quickshell.log`; it is a one-line record of the yield, which is what §214 asks to be left behind.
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
1. In a session with no other notification daemon, `notify-send "cattinum" "ok"` → a card appears top-right; the shell's stderr contains no `already has an owner` line. The session does not have to be reconfigured for this: `dbus-run-session -- bash -c 'qs -p quickshell/shell.qml & sleep 2; notify-send "cattinum" "ok"; wait'` gives the shell a private bus where the name is free, which is also how step 2 can be run again without touching whatever daemon holds the real one. **Measured 2027-01-02:** that recipe printed no `already has an owner` line, which is the correct answer on a bus where the name is free — the guard was asked and got a reply, it did not fall silent for want of a bus. The same capture showed `quickshell.io.socket: Socket error … QLocalSocket::ConnectionRefusedError` until `cargo run --manifest-path core/Cargo.toml -- daemon` came up in another terminal, and the spam stopped there: that is `CoreClient.refresh()` reconnecting, not a bus fault, and it is the reason the shell's own bus guard stayed quiet. **Caveat measured 2027-01-02:** this recipe does not produce a card on this host — the private bus it creates is not the bus `busctl --user` answers about, and the claim did not land there either — so what step 1 closes with this recipe is the guard's *read* branch (no false yield), not the card. See the step-4 section below.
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

**The card half could not be closed on this host, and the reason is measured rather than assumed.** On the private bus the shell starts on, `org.freedesktop.Notifications` never appears in `ListNames` (18 names, no Notifications token), and both `notify-send` and a direct `Notify` call against that address produce no surface — `notify-send` reports `Error calling StartServiceByName for org.freedesktop.Notifications: Timeout was reached`, which is the bus saying nobody owns the name. The shell logs no `already has an owner` line, so the guard took the claim branch and no owner came out of it. Two facts, both measured in the same session:

1. **The ask and the claim do not necessarily talk to the same bus.** `busctl --user` resolves the systemd user bus (`/run/user/1000/bus`, 74 names, `org.freedesktop.Notifications` present there, `busctl --user status` naming `PID=1053`), while `NotificationServer` claims through `DBUS_SESSION_BUS_ADDRESS`. In the session cattinum is meant to run in those two are the same bus, which is why the shipped argv is not wrong there — but every recipe that puts the shell on a bus of its own (`dbus-run-session`, i.e. step 1 and step 4 as written above) splits them, so the guard's answer describes a bus the shell will not serve.
2. **Retargeting the ask is not sufficient on this host.** With `busctl --user` rewritten by a PATH shim to the shell's own session address, the guard still reported the name free and the server still did not become its owner within the probe window. So the missing card is not only a bus-target artifact.

What follows for this row: step 1's card, step 3 and the second half of step 4 stay **open** and belong to the adopted session, where the shell runs on the user bus it asks about. The row's own yellow-light 3 already says QML cannot be executed on this host; this is that boundary showing up as a live symptom rather than a theoretical one. **No registry row was minted for it** — an agent may not do that; the two facts above are the input for the owner's decision on whether the guard should read `DBUS_SESSION_BUS_ADDRESS` (which §214's "by name" ruling would have to cover) or whether the card check simply moves to the adopted session.

Nothing in the geometry fix depends on that question: the sizes and anchors in the table above are properties of the windows as written, and they held with the bus empty.
