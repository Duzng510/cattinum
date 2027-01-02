# T008 — The bar and the OSD: two widgets, four sources, one lint that had to be proven

## Delivered

- `quickshell/shell.qml` (47 lines) — the config entry: a `PanelWindow` holding `Bar`, a `FloatingWindow` following `Ui.osdShown`, and the one `Connections { target: Hyprland }` that refreshes the core client. It stays in the repo and is never installed: the row that launches the shell (T018, T021) owns the argv, and `$XDG_CONFIG_HOME` is untouched.
- `quickshell/bar/Bar.qml` (85) — workspace pills from `Hyprland.workspaces`, the telemetry cells, the daemon-alive string, a `HH:mm` clock on `SystemClock`. No file read, no process spawn.
- `quickshell/osd/Osd.qml` (176) — the device-driven card: `Pipewire.defaultAudioSink` and `defaultAudioSource`, and the kernel backlight through two `FileView`s (`max_brightness` preloaded, `actual_brightness` with `watchChanges`), with the baseline-then-flash rule from §35.
- `quickshell/services/CoreClient.qml` (78) + `quickshell/state/Ui.qml` (31) — carried in from T009/T010 on the owner's ruling that this row ships the minimum those two rows need; both are singletons with a `qmldir`, and `docs/ipc-protocol.md` remains the contract they must keep.
- `quickshell/theme/CatPalette.qml` + `theme/qmldir` — a singleton wrapping the generated `Theme`, so a delegate reaches a colour without an id from outside its component. The name is not `Palette`: measured on the owner's live session, that identifier is already exported by `import QtQuick` and shadows the singleton, which is the second section below.
- `core/src/render.rs` (+6) and `core/tests/render.rs` (+37/−4) — the generator emitted a semantic role that names its own palette entry **twice** into one `QtObject`; `quickshell/theme/Theme.qml` is regenerated with the duplicate gone. Cross-row file edit, bundled here because the lint that found it is this row's machine (the T003-fix-in-PR-#7 precedent).
- `tools/verify.sh` (+~320) — three rows registered in place of `check_unimplemented`: `OSD sources` (T008), `QML parameters` and `view clauses` (T008), each with a `--break` fixture; plus the shared `qml_lint_bin` / `qml_lint_file` / `qml_all_qml` / `qml_handwritten` / `qml_hyprland_shim` helpers and two awk scanners.
- `docs/architecture.md`, `docs/isolation-and-testing.md`, `docs/ipc-protocol.md` — the tree, the new read sources, and the consumer table corrected to what Bar actually reads.

## The trap this row is judged on

§263 names T008 as the row where two traps become real: every `delegate`/`model`/`highlight` must sit **inside a view** (a clause on a non-view aborts the whole config load and the session is a black screen — and `qmllint` is silent about it), and brightness must **prime before it flashes**. So:

- **The lint is only a machine if it is pointed at the files.** `OSD sources` greps for members that exist in the installed `.qmltypes`, so the row's whole value is the argv it hands `qmllint`. It was wrong (below, item 1) and still printed PASS.
- **A clause scanner has to own what the linter cannot see.** Measured on this host: `qmllint` reports `delegate:`/`highlight:` on a type it can resolve, and says only `UnknownThing was not found [import]` when it cannot — which is the case for QuickShell's statically linked window and list types. So `view clauses` walks braces itself, keeps `object` frames only for a capitalised identifier before `{`, treats a `:`-preceded brace as a block (so a JS object literal never becomes an owner), and refuses to report a clean tree with **zero** clauses seen, because a scanner that matches nothing is indistinguishable from a scanner that is broken.
- **Priming is graded by ordering, not by presence.** The row requires the `seen[kind] === undefined` guard to appear **before** the only `Ui.showOsd(` call site in `Osd.qml`, and requires exactly one such call site — T010's row counts it. A missing device never reaches the card, and an unchanged value never reaches it either.
- **No periodic wake-up in QML either.** §5's ban is written for shell (`no QML Timer spawning a subprocess`) and the existing `no-polling` row only greps `*.sh`, so the QML half is enforced here: `Process {` is banned outright, `repeat: true` is banned, and the only clock-shaped object in the tree is the library's `SystemClock`. Refresh is one `Connections` handler; `subscribe` stays Reserved.
- **The contract is checked in both directions.** Every `"type": "…"` the client sends must be a name `docs/ipc-protocol.md` answers today (`hello`, `snapshot`), and no Reserved name (`subscribe`, `set_profile`, …) may appear in code. The scan strips `//` comments first — the files are allowed to *say* which names are reserved and why, and they are what produced the first two "violations".
- **One colour source stays one.** No `#rrggbb` outside `theme/Theme.qml`: `CatPalette.*` or nothing.

