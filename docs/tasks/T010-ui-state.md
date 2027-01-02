# T010 — The state singleton: one asker, no dead state, no device behind it

## Delivered

- `quickshell/state/Ui.qml` (31 → 27 lines) — `osdRequestId` and its bump are **deleted**. It was declared, incremented on every request, and read by nothing in the repo; the comment justified it as ordering for "a reader that wants the newest request", and no such reader exists. The four properties that remain each have a real consumer.
- `tools/verify.sh` (+~120) — a new row `UI state`, owner `T010`, registered inside the existing group `OSD sources` (§5's group list is closed, so a row cannot mint a group). Helpers `ui_state_props`, `ui_state_fns`, `ui_state_reads`, `ui_state_writes`, `check_ui_state_impl`, plus a seven-plant `--break "UI state"` case.
- The owner's ruling, applied: the **caller count moved out of `OSD sources`** into this row, because AGENTS.md keys a gate step to the row that owns the artifact and `state/Ui.qml` is T010's. `OSD sources` keeps the watched sources, the priming order, the subprocess/timer/colour laws; its PASS literal was reworded from `the single Ui.showOsd call site` to `the card call site in Osd.qml`, and `docs/architecture.md` says which row owns which half.
- What the row grades, in one line each: one `Ui.showOsd(` call site across the hand-written QML; every declared property read outside the file; every declared function called by a widget; no assignment to singleton state from a widget; no `Quickshell`/`Pipewire`/`FileView`/`Hyprland`/`Socket`/`Process`/`Timer` in the file; `pragma Singleton` and `singleton Ui` actually registered.
- `docs/architecture.md` — a "The state singleton (T010)" section with the five rules and why each alternative costs something; `docs/isolation-and-testing.md` — the new break sandbox.

## The trap this row is judged on

§244 closes when the gate "đếm `PASS` với đúng **một** caller `Ui.showOsd`". A row that only counts that call would be green while the singleton quietly grew a device read (the bar would then depend on Pipewire through an object that claims to hold only a request), or while a property nobody reads stayed declared as if it were API. So the row counts the caller **and** grades the file as a published surface: everything it declares is consumed, everything it is consumed by goes through its functions, and it reaches nothing itself.

## Measured while writing

1. **`osdRequestId` was the dead state this row exists to catch.** Declared at `Ui.qml:18`, bumped at `:24`, and `grep -rn 'Ui\.osdRequestId\|osdRequestId'` finds no reader in `quickshell/`, `hypr/` or `scripts/`. Deleting it is the same call the owner endorsed for the inert `deny_unknown_fields` — a guard or a field that nothing depends on is not protection, it is surface.
2. **The extractor returned `osdShown:`, not `osdShown`.** Awk's default field split leaves the initializer's colon attached to the name, so the reader grep searched for the colon-suffixed name followed by a word boundary and matched nothing — every declared property was reported dead, on the real tree and on every plant. The row was red before it had a single plant, and the four names in the message (`osdDetail: osdFraction: osdKind: osdShown:`) were the fingerprint of the missing `sub(/:.*/, "", name)`.
3. **A green-looking `--break` is not a proven row.** Before the fix, all seven plants printed FAIL — for the dead-state reason, not for their own reason. Each plant therefore now carries an expected guard string, and a fault that reddens the row for any other reason is reported as `the guard named X never fired` and counted as a miss. Six of the seven plants had been passing for the wrong reason; the case is only honest after that assertion.
4. **`==` is a read and `=` is not.** The write pattern is `Ui\.<name>[[:space:]]*[-+*/%!&|^]?=[^=]`, and the `[^=]` is the whole point: `visible: Ui.osdShown == true` must not be classified as a widget taking ownership of the state. The earlier draft excluded `==` too, which would have turned a comparison into a write and made `write-only` fire for the wrong reason on a future edit.
5. **A `landed` proof built from a two-line string is an OR.** `grep -qF 'A\n        B'` treats an embedded newline as a pattern separator, so the "second caller" plant was proven by a line the shipped file already contained. Provenance there is now a count (`= 2`), and the remaining plants match one literal line.
6. **The row lives in a group it did not create.** §200 lists nine check groups as a closed list, and the AC's caller clause is written under `OSD sources` in §211, so the row is registered as `OSD sources / UI state` rather than as a tenth group. §6's row-name→group citation line is owner-facing prose in a file agents never edit, so the move is recorded here and in `docs/architecture.md` instead.
7. **The plant that makes a property write-only needs two edits, not one.** Removing `text: Ui.osdKind` alone leaves the property dead (caught by the dead-state rule), and adding `Ui.osdKind = "orphan"` alone leaves it read. The `write-only` plant does both and asserts the reader is gone, so the failure it proves is specifically the read/write distinction.
8. **The device ban scans code, not prose.** The file's own header comment says *"without reading a device"*, and a future comment naming `Timer` or `Pipewire` to explain the rule would otherwise fail the row that enforces it — so `sed 's://.*::'` strips line comments before the token list is applied. The word in a comment stays legal; the token in code is not.
9. **The hygiene scanner caught this task doc, not the code.** `no-machine-paths` looks for a drive-letter shape as *one letter followed by a colon and a backslash*, and writing a QML grep pattern in the evidence text (`…Shown:` + a word-boundary escape) produces exactly that bigram. The scanner cannot tell a Windows path from a regex, and it should not have to, so the sentence was rewritten to describe the pattern instead of quoting it — recorded here because the same trap is waiting for anyone who documents a grep in a tracked file.

## Evidence

Full gate on this branch: `GATE: PASS (27 pass, 6 skip)` — one row added, and `OSD sources` still green after its clause moved out. The two rows' own lines:

```
PASS | OSD sources | UI state | ui state: 1 Ui.showOsd caller in quickshell/osd/Osd.qml, 4 properties and 2 functions all used outside the file, singleton Ui registered, no device read and no Timer/Process/Socket in quickshell/state/Ui.qml
PASS | OSD sources | OSD sources | osd sources: 7 QML files clean under qmllint, Pipewire sink+source and both backlight attributes watched, baseline guard before the card call site in Osd.qml, no shell subprocess, no repeating timer, no inline colour
```

`--break "UI state"` — seven plants on a fresh copy of `quickshell/` under `tools/out/break/ui-root/`, each naming the guard it is there to trip:

```
FAIL | OSD sources | UI state | second-caller -> 2 Ui.showOsd call sites, expected exactly 1 ; dead-property -> 1 declared property/properties read nowhere outside quickshell/state/Ui.qml: osdOrphan ; write-only -> Ui.osdKind is written by a widget but never read outside quickshell/state/Ui.qml ; device-import -> the state singleton reaches the shell or a device: import Quickshell ; owns-timer -> the state singleton reaches the shell or a device: Timer ; not-singleton -> quickshell/state/Ui.qml has no 'pragma Singleton', so every reader would get its own copy ; unregistered -> quickshell/state/qmldir does not register Ui as a singleton
GATE: FAIL (1 check(s) failed, 26 pass, 6 skip)
```

`--break "OSD sources"` after the move — three plants, still each naming its own assertion, and the caller count is no longer this row's business:

```
FAIL | OSD sources | OSD sources | bad-member -> Warning: …/tools/out/break/qml-root/quickshell/shell.qml:27:21: Member "osdVisivle" not found on type "Ui" [missing-property] ; no-prime -> the baseline guard does not precede the card call site in Osd.qml ; hex-colour -> 1 inline hex colour(s) outside the generated palette
```

**CI is not this machine**: `UI state` is grep-and-count over repo files — no `qmllint`, no daemon, no session — so it runs for real on CI, which is where its coverage actually lands. Measured on this PR's own `verify` job, which logs the row's PASS line verbatim and ends `GATE: PASS (23 pass, 10 skip)` against this host's `27 pass, 6 skip`; the four-row delta is the tooling-only set (`hyprland-verify-config`, `terminal trio`, `fonts-vietnamese`, and `OSD sources`' qmllint half) that §217 requires to print `SKIP` rather than `FAIL`.