## Measured while writing

1. **The row linted `qmllint` itself and reported clean.** The call site was `qml_lint_file "$lint" "$shim" "$types" "$f"` while the helper takes `$1 = file` and reads the binary and includes from globals — so `$1` was the ELF path and the QML file was never passed. The symptom was not a green row, it was `grep: (standard input): binary file matches` once per file: the linter was echoing bytes of a binary as if it were source. Both halves had to be fixed, and the second one is the reason `-a` is now on the pipeline: in *print* mode GNU grep treats NUL or invalid multibyte input as binary and emits only the notice, dropping the matched lines that would have followed it. Measured: `printf 'Warning: one\n\x00\nWarning: two\n' | grep Warning` prints **nothing** on stdout, while `grep -a` prints both. A silent-drop lint is a lint that says PASS when it saw a warning.
2. **A plant that reddens a row for the wrong reason proves nothing.** `no-prime` deleted three lines of the guard, which broke the syntax, and the break run reported `Unexpected token 'if' [syntax]` — the ordering assertion was never reached. The plant now rewrites the condition to a constant false: the file still lints clean, so the failure is the guard check and nothing else.
3. **A broken `sed` delimiter hid a fourth plant.** `hex-colour` used `s#…#…#` with a replacement beginning `#f5e0dc`, so sed died with `unknown option to 's'` and the case returned on `the fixture did not plant an inline colour`. The landing check caught it, which is what landing checks are for, but the row itself had not been graded for an inline hex. Delimiter is now `%`.
4. **The duplicate property was a real generator defect, found by lint and fixed with a red test first.** `[semantic] text = "text"` (theme/catppuccin-mocha.toml:50) names the same palette entry it already emits, so `qml()` wrote `readonly property color text` twice and qmllint said `Duplicated property name "text", "text" is already a property [duplicated-name]`. The existing byte-shape test had been asserting the `// <palette name>` suffix on every role line, so it enforced the duplication. `the_qml_output_declares_each_property_once` was written first and failed `left: 42, right: 41` before `render.rs` skipped a role equal to its own palette name; `cargo test --test render` is 20 passed.
5. **Two QML facts the type info had to teach, not guess.** `QtObject` has **no default property**, so `Socket`/`SplitParser` are held as typed properties (`property Socket bus: Socket { … }`) instead of declared as children; and `focusable` belongs to `PanelWindowInterface` only — on a `FloatingWindow` it is a real defect the lint reports, not a styling choice.
6. **`pragma ComponentBehavior: Bound` decided the colour plumbing.** With it, an outer `id` is invisible inside a delegate, so `height: root.implicitHeight - …` cannot work there. Threading a `Theme` instance would recreate the same problem one level up; a `Palette` singleton resolves both, and also removed the `[unqualified]` warnings.
7. **qmllint cannot certify statically linked types, so three messages are pinned as noise and one tree is patched.** `PanelWindow`/`FloatingWindow` are `linktarget`-only (no creatable type), `Quickshell.Hyprland`'s own `qmltypes` is an empty `Module {}`, and the singleton notice fires because qmllint does not read the linted file's own `qmldir` when given a path — the consumers resolve all three fine. `qml_hyprland_shim` copies the real `_Ipc`-side `.qmltypes` into a `-I` directory so Hyprland members *are* checked; the allowlist is exactly those three strings and is commented per item. `/usr/bin/qmllint` is Qt5's (`qmllint 1.0`) and silent on all of this; the row takes `/usr/lib/qt6/bin/qmllint` and accepts a `PATH` one only if `--version` says 6 or 7. Qt6's linter also always exits `0`, so the row parses `Warning:`/`Error:` lines instead of trusting a status.
8. **Bar's CPU/RAM cells are `—`.** `docs/ipc-protocol.md:63` says a snapshot carries no telemetry yet, and the same document's rule is that a field is added in the PR that produces it. Inventing `snapshot.cpu` here would be exactly the trial-and-error §6 warns about, so the placeholder is the honest state and T016 adds producer and reader together.

## Evidence

`--break "OSD sources"` — four plants, each on a fresh copy of `quickshell/` under `tools/out/break/qml-root/` (the plants edit the shipped widgets, so the copy is the restore):

```
FAIL | OSD sources | OSD sources | bad-member -> Warning: …/qml-root/quickshell/shell.qml:39:21: Member "osdVisivle" not found on type "Ui" [missing-property] ; no-prime -> the baseline guard does not precede the card call site in Osd.qml ; hex-colour -> 1 inline hex colour(s) outside the generated palette ; reserved-frame -> Reserved IPC name in code at …/qml-root/quickshell/services/CoreClient.qml:37
GATE: FAIL (1 check(s) failed, 24 pass, 7 skip)   exit 1
```

`--break "QML parameters"` and `--break "view clauses"` each plant one fault and name it:

```
FAIL | QML parameters + view clauses | QML parameters | repo QML: …/qml-param-root/quickshell/osd/Osd.qml:174: handler body reads an implicit Qt parameter
FAIL | QML parameters + view clauses | view clauses | repo QML: …/qml-clause-root/quickshell/bar/Bar.qml:26: model clause on Column, which is not a view ; …/Bar.qml:28: delegate clause on Column, which is not a view
```

The green run (exit `0`, 25 pass / 7 skip — the same 22/10 as T007 plus these three rows):

```
PASS | OSD sources | OSD sources | osd sources: 7 QML files clean under qmllint, Pipewire sink+source and both backlight attributes watched, baseline guard before the single Ui.showOsd call site, no shell subprocess, no repeating timer, no Reserved frame name, no request outside the protocol doc, no inline colour
PASS | QML parameters + view clauses | QML parameters | qml parameters: 6 hand-written QML files scanned, handler bodies only (a data declaration and a named parameter both pass the self-test)
PASS | QML parameters + view clauses | view clauses | view clauses: 7 QML files scanned, 2 delegate/model/highlight clause(s) all inside a view (self-test catches a clause on an Item and passes Repeater, ListView, a nested view and a JS object literal)
```

Each row's self-test is fixtures, not assertions about the repo: `QML parameters` writes a `data:` *declaration* (must pass — `data` is a legal default property of `Item`, and a raw regex flags every one), a handler reading `data` and one reading `mouse` (both must be caught), and a handler with a named parameter (must pass). `view clauses` writes one wrong shape (`delegate:` on an `Item`) and four right ones (`Repeater { model; delegate }`, `ListView { model; delegate; highlight }`, a clause inside a nested view, a brace-noise file). The clause count is 2 because `Bar.qml` now writes `delegate: Rectangle {` explicitly — the implicit form builds the same object tree but leaves the scanner nothing to attribute, and the row refuses a vacuous zero.

**CI is not the same machine.** The runner prints `GATE: PASS (21 pass, 11 skip)`: `OSD sources` reads `SKIP (no Qt6 qmllint on this host)`, which §217 makes legal and which means the member-existence half of this row is graded **only on a host with QuickShell installed**. The two scanner rows have no such dependency and do run there — the log shows both their PASS literals — so what CI certifies about T008 is clause placement and handler discipline, and nothing about whether the QML names real library members. The other four skips on CI are the pre-existing host-tool ones (Hyprland, the terminal trio, the Vietnamese font family).

## After merge: the first defect only a live run could show (2027-01-02)

The owner ran the shell for the first time (`qs -p quickshell/shell.qml`) and the config refused to load:

```
ERROR: Failed to load configuration
ERROR:   caused by @shell.qml[20:9]: Type Bar unavailable
ERROR:   caused by @bar/Bar.qml[18:21]: Invalid property assignment: "implicitHeight" is a read-only property
```

`Bar.qml`'s root object is a `Row`, and Qt's Positioners compute their implicit size from their children plus padding, so `implicitWidth`/`implicitHeight` are read-only on them. The row had shipped `implicitHeight: Palette.uiFontSize * 2 + padding * 2` — a hand-written copy of a number the Positioner already produces. One illegal clause aborted the component, which made `Bar` unavailable at its only call site, which aborted the whole config: exactly the black-screen class §263 names, arriving through a different property than the one the group was built for.

**qmllint is blind to it, measured.** The linter that graded this file exits `0` with no output on a minimal pure-QtQuick reproduction (`Row { padding: 6; implicitHeight: 28 + padding * 2 }`), while `/usr/lib/qt6/bin/qmlscene` on the same file prints `a_binding.qml:10:21: Invalid property assignment: "implicitHeight" is a read-only property` — the owner's message, same column arithmetic, Qt 6.12.1. So the fix cannot be "make the lint catch it"; it is a scanner of the same shape as the other two rows in this group.

**The new gate step is `positioner size`** (this row, same group, arriving in PR #11 rather than in T008's own commit, so the rollback paragraph below still describes T008 as merged). `QML_POSITIONER_AWK` keeps the object stack the way `view clauses` does — strings and comments stripped, so a comment naming the property is not a hit — and reports an `implicitWidth`/`implicitHeight` clause whose *enclosing* object is `Row`/`Column`/`Grid`/`Flow`/`Rows`/`Columns`. Layout types are deliberately absent: `RowLayout` is an `Item` there and the property is writable. The self-test is two positives (a `Row` height, a `Column` width) and three negatives (the clause on an `Item`, the clause on a child `Rectangle` inside a `Row`, the clause inside a comment), and `--break "positioner size"` restores the literal line into a copy of the tree, proves it landed, and requires the FAIL to name the guard.

**The number survives its own removal.** Measured on this host with `/usr/lib/qt6/bin/qmltestrunner` on a replica of the bar (pills at `uiFontSize * 2` = 22 px, three `Text`s at point size 11, `spacing: 12`, `padding: 6`):

```
with pill    implicitHeight = 34
no pill      implicitHeight = 31
old formula  uiFontSize*2 + padding*2 = 34
```

With workspaces present the Positioner computes the same 34 the formula claimed, so `shell.qml:28 exclusiveZone: bar.implicitHeight` is unchanged where it matters. With none yet reported the honest answer is 31 (the clock cell is the tallest child), which is 3 px shorter than a formula that cannot see whether any pill exists — the bar would have asked Hyprland for a 34 px zone while showing a shorter one.

Runs taken with the fix in the tree (`29 pass` is the same 28 that PR #10 closed with, plus this row):

```
PASS | QML parameters + view clauses | positioner size | positioner size: 8 QML files scanned, no implicit size written on a Positioner (self-test flags a Row height and a Column width, passes an Item, a child Rectangle and a comment)
GATE: PASS (29 pass, 5 skip)   exit 0

FAIL | QML parameters + view clauses | positioner size | positioner-size guard -> …/tools/out/break/qml-positioner-root/quickshell/bar/Bar.qml:18: implicitHeight assigned on Row, whose implicit size is read-only
GATE: FAIL (1 check(s) failed, 28 pass, 5 skip)   exit 1
```

The plant lands on line 18 of the copy, which is the line the owner's error named. The three neighbours were re-proven in the same tree, each still failing only its own guard: `OSD sources` → `Member "osdVisivle" not found on type "Ui"`, `QML parameters` → `Osd.qml:174: handler body reads an implicit Qt parameter`, `view clauses` → `Bar.qml:26: model clause on Column, which is not a view` — all three at `GATE: FAIL (1 check(s) failed, 28 pass, 5 skip)`.

**Boundary that stays.** QuickShell ships `linktarget` only (`/usr/lib/qt6/qml/Quickshell/` has no plugin `.so`), so no runner on this host can load `quickshell/shell.qml` and this class is proven by source scan here plus the owner's live run. Re-running `qs -p quickshell/shell.qml` after this fix is the only true judge of "the config loads"; the gate claims the property rule, not the display.

**The same run named one more thing, smaller.** `@shell.qml[26:5]: Setting `height` is deprecated. Set `implicitHeight` instead.` and its `width` twin: QuickShell 0.3.2 sizes a window from its implicit size, so the OSD's `FloatingWindow` declares `implicitWidth: 240` / `implicitHeight: 96` now. A grep over every window object in the shell finds no other window-level size — the notification window never set one. Reading that log back has the same trap as item 1 above: `log.qslog` holds bytes GNU grep calls binary, so `grep 'Bar.qml'` answers `binary file matches` and prints none of the lines that matched; `-a` is what shows them.

## After merge: the second defect only a live run could show (2027-01-02)

The owner's second run got past the load and into the render. The config mounted every surface, and the log was a burst of `Unable to assign [undefined] to QColor` / `to QString` / `to double` at one line per colour and font in the shell — while the bar showed no pill faces at all. `docs/tasks/T011-notifications.md` carries the live-check steps this defect was blocking.

**Root cause: the singleton's name was already taken.** `import QtQuick` exports a QML type named `Palette` (`QQuickPalette`, registered inside `libQt6Quick.so.6`, which is why the name appears in no installed `.qmltypes` and no grep could have found it). That ambient name wins over the singleton `theme/qmldir` declares, so in `Bar.qml`, `Osd.qml` and `Notifications.qml` the identifier `Palette` was QtQuick's object and **every** member read came back `undefined`. Measured on this host with the three shipped theme files copied into `tools/out/` and run under `env -i` with `QT_QPA_PLATFORM=offscreen`:

| probe | result |
| --- | --- |
| `typeof Palette` with **no** theme import at all | `object`, and `String(Palette)` = `QtQuick/Palette`; `Palette.text` = `undefined` |
| shipped `theme/` copy, name read bare | `text/crust/accent/surface/border/uiFont/uiFontSize/monoFontSize` all `undefined` |
| same copy, singleton renamed (`CatPalette`) | `#cdd6f4 / #11111b / Noto Sans / 11 / 11` |
| same copy, `import "theme" as Cat` → `Cat.Palette.text` | `#cdd6f4` |
| theme import moved **before** `import QtQuick` | still `QtQuick/Palette` — order does not change the winner |
| `Theme {}` instantiated directly | `#cdd6f4`, `uiFontSize = 11` |

So the generated `theme/Theme.qml` and the `pragma Singleton` + `qmldir` mechanism are both exonerated: the only defect was the name at the point of use. The blast radius is 32 reads — `Bar.qml` 14, `Osd.qml` 10, `Notifications.qml` 8 — and the shell's other two singletons are unaffected (`typeof Ui` and `typeof CoreClient` under a bare `import QtQuick` both read `undefined`, i.e. free).

**Why the silent lines are not healthy lines.** Sorting the 32 sites by assignment target reproduces the owner's log exactly, with no exception: silent are `Rectangle.color` (`Bar.qml:33`, `Osd.qml:121`, `156`, `162`) and `Rectangle.height` (`Bar.qml:34`); reporting are every `Text.color`, every `font.family` and `font.pointSize`, and the one grouped property `border.color` (`Osd.qml:122`). Two mechanisms, and only one of them is measured here. `Bar.qml:34` is quiet because `undefined * 2` is **NaN** (`typeof "number"`), which is a legal double — the pill height was broken, not fine. The rest is a difference in the engine's write path, and it does not reproduce off QuickShell: nine sites fed `undefined` in pure Qt 6.12.1 on this host printed nothing at all, whether through a binding, a literal or an imperative write. The decisive evidence is therefore not which line stayed quiet but that `Osd.qml:121` and `122` are the same object at the same instant reading the same source — if `122` received `undefined`, `121` did too. Silence at an assignment site is not a passing grade, which is why the fix is a rename and not a log filter.

**The fix is a name.** `quickshell/theme/Palette.qml` → `CatPalette.qml`, the `singleton` line follows it, and 32 reads plus two planted literals in `tools/verify.sh` (the `hex-colour` and `write-only` plants) move to `CatPalette.*`. `GENERATED_FILES` is untouched, and `theme/qmldir` keeps the house `0.0` version — measured that the same file with `singleton CatPalette 1.0` reads identically, so the choice is format consistency with the other three `qmldir`s rather than a Qt constraint.

**The new gate step is `singleton names`** (this row, same group, riding PR #11 like `positioner size` did). A scanner cannot see a name the runtime owns, so the row runs a probe: every `singleton <Name>` in `quickshell/*/qmldir` is fed to a generated `TestCase` that imports **only** `QtQuick`/`QtTest` and prints `typeof <Name>`; a declared name must read `undefined`, and `Qt` is the in-probe control that must read `object` — without it the row could pass on an empty answer. The probe is generated under `tools/out/qml-singleton/`, run under `env -i` with `QT_QPA_PLATFORM=offscreen`, and the sandbox is removed before the verdict prints. This is the first gate row that *launches* a Qt binary rather than reading its type info, so `docs/isolation-and-testing.md` carries the source row and the runner is deliberately absent from `REQUIRED_BINS`: no Qt6 runner (or one that reports QtTest 5) prints `SKIP`, and `--break "singleton names"` then says the planted fault cannot be measured.

```
PASS | QML parameters + view clauses | singleton names | singleton names: 3 qmldir singleton name(s) read as undefined under a bare QtQuick import (Qt control reads object, runner is Qt6, no repo import in the probe)
GATE: PASS (30 pass, 5 skip)   exit 0

FAIL | QML parameters + view clauses | singleton names | shadowed-singleton guard -> Palette is exported by QtQuick (typeof Palette = object), so the shell cannot use it as a singleton name
GATE: FAIL (1 check(s) failed, 29 pass, 5 skip)   exit 1
```

The plant writes `singleton Palette 0.0 Palette.qml` into a `qmldir` copy under `tools/out/break/qml-name-root/`, proves the line landed, and requires the FAIL to name `Palette` — the exact name the shipped tree used, so the plant is the incident rather than an invented case. Three neighbours were re-proven in the same tree: `OSD sources` → `hex-colour -> 1 inline hex colour(s)` (its plant edits `CatPalette.crust` now), `UI state` → `write-only -> Ui.osdKind is written by a widget but never read` (same), `notification claim` → all fourteen plants still naming their own guard; each at `GATE: FAIL (1 check(s) failed, 29 pass, 5 skip)`.

**Boundary that stays.** The row proves the name is free against this host's Qt6 table; it does not prove a colour reaches the screen. QuickShell ships `linktarget` only, so that stays the owner's live run, and the check that closes it is the render itself: pills filled, bar text in the palette colours, no `Unable to assign` burst.

**CI read.** The GitHub runner has no `qmltestrunner`, so the row prints `SKIP (no Qt6 qmltestrunner on this host)` there and `verify` passes at `GATE: PASS (25 pass, 10 skip)` against this host's `30 pass, 5 skip`. That makes `singleton names` the fifth tooling-only `SKIP` alongside the four §217 already names (`hyprland-verify-config`, `terminal trio`, `fonts-vietnamese`, `OSD sources`' `qmllint` half) — no row is lost between the machines, and the name law is certified only where Qt6 tooling is installed. This is the deliberate consequence of skipping rather than installing a package, and it is why the runner is not in `REQUIRED_BINS`.

## After merge: the third defect only a live run could show (2027-01-02)

The colours reached the screen and the bar was still wrong: three pills stacked inside a small box floating in the middle of the monitor. `hyprctl layers` for the owner's shell pid listed two surfaces at `910 570 100 100` on a 1920x1200 output — centred, not top-anchored, and 100x100.

**Root cause: `anchors` is not a list.** QuickShell exports `anchors` as the value type `Anchors` with four `bool` members (`left`/`right`/`top`/`bottom`, `quickshell-window.qmltypes:17-20`). Both windows here were written `anchors: ["top", "left", "right"]`, which assigns a JS array to a value-type property: nothing is anchored, no error is raised, and an unanchored layer surface is centred by the compositor. The same block declared no `implicitWidth`/`implicitHeight`, and a QuickShell window with no implicit size keeps the Qt default **100x100** — which is exactly the box the bar was clipped into.

**Why `qmllint` cannot catch either half.** The lint checks members against the installed type info, and it does see this tree's `PanelWindow`; but a list assigned to a value-type property is an assignment whose target type it does not model as an error, and a clause that was *never written* is not a wrong type — an absent `implicitHeight` produces no diagnostic because there is nothing to point at. Both faults are also invisible to every other row in this group: `positioner size` and `view clauses` read inner objects, `OSD sources` reads bindings, and the surfaces were constructed correctly. The only evidence was a live run plus `hyprctl layers`.

**Fix, on `feat/t011-notifications` by owner ruling (bundle, same precedent as the `render.rs` and `CatPalette` fixes):** every list became the boolean form; the bar window takes `implicitWidth: 0` with both horizontal anchors, which is the full-width strip, and `implicitHeight: bar.implicitHeight` so the bar's `Row` content (pills, telemetry cells, clock) sizes the window rather than a second constant; `exclusiveZone` follows the same value, so the strip reserves its own height instead of the default. `Bar.qml` needed no change — a `Positioner` computes `implicitHeight` from its children plus padding, and `anchors.fill: parent` on the bar reads the window's size while the window reads the bar's implicit size, which is a one-way pair, not a binding loop. `Osd.qml` was checked and is clean: its root is an `Item`, it has no window of its own, and its `anchors.*` uses are the plain QtQuick attached properties on the card. The notification window took the same conversion and additionally binds both sizes to its own `Column` (`implicitWidth/implicitHeight: stack.*`) so a stack of cards can never be clipped, keeps `exclusiveZone: 0` so a card that appears pushes no window, and keeps `visible: root.live > 0` so an empty bus leaves no invisible surface eating clicks in the top-right corner. The bar gap is `topPadding` on that stack rather than the window's `margins.top`: `Margins` is exported with `isTypeOpaque: true`, so `margins.top` reads as `[missing-property]` under the lint while `padding` is part of the stack's own implicit height. Each window now names `WlrLayershell.namespace`, so the next `hyprctl layers` read is self-describing.

**The new gate step is `window geometry`** — static on purpose, so CI runs it: an `awk` pass over every hand-written `quickshell/**/*.qml` reports (a) any `anchors:` written as a list, (b) any `PanelWindow`/`FloatingWindow` that does not declare `implicitWidth` and `implicitHeight` **at its own level**, and (c) any such window that sets `width`/`height` directly, which QuickShell 0.3.2 deprecates in favour of the implicit size. Depth tracking is what makes (b) and (c) honest: the notification card's own `height: body.implicitHeight + 20` is a legitimate child size and must not read as a window size. The row needs no new binary, so nothing joined `REQUIRED_BINS`.

```
PASS | QML parameters + view clauses | window geometry | window geometry: 8 QML file(s) and 3 window object(s), every window naming implicitWidth and implicitHeight at its own level, no anchors list, no direct window size
GATE: PASS (31 pass, 5 skip)   exit 0

FAIL | QML parameters + view clauses | window geometry | list-anchors -> …shell.qml:17: anchors written as a list, which anchors nothing (the type is four bools: anchors.top: true) ; no-implicit-size -> …shell.qml:14: PanelWindow declares no implicitHeight, so the surface keeps the 100x100 default ; deprecated-size -> …shell.qml:14: PanelWindow sets height directly; QuickShell sizes a window from its implicit size
GATE: FAIL (1 check(s) failed, 30 pass, 5 skip)   exit 1
```

Three plants, each proven to land before the row runs, none inert: the first restores the exact shipped line (`anchors: ["top", "left", "right"]`), i.e. the plant is the incident; the second deletes one clause and leaves the file valid, which is the class of fault no type check can see; the third plants the deprecated form at a window's own level to prove the depth rule bites. The five neighbours that read the same files (`OSD sources`, `UI state`, `QML parameters`, `view clauses`, `positioner size`) plus `notification claim` were re-proven in the same tree and all still name their own guard.

**Boundary that stays.** The row measures the clauses a window is given; it does not measure the geometry the compositor ends up with. That the strip is now 1920 wide, that the cards hang below the bar and that an empty notification window is really absent stays the owner's live check.

## Yellow-light choices

- **`CoreClient` keeps the whole snapshot as one `var`.** Copying fields into declared properties would invent a surface the protocol doc has not agreed to; `refresh()` stores the reply and the only reader today is `daemonAlive`.
- **`Ui.qml` is five properties and two functions.** The full notification/OSD state machine is T010's. The one thing T008 cannot do without it is hand a card request from the OSD, and the owner ruled that the minimum of both rows rides here.
- **The OSD card hides on a one-shot `Timer`.** A deadline is not a wake-up: `repeat: false`, restarted on each flash. The alternative §5 forbids is a timer that re-reads devices on a schedule.
- **The launcher's `CATTINUM_BACKLIGHT` is read from the environment, not globbed from `/sys`.** §0 note 3 ranks candidates in the launcher and exports one name; a second resolver in the widget would be a second source of truth, and the row is graded on the widget reading that variable.
- **`OSD sources` skips rather than fails without the host tools** (SPEC §217: `qmllint` and QuickShell installed type info are host-only optional). The `--break` case says so explicitly — `no Qt6 qmllint on this host: the planted fault cannot be measured` — because a break that cannot plant must not read as a passing proof.

## Open, left open

- Nothing here has ever been displayed. The row measures types, sources, clause placement and ordering in a sandbox; whether the bar looks like the rice it is modelled on is **Manual AC** (§7), and no gate line claims it.
- T009 gets an `IPC client` row for the request/reply round trip; T015 owns the keybind side of the same OSD; T016 replaces the `—` cells with real telemetry in its own PR.
- `Notifications.qml` (T011) and `ControlCentre` are untouched by owner ruling.
- `Ui.osdKind` is written and never read yet — the card labels itself from `osdDetail`.

## For the owner

- Merge, then flip T008 → `DONE`. Nothing outside the repo was written and nothing in the live session was launched: `shell.qml` is linted, never run, and `$XDG_CONFIG_HOME` was not touched.
- Two rulings are yours to confirm or undo, both recorded above: **bundling the 6-line `render.rs` duplicate-property fix** into a QML row's PR (it is the only file in this diff outside `quickshell/`, `tools/` and `docs/`), and **carrying `CoreClient.qml` + `Ui.qml` into T008** as the minimum the two widgets need, with T009/T010 extending rather than introducing them.
- Worth knowing when you read `OSD sources`: the row's power is `qmllint`'s member check against the installed type info, and item 1 above is what it looked like when that check was silently aimed at the wrong file. If you want the lint to be a hard `FAIL` instead of a `SKIP` on a host without Qt6 `qmllint`, that is a §217 change and yours to make.

## Rollback

Reverting this PR's squash commit removes: `quickshell/{shell.qml,bar/,osd/,services/,state/,theme/CatPalette.qml,theme/qmldir}`, the three rows with their helpers, scanners and break cases in `tools/verify.sh`, this doc, and the T008 lines in `docs/architecture.md` / `docs/isolation-and-testing.md` / `docs/ipc-protocol.md`. It also reverts `core/src/render.rs` and the two `render.rs` tests, which puts the duplicate `readonly property color text` back into `quickshell/theme/Theme.qml` (regenerate after checkout, or the `generated-in-sync` row reddens on the restored source). `docs/TASKS.md` returns to `T008 DOING |`, which turns the three new rows into `SKIP (T008 chưa DONE)` and the verdict back to 22 pass / 10 skip; `theme check` and `no-polling` are unaffected, and `OSD sources` never joined `REQUIRED_BINS` — it uses the `bash`/`grep`/`sed`/`awk`/`find`/`sort` set that was already declared. Nothing outside the repo is touched by any of this: every lint run reads only repo files plus `/usr/lib/qt6` type info, and writes only under `tools/out/`.