## Yellow-light choices

- The row counts text, it does not run QML (impossible here — QuickShell's plugins are static linktargets, see T009). A property reached through a string expression (`Ui["osdKind"]`) would read as dead; the alternative is a JS reimplementation of the client, which T009 already rejected.
- `hideOsd` has one caller (the card's own one-shot `Timer`) and the row requires *at least* one, not exactly one: hiding a card from more than one place is legitimate, asking for one is not.
- The device ban is a token list, so `Qt.openUrlExternally` is refused as a shell-out and a future `SystemClock`-style member is not. It is a floor, not a proof of purity.

## Open, left open

- Whether the bar should reflow on `osdShown` (T008's `PanelWindow` does via `shell.qml:27`) beyond visibility is a design question §6 leaves to the widget rows; this row only guarantees the state to read.
- `docs/ipc-protocol.md` is untouched: the singleton holds no frame, and nothing here widens the IPC contract.
- A second state singleton (T011's notifications may want one) would need its own row name in the same group, not a relaxed count here.

## For the owner

Three rulings, as chosen: the row grades caller + dead state + no-device; `osdRequestId` is deleted rather than given a consumer; the caller clause moved from `OSD sources` to `UI state`. Merge is squash; `T010` flips to `DONE` only on `main` after the merge.

## Rollback

Revert the commit(s) on this branch: `quickshell/state/Ui.qml` regains `osdRequestId` and its bump, and `tools/verify.sh` loses the `ui_state_*` helpers, the `UI state` registration and its break case, while `OSD sources` regains the caller count and its old PASS literal. `docs/architecture.md` drops "The state singleton (T010)" and restores the `OSD sources` wording; `docs/isolation-and-testing.md` drops the `ui-root` bullet; `docs/tasks/T010-ui-state.md` is deleted. No generated file and nothing outside the repo changes.
