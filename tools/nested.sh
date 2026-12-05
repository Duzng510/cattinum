#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# Visual evidence loop. Runs a NESTED Hyprland inside the running
# session, captures the same output before and after the bar exists, and writes
# a .png + .txt pair per state into docs/evidence/.
#
#   - refuses to open a window unless CATTINUM_ALLOW_WINDOW=1
#   - bounded by CATTINUM_NESTED_SECONDS (default 25), optionally held open by
#     CATTINUM_NESTED_HOLD once the evidence has passed its assertions
#   - CATTINUM_NESTED_CLICK_WAIT=<s> adds a third state: it waits for a real pointer
#     click on a workspace pill, then grades three layers — the nested compositor's
#     workspace (L-A), the bar's own logged model transition (L-B) and whether this
#     machine's screencopy can see a confirmed change at all (L-C). Only an
#     L-C `live` verdict lets pixel assertions decide anything (the Human AC)
#   - teardown is pidfile-based: only pids this script recorded are signalled (L1)
#   - no compositor contract is taken: no gamma, no virtual sink (L3/L4)
#   - nothing is written to docs/evidence until every assertion of this run has
#     passed: captures land in a per-run directory and are published in one step
#     (a failed run must not leave a frame that reads like its
#     own result, and must not be confused with the previous run's files)
#
# The geometry decisions are not made here: they live in tools/nested-lib.sh so
# tools/nested-test.sh can run them offline against recorded JSON (P2).
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
. "$REPO/tools/nested-lib.sh"
STEM="${1:?usage: tools/nested.sh <stage>-T<nnn>-<what the frame shows>, e.g. S1-T000-bar}"
CORE="$REPO/crates/target/debug/cattinum-core"
if ! printf '%s' "$STEM" | grep -qE '^S[0-5]-T[0-9]{3}-[a-z0-9-]+$'; then
    echo "stem must be <stage>-T<nnn>-<slug> (L-E1); got: $STEM"
    exit 2
fi
LIMIT="${CATTINUM_NESTED_SECONDS:-25}"
# A run that waits for a human has to outlive the waiting: the boot captures take
# ~7 s on this machine, so the nested timeout is raised here instead of letting
# Hyprland time out mid-click and leaving the operator to guess why nothing moved.
CLICK_WAIT="${CATTINUM_NESTED_CLICK_WAIT:-0}"
if ! printf '%s' "$CLICK_WAIT" | grep -qE '^[0-9]+$'; then
    echo "CATTINUM_NESTED_CLICK_WAIT must be a number of seconds; got: $CLICK_WAIT"
    exit 2
fi
# Validated with the other inputs, before a window exists: a typo in the target
# should cost a second, not a nested session.
CLICK_TARGET="${CATTINUM_NESTED_CLICK_TARGET:-2}"
if ! printf '%s' "$CLICK_TARGET" | grep -qE '^[0-9]+$'; then
    echo "CATTINUM_NESTED_CLICK_TARGET must be a numeric workspace id; got: $CLICK_TARGET"
    exit 2
fi
if [ "$CLICK_WAIT" -gt 0 ] && [ "$LIMIT" -lt $(( CLICK_WAIT + 40 )) ]; then
    echo "raising the nested timeout to $(( CLICK_WAIT + 40 ))s to cover the ${CLICK_WAIT}s click wait"
    LIMIT=$(( CLICK_WAIT + 40 ))
fi
# The repaint loop: the harness dispatches on the nested instance ITSELF, so
# this mode never claims anything about a pointer. It grades the three layers a
# transcript can witness — W1 the model, W2 the widget, W3 the commit.
REPAINT_TARGET="${CATTINUM_NESTED_REPAINT_TARGET:-2}"
if ! printf '%s' "$REPAINT_TARGET" | grep -qE '^[0-9]+$'; then
    echo "CATTINUM_NESTED_REPAINT_TARGET must be a numeric workspace id; got: $REPAINT_TARGET"
    exit 2
fi
# The slow refresh, frozen for the run: with a 1 s tick the bar repaints on its
# own account and no later commit can be credited to the graded event.
REPAINT_TICK="${CATTINUM_NESTED_REPAINT_TICK:-120000}"
if ! printf '%s' "$REPAINT_TICK" | grep -qE '^[0-9]+$'; then
    echo "CATTINUM_NESTED_REPAINT_TICK must be a number of milliseconds; got: $REPAINT_TICK"
    exit 2
fi
if [ "${CATTINUM_NESTED_REPAINT:-0}" = "1" ] && [ "$LIMIT" -lt 55 ]; then
    echo "raising the nested timeout to 55s: the repaint mode holds an idle window and polls for the frame"
    LIMIT=55
fi
# The panel contract: the same panel photographed closed, mid-enter, and at
# rest. A screencopy round-trip is slow relative to a 160 ms fade, so "mid" would
# be a race the harness could lose — the enter is deliberately lengthened for this
# run (the UI reads it once at startup, before the window exists) so the three
# frames are separated by the animation itself, not by when the grab happened to
# land. Validated here, before any window is opened.
if [ "${CATTINUM_NESTED_PANEL:-0}" = "1" ]; then
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    export CATTINUM_PANEL_ENTER_MS
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    if [ "$LIMIT" -lt 45 ]; then
        echo "raising the nested timeout to 45s: the panel mode waits out the lengthened enter twice over"
        LIMIT=45
    fi
fi
# The quickactions contract: the same panel photographed closed, open (settled), and
# restored. Unlike the syspanel mode this run does not grade a mid-enter frame — the
# subject is the surface appearing and leaving, not the tween — so it freezes the bar
# clock (CATTINUM_UI_TICK_MS pushed past the whole capture window, the confound
# control) so `closed` and `restored` are byte-identical and the only diff `open` carries
# is the card. The enter stays short (settle is a fixed wait), and the timeout is raised
# to cover open + settle + close + settle. Validated before the UI launches.
if [ "${CATTINUM_NESTED_QUICKACTIONS:-0}" = "1" ]; then
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    export CATTINUM_PANEL_ENTER_MS
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the quickactions mode grabs closed, open (settled), and restored"
        LIMIT=40
    fi
fi
# The media contract: the same closed → open (settled) → restored trio as quickactions,
# applied to the media panel. The subject is the surface appearing and leaving through the
# registry, and (because this machine has no real MPRIS player) the honest empty card, not a
# fabricated track. The bar clock is frozen the same way so `closed` and `restored` are
# byte-identical and the only diff `open` carries is the card. Validated before the UI launches.
if [ "${CATTINUM_NESTED_MEDIA:-0}" = "1" ]; then
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    export CATTINUM_PANEL_ENTER_MS
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the media mode grabs closed, open (settled), and restored"
        LIMIT=40
    fi
fi
# The network contract: the same closed → open (settled) → restored trio as media,
# applied to the network panel. The subject is the surface appearing and leaving through
# the registry, and the card's honest reading of this machine's wifi state (a device-less
# or AP-less session must paint the empty/off/unavailable line, never a fabricated scan).
# The bar clock is frozen the same way so `closed` and `restored` are byte-identical and
# the only diff `open` carries is the card. Validated before the UI launches.
if [ "${CATTINUM_NESTED_NETWORK:-0}" = "1" ]; then
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    export CATTINUM_PANEL_ENTER_MS
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    # The OSD pill (Sliders.tsx) is a wall-clock transient the tick freeze does not
    # reach: a late volume/mute notify paints it over the top-right corner and it
    # self-hides 1.5 s after the last event, so closed and restored can differ by
    # the pill alone (measured 2026-12-04: 635 px in the pill region, bar band 0).
    # The network mode opens the capture-only `osd hide` seam (same door built
    # for the osd mode) and quiesces the overlay before each full-frame grab; the
    # seam writes no device (L9).
    export CATTINUM_OSD_PREVIEW=1
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the network mode grabs closed, open (settled), and restored"
        LIMIT=40
    fi
fi
# The notification contract: a plain notification fired on the private bus must
# make the frame change, then vanish on its own timeout. The bar clock is the exact
# confound the panel contract warned about (a ticking clock alone would change every sha), so this
# run freezes it: `CATTINUM_UI_TICK_MS` is pushed above the whole capture window so the
# control frame (before) and the after-close frame are byte-identical, and a diff
# can only be the toast. `NOTIF_MS` is the notification's requested expire_timeout;
# removal is driven explicitly by CloseNotification, not by racing that timer.
# Validated before the UI launches so the freeze is in its env.
if [ "${CATTINUM_NESTED_NOTIF:-0}" = "1" ]; then
    command -v gdbus >/dev/null 2>&1 || { echo "MISSING gdbus (needed to fire Notify on the private bus)"; exit 1; }
    : "${NOTIF_MS:=2500}"
    if ! printf '%s' "$NOTIF_MS" | grep -qE '^[0-9]+$' || [ "$NOTIF_MS" -lt 800 ]; then
        echo "NOTIF_MS must be a number of milliseconds >= 800; got: $NOTIF_MS"
        exit 2
    fi
    export NOTIF_MS
    # 600 000 ms >> any capture window: the clock is authored once and never ticks
    # inside the run, so `before` and `after-timeout` compare on equal footing.
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
# The toast's unmap now happens at the end of the exit ramp, so the
    # mid-fade frame has to be grabbable and the settled frame has to be waited out.
    # A short ramp would let the two grabs land on the same opacity, and the mode would
    # grade nothing — so the run requires a ramp it can actually photograph.
    : "${CATTINUM_EXIT_MS:=4000}"
    if ! printf '%s' "$CATTINUM_EXIT_MS" | grep -qE '^[0-9]+$' || [ "$CATTINUM_EXIT_MS" -lt 2000 ]; then
        echo "CATTINUM_EXIT_MS must be a number of milliseconds >= 2000 to be capturable; got: $CATTINUM_EXIT_MS"
        exit 2
    fi
    export CATTINUM_EXIT_MS
    if [ "$LIMIT" -lt 50 ]; then
        echo "raising the nested timeout to 50s: the notification mode grabs before, on-stack, mid-fade, and after-close"
        LIMIT=50
    fi
fi
# The OSD contract: the overlay is photographed hidden, then volume, then brightness.
# The preview is driven through `qs ipc call cattinum osd <channel>` (the spec §3.1 door)
# only while CATTINUM_OSD_PREVIEW is on — this run exports it so a plain `bin/cattinum ui` never
# has the seam, and the value comes from osdPreviewView, never a device write (L9).
# Validated here, before any window is opened.
if [ "${CATTINUM_NESTED_OSD:-0}" = "1" ]; then
    export CATTINUM_OSD_PREVIEW=1
    # The exit witness is `gone == hidden`: two frames of an untouched desktop must be
    # byte-comparable, so the bar clock is frozen here exactly as the notif mode does.
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    : "${CATTINUM_EXIT_MS:=4000}"
    if ! printf '%s' "$CATTINUM_EXIT_MS" | grep -qE '^[0-9]+$' || [ "$CATTINUM_EXIT_MS" -lt 2000 ]; then
        echo "CATTINUM_EXIT_MS must be a number of milliseconds >= 2000 to be capturable; got: $CATTINUM_EXIT_MS"
        exit 2
    fi
    export CATTINUM_EXIT_MS
    if [ "$LIMIT" -lt 50 ]; then
        echo "raising the nested timeout to 50s: the OSD mode waits out two self-hiding shows and one lengthened exit ramp"
        LIMIT=50
    fi
fi
# The reduced-motion contract (§5). Every value this mode grades is read **once** at
# the UI's composition root, so the exports belong here, before `qs -p` — the capture block
# near the end only photographs and compares. The two durations keep the capturable, lengthened
# values on purpose: a witness that would also pass with a 120 ms exit or a 160 ms enter proves
# nothing about the preference, and only Theme.qml zeroing both can produce the equalities
# that block asserts. The preview seam is exported for the same reason — the mode drives the
# overlay with `osd` and `hideOsd`, and both requests no-op (rc 0) without it.
if [ "${CATTINUM_NESTED_REDUCED_MOTION:-0}" = "1" ]; then
    export CATTINUM_REDUCED_MOTION=1
    export CATTINUM_OSD_PREVIEW=1
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    export CATTINUM_PANEL_ENTER_MS
    : "${CATTINUM_EXIT_MS:=4000}"
    if ! printf '%s' "$CATTINUM_EXIT_MS" | grep -qE '^[0-9]+$' || [ "$CATTINUM_EXIT_MS" -lt 2000 ]; then
        echo "CATTINUM_EXIT_MS must be a number of milliseconds >= 2000 to be capturable; got: $CATTINUM_EXIT_MS"
        exit 2
    fi
    export CATTINUM_EXIT_MS
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the reduced-motion mode settles a panel and one OSD deadline"
        LIMIT=40
    fi
fi
# The dock contract: the band is read from the nested compositor's own layer list,
# so hyprctl is required and the run needs room to close one client and re-grab.
if [ "${CATTINUM_NESTED_DOCK:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl (the dock band is read from the compositor)"; exit 1; }
    if [ "$LIMIT" -lt 35 ]; then
        echo "raising the nested timeout to 35s: the dock mode grabs running, closes a client, grabs empty"
        LIMIT=35
    fi
fi
# The tray contract: a real StatusNotifierItem is registered on the
# private bus by tools/tray-stub.js (gjs) so the bar's tray paints an item, then the
# stub is closed and the frame must revert. The bar clock is frozen (the same confound
# control the notif mode uses) so the only author of the empty↔items diff is the item;
# the tray repaints on AstalTray's item-added/item-removed, not on the frozen timer.
if [ "${CATTINUM_NESTED_TRAY:-0}" = "1" ]; then
    command -v gjs >/dev/null 2>&1 || { echo "MISSING gjs (the StatusNotifierItem stub runs on it)"; exit 1; }
    command -v gdbus >/dev/null 2>&1 || { echo "MISSING gdbus (the watcher's registered-items list is read over D-Bus)"; exit 1; }
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the tray mode grabs empty, registers a stub, grabs items, closes it, grabs the revert"
        LIMIT=40
    fi
fi
# The tray-menu contract: the Tray widget installs its popover seam only behind
# CATTINUM_TRAY_MENU, and the capture drives a menu-stub StatusNotifierItem (SNI_MENU=1, read by
# tools/tray-stub.js) that exports com.canonical.dbusmenu so AstalTray populates menu_model. The clock
# is frozen like the tray mode, so the only author of the closed↔menu pixel diff is the popover.
if [ "${CATTINUM_NESTED_TRAY_MENU:-0}" = "1" ]; then
    command -v gjs >/dev/null 2>&1 || { echo "MISSING gjs (the StatusNotifierItem stub runs on it)"; exit 1; }
    command -v gdbus >/dev/null 2>&1 || { echo "MISSING gdbus (the watcher's registered-items list is read over D-Bus)"; exit 1; }
    export CATTINUM_TRAY_MENU=1
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the tray-menu mode registers a menu stub, grabs closed, opens the menu, grabs open, dismisses via a panel toggle"
        LIMIT=40
    fi
fi
# The hidden-window scene: every registered panel is built by one open and
# hidden by one close, and the resting cattinum surface count is read from the
# compositor — so hyprctl is required and the run needs room for ~1 s per panel
# on top of the bar run. The roster is only known once the UI is up, so the room
# is fixed, not computed: a stage that adds enough windows to outlast it fails
# with the nested timeout named, rather than measuring a half-built scene.
if [ "${CATTINUM_NESTED_PERF_HIDDEN:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl (the scene's surface count is read from the compositor)"; exit 1; }
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the hidden scene cycles every registered panel"
        LIMIT=40
    fi
fi
# The clipboard contract: the panel registers only behind CATTINUM_CLIPBOARD, and
# the store is owned by the cattinum-core process. This run exports the van so BOTH the daemon
# (which may spawn its `wl-paste --watch` feeder) and the UI (which then registers the panel)
# agree it is on. The scene fills the history with benign fixture text through the internal
# `__clip-push`/`__clip-pin` verbs rather than the real session clipboard, and records evidence
# through `nested_clip_summary_of` — so no clipboard content ever reaches an evidence file (L7).
if [ "${CATTINUM_NESTED_CLIP:-0}" = "1" ]; then
    export CATTINUM_CLIPBOARD=1
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the clipboard mode opens the panel, pushes, pins and re-grabs"
        LIMIT=40
    fi
fi
RUNTIME="${CATTINUM_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/tmp}/cattinum}"
PIDDIR="$RUNTIME/nested"
OUT="$REPO/docs/evidence"
# This run's private staging area. Publishing is the last thing a green run does.
WORK="$PIDDIR/run-$$"
# The private session bus socket this run creates. Empty until started, so
# teardown and the `set -u` guard agree even when the run exits before the bus.
BUS_SOCKET=""

if [ "${CATTINUM_ALLOW_WINDOW:-0}" != "1" ]; then
    echo "refusing to open a window: re-run with CATTINUM_ALLOW_WINDOW=1"
    exit 3
fi
for tool in Hyprland grim qs dbus-daemon busctl hyprctl; do
    command -v "$tool" >/dev/null 2>&1 || { echo "MISSING $tool"; exit 1; }
done

# The digest of the REAL session bus this capture must not disturb. It is
# not a hash of `busctl --user list` — measured 2026-11-28 the full list changes
# within seconds of ordinary connections coming and going, so a digest of it could
# never be a merge gate. This projection keys on the three names a shell could
# wrongly claim or steal on the session bus (our own application name, and the two
# daemon names libastal binds), and records each one's owning pid. Those owners are
# long-lived, so the only way this digest moves is a name this run put on the real
# bus — which is exactly the leak to forbid.
real_bus_sha() {
    local n owner pid
    for n in io.Astal.cattinum org.freedesktop.Notifications org.kde.StatusNotifierWatcher; do
        owner="$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
            org.freedesktop.DBus GetNameOwner s "$n" 2>/dev/null \
            | sed -n 's/.*"\(:[^"]*\)".*/\1/p')"
        if [ -z "$owner" ]; then
            printf '%s=absent\n' "$n"
        else
            pid="$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
                org.freedesktop.DBus GetConnectionUnixProcessID s "$owner" 2>/dev/null \
                | grep -oE '[0-9]+' | head -1)"
            printf '%s=pid%s\n' "$n" "${pid:-unknown}"
        fi
    done | sort | sha256sum | cut -d' ' -f1
}

mkdir -p "$PIDDIR" "$OUT"
mkdir -p "$WORK" || { echo "cannot create the staging dir $WORK"; exit 1; }
# Our own logs, our own directory: `qs -p` writes its own stderr, so a previous
# run's lines would otherwise be read as this run's evidence.
rm -f "$PIDDIR/ui.log" "$PIDDIR/ui.out" "$PIDDIR/hyprland.log" "$PIDDIR/core.out" \
    "$PIDDIR/hold.stop" "$PIDDIR/bus.addr"
# What docs/evidence already held for this stem before we started, so a failed
# run can name the files it did NOT write instead of leaving them to be read as
# this run's result.
PRE_EXISTING="$(ls -1 "$OUT" 2>/dev/null | grep -F "$STEM-" | tr '\n' ' ' || true)"

# The launcher scene: the daemon answers the file search by walking
# CATTINUM_SEARCH_ROOTS, so this run must point the daemon (started below) and the UI seam
# (CATTINUM_LAUNCHER_SEAM, read by app.ts) at a benign per-run fixture tree — never the
# user's home (L6). Both exports are set before the daemon and the shell launch so both
# inherit them; the fixture lives in $WORK, so teardown removes it with everything else.
if [ "${CATTINUM_NESTED_LAUNCHER:-0}" = "1" ]; then
    LAUNCH_ROOTS="$WORK/launcher-roots"
    mkdir -p "$LAUNCH_ROOTS/notes"
    : > "$LAUNCH_ROOTS/cattinum-alpha.txt"
    : > "$LAUNCH_ROOTS/cattinum-beta.md"
    : > "$LAUNCH_ROOTS/notes/cattinum-gamma.txt"
    : > "$LAUNCH_ROOTS/unrelated.log"
    export CATTINUM_SEARCH_ROOTS="$LAUNCH_ROOTS"
    export CATTINUM_LAUNCHER_SEAM=1
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the launcher mode opens the panel, queries and re-grabs"
        LIMIT=40
    fi
fi
# The calendar scene: unlike the launcher the panel is pure date arithmetic — no
# daemon, no filesystem scan, no root to point at — so the run needs nothing but the request
# seam armed (CATTINUM_CALENDAR_SEAM, read by app.ts) so the capture can move the month without a
# pointer (not injectable). The bar clock is frozen (the same confound control the notif/
# tray modes use) so the two frames' only pixel author is the month grid, not a ticking label.
if [ "${CATTINUM_NESTED_CALENDAR:-0}" = "1" ]; then
    export CATTINUM_CALENDAR_SEAM=1
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the calendar mode opens the panel, grabs a month, shifts and re-grabs"
        LIMIT=40
    fi
fi
# The screenshot scene: the overlay paints a band and the release hands a pinned
# `grim` command to the exec door. This machine injects no pointer event, so the run drives
# the two moments of a drag through `qs ipc --any-display call cattinum screenshot rect|capture` behind
# CATTINUM_SCREENSHOT_SEAM — the door app.ts only mounts while the van is on, so a plain `bin/cattinum ui`
# never has a request that can write a file. The bar clock is frozen (the confound control) so
# the select↔saved diff has exactly one author: the band. Validated before any window opens.
if [ "${CATTINUM_NESTED_SHOT:-0}" = "1" ]; then
    export CATTINUM_SCREENSHOT_SEAM=1
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the screenshot mode opens the overlay, selects, captures and re-grabs"
        LIMIT=40
    fi
fi
# The runner scene (the input vocabulary). The panel types a command into an open input box and
# shows the allowlist verdict — a `dispatched` verdict means the request left the exec door (never
# that a process ran), a `blocked` verdict reaches nothing. This machine injects no keyboard event
# so the run drives the verdict through `qs ipc --any-display call cattinum runner <command>` behind
# CATTINUM_RUNNER_SEAM — the door app.ts only mounts while the valve is on, so a plain
# `bin/cattinum ui` never has a request that submits a command. The scene submits commands that are
# NOT on the allowlist, so nothing dispatches and no process is spawned in the nested session; the
# frames' claim is that the allowlist (not a crash) stopped them and that the suggestion list follows
# the typed input. The bar clock is frozen (the clock control) so each idle↔prefix↔blocked diff has one
# author: the panel's own verdict line and suggestion list.
if [ "${CATTINUM_NESTED_RUNNER:-0}" = "1" ]; then
    export CATTINUM_RUNNER_SEAM=1
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 40 ]; then
        echo "raising the nested timeout to 40s: the runner mode opens the panel, types a command and re-grabs"
        LIMIT=40
    fi
fi
# The overview contract: like quickactions it is closed→open→restored through the registry
# door, and the bar clock is frozen so `restored` is byte-comparable with `closed`. It also
# needs the compositor: a second workspace is created by a dispatch into our own nested
# instance so one frame carries an occupied card, an active card and an empty one, and the
# surface's layer level is read back from the compositor rather than assumed.
if [ "${CATTINUM_NESTED_OVERVIEW:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl (the workspace fixture and the layer level are read from the compositor)"; exit 1; }
    : "${CATTINUM_PANEL_ENTER_MS:=1600}"
    if ! printf '%s' "$CATTINUM_PANEL_ENTER_MS" | grep -qE '^[0-9]+$'; then
        echo "CATTINUM_PANEL_ENTER_MS must be a number of milliseconds; got: $CATTINUM_PANEL_ENTER_MS"
        exit 2
    fi
    export CATTINUM_PANEL_ENTER_MS
    : "${CATTINUM_UI_TICK_MS:=600000}"
    export CATTINUM_UI_TICK_MS
    if [ "$LIMIT" -lt 80 ]; then
        echo "raising the nested timeout to 80s: the overview mode moves a window, opens, settles, closes, settles, re-opens, settles, focuses, settles and closes again"
        LIMIT=80
    fi
fi

cleanup() {
    local rc=$? f pid child
    for f in "$PIDDIR"/*.pid; do
        [ -e "$f" ] || continue
        pid="$(cat "$f")"
        # `qs -p` paints the bar in the process the pidfile holds.
        # Killing the parent alone left that child running on a measurement run
        # (measured 2026-11-27), and a surviving instance named `cattinum` makes the
        # next capture describe the previous one instead of itself. Children come
        # from /proc under our own recorded pid — never from a name match (L1).
        for child in $(cat "/proc/$pid/task/$pid/children" 2>/dev/null); do
            kill "$child" 2>/dev/null || true   # pidfile-derived child from /proc, never a name match
        done
        kill "$pid" 2>/dev/null || true   # pidfile-scoped: only our own processes
        rm -f "$f"
    done
    # The private bus daemon dies with the pid loop above, but a leftover socket
    # file would make the next run's dbus-daemon fail to bind the same address.
    [ -n "$BUS_SOCKET" ] && rm -f "$BUS_SOCKET"
    rm -f "$PIDDIR/bus.addr"
    if [ "${KEEP_WORK:-}" != 1 ]; then
        rm -rf "$WORK"
    fi
    if [ "$rc" -ne 0 ] && [ -n "$PRE_EXISTING" ]; then
        echo "note: docs/evidence still holds [$PRE_EXISTING] from an earlier run."
        echo "      This run exited $rc and published nothing — do not read those files as its result."
    fi
    if [ "$rc" -ne 0 ] && [ "${KEEP_WORK:-}" = 1 ]; then
        echo "kept for diagnosis (NOT evidence, not published): $WORK"
    fi
}
trap cleanup EXIT

# Nested Hyprland connects *outward* to the live session, so it must keep the
# parent's XDG_RUNTIME_DIR — that is where libwayland looks up the parent socket,
# and repointing it makes CBackend::create() abort (measured 2026-11-26). Only the
# instance signature is dropped, and our own files still live in a private dir.
# The socket name Hyprland picks for itself is found by diffing the directory, so
# teardown signals exactly what this run started (L1).
export CATTINUM_UI_DIR="$REPO/shell"
SOCKDIR="${XDG_RUNTIME_DIR:?nested capture needs the parent session runtime dir}"
HYPRDIR="$SOCKDIR/hypr"
# The parent's own display, remembered *before* the nested one takes the
# variable. The boot captures must speak the nested compositor (that is the
# subject), but a click frame is cropped from the parent display, and grim picks
# its compositor from this variable: with the nested value still exported, the
# "parent crop" silently photographs the nested output — the frozen path this
# branch exists to avoid (found in review of PR #17's click loop).
PARENT_DISPLAY="${WAYLAND_DISPLAY:-}"
list_sockets() { ls -1 "$SOCKDIR" 2>/dev/null | grep -E '^wayland-[0-9]+$' | sort; }
list_signatures() { ls -1 "$HYPRDIR" 2>/dev/null | sort; }
BEFORE="$(list_sockets)"
IS_BEFORE="$(list_signatures)"

# A private session bus, so the UI's notification/tray bindings bind the
# names they need without ever touching the desktop's real session bus. Without
# this, the notifd/tray services on the inherited bus either fail to own a name
# (the real one is held by quickshell — the tray would read permanently empty) or,
# worse, the next shell becomes the real session's notification daemon (L1).
# The socket lives in our runtime dir, never a dbus-run-session /tmp default.
# The path carries this run's pid so a capture cannot receive notifications a
# foreign process sends to another run's socket: two nested.sh runs (or a stray
# client) sharing one fixed path would cross-talk, and personal text not authored
# Every run still satisfies the rule — private bus, inside $XDG_RUNTIME_DIR/cattinum, real session bus untouched.
# — private bus, inside $XDG_RUNTIME_DIR/cattinum, real session bus untouched.
if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    echo "MISSING real session bus (DBUS_SESSION_BUS_ADDRESS is unset) — the guard has no bus to prove untouched"
    exit 1
fi
REAL_SHA_BEFORE="$(real_bus_sha)"
BUS_SOCKET="$SOCKDIR/cattinum/bus.$$"
mkdir -p "$SOCKDIR/cattinum"
rm -f "$BUS_SOCKET"
# The hermetic bus config carries a @BUS_SOCKET@ placeholder that dbus-daemon
# cannot expand itself, so this run materialises it with the concrete per-run path.
BUS_CONF="$PIDDIR/nested-bus.conf"
sed "s|@BUS_SOCKET@|$BUS_SOCKET|" "$REPO/tools/nested-bus.conf" > "$BUS_CONF" || {
    echo "could not materialise the hermetic bus config from $REPO/tools/nested-bus.conf"; exit 1; }
if ! BUS_PID="$(dbus-daemon --config-file="$BUS_CONF" --print-pid --fork 2>"$PIDDIR/dbus.err")" ||
    [ -z "$BUS_PID" ]; then
    echo "could not start the private session bus on $BUS_SOCKET:"
    cat "$PIDDIR/dbus.err" 2>/dev/null
    exit 1
fi
echo "$BUS_PID" > "$PIDDIR/dbus.pid"   # cleanup signals only this recorded pid
BUS_ADDR="unix:path=$BUS_SOCKET"
for _ in $(seq 1 25); do
    [ -S "$BUS_SOCKET" ] && break
    sleep 0.1
done
[ -S "$BUS_SOCKET" ] || { echo "the private session bus never published its socket at $BUS_SOCKET"; exit 1; }
echo "private session bus: pid $BUS_PID on $BUS_SOCKET"
# Where the bus of THIS run lives, for the measurement supervisor (tools/perf.sh)
# that has to reach the UI after this script has gone into its hold. Written into
# the run's own pid dir and deleted by the teardown below, so a second run can
# never inherit the first one's address — which would put its clicks on a session
# that is not the one being measured.
echo "$BUS_ADDR" > "$PIDDIR/bus.addr"

env -u HYPRLAND_INSTANCE_SIGNATURE -u SWAYSOCK -u DISPLAY \
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" \
    timeout "$LIMIT" Hyprland -c "$REPO/hypr/hyprland-nested.conf" \
    >"$PIDDIR/hyprland.log" 2>&1 &
echo $! > "$PIDDIR/hyprland.pid"

NESTED_DISPLAY=""
for _ in $(seq 1 60); do
    NESTED_DISPLAY="$(comm -13 <(printf '%s\n' "$BEFORE") <(list_sockets) | head -1)"
    [ -n "$NESTED_DISPLAY" ] && break
    sleep 0.2
done
if [ -z "$NESTED_DISPLAY" ]; then
    echo "nested Hyprland published no new wayland socket; see $PIDDIR/hyprland.log"
    tail -20 "$PIDDIR/hyprland.log"
    exit 1
fi
export WAYLAND_DISPLAY="$NESTED_DISPLAY"
echo "nested display: $NESTED_DISPLAY (in $SOCKDIR), timeout ${LIMIT}s"

# The UI must talk to the compositor it is drawn on. the shell inherits
# HYPRLAND_INSTANCE_SIGNATURE from the parent session, and Quickshell.Hyprland
# resolves that — so without this the bar would read the *live* desktop's
# workspaces and windows, and a click in a capture would dispatch into it
# (L1). The signature is found by diffing the instance directory, the
# same way the socket is: whatever we did not create here is not ours to use.
NESTED_IS=""
for _ in $(seq 1 60); do
    candidate="$(comm -13 <(printf '%s\n' "$IS_BEFORE") <(list_signatures) | head -1)"
    if [ -n "$candidate" ] && [ -S "$HYPRDIR/$candidate/.socket.sock" ]; then
        NESTED_IS="$candidate"
        break
    fi
    sleep 0.2
done
if [ -z "$NESTED_IS" ]; then
    echo "no nested Hyprland instance signature appeared in $HYPRDIR — refusing to capture against the parent session"
    tail -20 "$PIDDIR/hyprland.log"
    exit 1
fi
echo "nested instance signature: $NESTED_IS"

# The bar probes `cattinum-core` at startup, which is the only way the Gio
# transport gets exercised at all: `shell/test` can only speak node:net. Reuse a
# daemon that already answers rather than racing a second one onto the socket;
# otherwise start one and record **our** pid, so cleanup never touches a daemon
# this run did not start (L1).
#
# CATTINUM_EXPECT_DAEMON=0 inverts the whole section: the socket must be silent, and
# the run is testing that a dead daemon is reported as a state rather than as a
# Gjs-CRITICAL (the reopen). Refusing to start one is the point, so a daemon
# already answering is an error here, not a reuse.
EXPECT_DAEMON="${CATTINUM_EXPECT_DAEMON:-1}"
if [ ! -x "$CORE" ]; then
    "$REPO/bin/cattinum" core-build || { echo "could not build cattinum-core"; exit 1; }
fi
if [ "$EXPECT_DAEMON" = 0 ]; then
    if "$CORE" status >/dev/null 2>&1; then
        echo "CATTINUM_EXPECT_DAEMON=0 needs a silent socket — stop it first: bin/cattinum core-stop"
        exit 1
    fi
    echo "core: deliberately absent (CATTINUM_EXPECT_DAEMON=0)"
elif "$CORE" status >/dev/null 2>&1; then
    echo "core: reusing the daemon already answering $RUNTIME/core.sock"
else
    "$CORE" start >"$PIDDIR/core.out" 2>&1 &
    echo $! > "$PIDDIR/core.pid"
    for _ in $(seq 1 20); do
        "$CORE" status >/dev/null 2>&1 && break
        sleep 0.2
    done
    echo "core: started by this run, pid $(cat "$PIDDIR/core.pid")"
fi

# State A: nothing of ours on screen yet. Full output, not a crop — a crop hides
# the ends of the bar, and the ends are where the widget actually differs. This
# is the *nested output* path; the click path below crops the parent display and
# is documented separately.
sleep 2
nested_grim "$WORK/$STEM-without-bar.png" || { echo "grim failed"; exit 1; }

# State B: our instance, in its own namespace only.
# The UI reads two user pointers (the wallpaper choice, the dock pins) from
# $XDG_DATA_HOME/cattinum. Pointing it at an empty per-run dir is what makes a
# capture hermetic: the dock starts with no pins (so "empty" is guaranteed, not a
# property of this user's machine) and no frame can carry the user's real pinned
# app names or wallpaper file (L6). It lives in $WORK, so teardown removes it.
NESTED_DATA="$WORK/xdg-data"
mkdir -p "$NESTED_DATA"
# The UI process's stderr carries the WAYLAND_DEBUG transcript when repaint mode is
# on, interleaved with its own log lines — measured on the run: one file,
# two clock formats, requests prefixed `->`. Recorded only for the run that
# grades it: the stream is ~5k lines before the first frame.
if [ "${CATTINUM_NESTED_REPAINT:-0}" = "1" ]; then
    CATTINUM_UI_TICK_MS="$REPAINT_TICK" WAYLAND_DEBUG=1 \
        HYPRLAND_INSTANCE_SIGNATURE="$NESTED_IS" XDG_DATA_HOME="$NESTED_DATA" \
        DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" CATTINUM_NOTIFD=1 GTK_A11Y=none GSETTINGS_BACKEND=memory \
        qs -p "$CATTINUM_UI_DIR" >"$PIDDIR/ui.log" 2>&1 &
else
    HYPRLAND_INSTANCE_SIGNATURE="$NESTED_IS" XDG_DATA_HOME="$NESTED_DATA" DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" CATTINUM_NOTIFD=1 GTK_A11Y=none GSETTINGS_BACKEND=memory \
        qs -p "$CATTINUM_UI_DIR" >"$PIDDIR/ui.log" 2>&1 &
fi
echo $! > "$PIDDIR/ui.pid"
sleep 4
nested_grim "$WORK/$STEM-with-bar.png" || { echo "grim failed"; exit 1; }

H_NO=$(sha256sum "$WORK/$STEM-without-bar.png" | cut -d' ' -f1)
H_YES=$(sha256sum "$WORK/$STEM-with-bar.png" | cut -d' ' -f1)
# Who speaks the line decides whose error it is. A six-line script that only
# binds Quickshell.Hyprland prints the same `Json-CRITICAL
# json_object_get_int_member: assertion 'node != NULL' failed` inside the parent
# session (measured 2026-11-26), so any GLib log domain that is not `Gjs` belongs
# to gdk/the toolkit, not to us. They are counted on their own line and never
# hidden — same treatment as the upstream tsc diagnostics in verify.sh.
# Two non-GLib categories speak the same way on this machine (measured 2026-12-05): the private
# bus this harness starts has no `org.bluez`, so the toolkit's dbus object manager logs `Failed to
# create DBusObjectManagerInterface for "org.bluez"`, and no portal host, so Qt's platform
# integration logs `Failed to register with host portal`. Both carry the text `QDBusError`, which
# OUR_PATTERN below reads as one of ours. They are exempted by their message, never by a `qt.`
# prefix or a whole log namespace: the UI's own `console.error` reaches the log under `qt.qml`, and
# a family-wide exemption would hide the subject the gate exists to catch. The bluez exemption
# quotes the message rather than the category that prints it, because L1 reads the toolkit's name
# in a code line as a service this session does not own — and it is right to.
LIB_PATTERN='(Json|GLib|Gdk|Gio|Ayatana|Wp)[A-Za-z_-]*(CRITICAL|WARNING|Message)|qt\.qpa\.services|DBusObjectManagerInterface for "org\.bluez"'
OUR_PATTERN='error|exception|critical'
ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
if [ "$EXPECT_DAEMON" = 0 ]; then
    # In this mode the absent daemon *is* the subject, and the honest state line
    # reads "cattinum core: unavailable (Gio.IOErrorEnum: Could not connect…)", which
    # the generic pattern counts as an error of ours. Excluding the subject is what
# The gate already does this for law fixtures: a check must not fail on the very thing
    # it was asked to measure. Every other error line still counts, unchanged.
    ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" |
        grep -av 'cattinum core: unavailable' | wc -l)
fi
LIBS=$(grep -acE "$LIB_PATTERN" "$PIDDIR/ui.log" 2>/dev/null || true)
RSS=$(ps -o rss= -p "$(cat "$PIDDIR/ui.pid")" 2>/dev/null | awk '{print $1/1024 " MB"}' || echo "n/a")
# The pidfile holds the shell itself: the bar and the
# wallpaper paint in it. So this line is one process, and it is
# labelled as one — the tree-wide number the §5 budget is made of belongs to
# tools/perf.sh (measured 2026-11-27: 31 MB here, 137 MB for the tree).
# The UI logs this on both paths (ok and unavailable), so a missing line means
# the probe never ran — a crash before it — rather than a daemon being down.
CORE_LINE=$(grep -m1 -a 'cattinum core:' "$PIDDIR/ui.log" 2>/dev/null || true)
# The wallpaper frame is only evidence if the log says which branch painted it: a
# gradient and a failed image load are different pixels but the same shape of
# "something is on the screen", and L6 means the line has to arrive already masked
# to `$HOME/…` by the UI.
WP_LINE=$(grep -m1 -a 'cattinum wallpaper:' "$PIDDIR/ui.log" 2>/dev/null || true)
# Which compositor level the wallpaper surface actually reached. `visible`
# applied before `layer` maps the surface on the default TOP level — the protocol
# ignores a later set_layer — and a fullscreen TOP surface hides every app
# (measured 2026-12-02). The bar band above this run reads the same dump, so the
# witness exists while the surfaces are mapped.
WALL_LEVELS="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" cattinum-wallpaper | sort -u | tr '\n' ' ')"
WALL_LEVELS="${WALL_LEVELS% }"

COMMIT7="$(git -C "$REPO" describe --always --dirty 2>/dev/null || echo unknown)"
CAPTURED_AT="$(date +%FT%T%z 2>/dev/null || echo unknown)"
RUN_ID="$$"
for state in without-bar with-bar; do
    {
        printf 'evidence %s — %s\n' "$STEM" "$state"
        printf '%-20s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $CAPTURED_AT"
        printf '%-20s %s\n' 'sha256 without-bar:' "$H_NO"
        printf '%-20s %s\n' 'sha256 with-bar:' "$H_YES"
        printf '%-20s %s\n' 'frames differ:' "$([ "$H_NO" != "$H_YES" ] && echo yes || echo NO)"
        printf '%-20s %s\n' 'ui error lines:' "$ERRS"
        printf '%-20s %s\n' 'library diagnostics:' "$LIBS"
        printf '%-20s %s\n' 'ui rss single-proc:' "$RSS"
        printf '%-20s %s\n' 'core handshake:' "${CORE_LINE:-NO LINE — the probe never ran}"
        printf '%-20s %s\n' 'wallpaper:' "${WP_LINE:-NO LINE — the wallpaper view never resolved}"
        printf '%-20s %s\n' 'wallpaper layer:' "${WALL_LEVELS:-NO SURFACE — the wallpaper never reached the compositor}"
        printf '%-20s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        printf '%-20s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        printf '%-20s %s\n' 'frame source:' "the nested output itself, captured inside the nested session (grim, no crop)"
    } > "$WORK/$STEM-$state.txt"
done

if [ "$EXPECT_DAEMON" = 0 ]; then
    # The state under test: no daemon. The UI must say so in one log line and stay
    # silent otherwise — an exception escaping the promise chain shows up as
    # `Gjs-CRITICAL`, which is what the dead-daemon reopen was for.
    case "$CORE_LINE" in
        *"unavailable"*) ;;
        *)
            echo "dead-daemon smoke: a dead daemon must log \"cattinum core: unavailable …\", got \"${CORE_LINE:-no line}\""
            tail -20 "$PIDDIR/ui.log"
            exit 1
            ;;
    esac
    if grep -aq 'Gjs-CRITICAL' "$PIDDIR/ui.log"; then
        echo "dead-daemon smoke: the probe throws out of the promise chain instead of rejecting:"
        grep -a 'Gjs-CRITICAL' "$PIDDIR/ui.log"
        exit 1
    fi
else
    case "$CORE_LINE" in
        *"proto="*) ;;
        *)
            echo "L4/L9 smoke: the Gio handshake did not reach the daemon — \"${CORE_LINE:-no line}\""
            tail -20 "$PIDDIR/ui.log"
            exit 1
            ;;
    esac
fi

# A wallpaper frame with no resolution line is a frame of unknown subject, which is
# the failure mode the guard was written to avoid.
case "$WP_LINE" in
    *"cattinum wallpaper:"*) ;;
    *)
        echo "wallpaper: no \"cattinum wallpaper:\" line — the view never resolved, so the frame shows nothing"
        tail -20 "$PIDDIR/ui.log"
        exit 1
        ;;
esac

# The declaration is worth nothing until it reaches the compositor. The
# wallpaper must sit on the background level — any other answer is the TOP-mapped
# regression (a fullscreen surface over every app window, measured 2026-12-02),
# and an absent namespace means the window never reached the screen at all.
if [ "$WALL_LEVELS" != "0" ]; then
    echo "wallpaper: surfaces reached levels [${WALL_LEVELS:-none}]; only 0 (background) leaves app windows visible"
    hyprctl -i "$NESTED_IS" -j layers 2>/dev/null | grep -aB4 '"namespace": "cattinum-wallpaper"' | head -20
    exit 1
fi

# A positioned container whose children carry forbidden anchors silently stops laying out. QML says
# so — as a scene WARN, which the error classifier below never matches — and the overview hit exactly
# this in the live run of 2026-12-05: a `Row` with an `anchors.right` child renders a header that is
# there in the source and absent on screen. Named, because a frame of a broken layout is not evidence.
if grep -aqi 'will not function' "$PIDDIR/ui.log"; then
    echo "layout: QML reports a positioned container that cannot lay out its children:"
    grep -ai 'will not function' "$PIDDIR/ui.log"
    exit 1
fi

if [ "$ERRS" -ne 0 ]; then
    echo "the UI logged $ERRS error line(s) of its own; library noise is counted separately:"
    grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
    exit 1
fi

if [ "$H_NO" = "$H_YES" ]; then
    echo "L-E1: the two frames are byte-identical — the capture shows no subject, evidence is void"
    exit 1
fi

# The Human AC is a pointer click, and every capture before PR #15 was taken
# without one — which is exactly how a dead pill survived a green gate. A click run
# grades three layers, and each is asserted only where it can actually be observed
# (after eight nested runs, at real cost):
#
#   L-A compositor state — the nested instance's own `activeworkspace` reached the
#       pill that was asked for, polled by the harness shell (L9 governs shell/**; this
#       is the harness, not the bar). Decisive for "the click dispatched".
#   L-B process witness — the bar logged its own model reaching that id. Decisive for
#       "the click reached the bar". Chosen because pixels cannot be decisive here:
#       measured, the UI emits no buffer commit after its first frames at all.
#   L-C capture-path — whether this machine's screencopy can see *any* change inside
#       the nested window. A control with a state witness the nested compositor
#       confirmed answers that, and only a `live` verdict entitles the pixel
#       assertions (band differs, accent bbox travels the right way) to run at all.
#       `inert` means the instrument is blind, not that the subject is static, and an
#       `ungraded` control forfeits the layer instead of guessing at it.
FRAMES=no
CLICK_FILES=""
if [ "$CLICK_WAIT" -gt 0 ]; then
    for tool in hyprctl gjs; do
        command -v "$tool" >/dev/null 2>&1 || { echo "MISSING $tool"; exit 1; }
    done
    # The click frames come from the parent display, so the parent display has to
    # exist: a session started without one has no screen to crop, and capturing
    # the nested output instead would be the frozen path, not evidence.
    [ -n "$PARENT_DISPLAY" ] || {
        echo "CATTINUM_NESTED_CLICK_WAIT needs WAYLAND_DISPLAY of the parent session — there is no display to crop"
        exit 1
    }

    # Causality is checked, not assumed: with no bind in play, nothing inside the
    # nested session can move a workspace except an input device on our bar. Two
    # independent readings of that fact — the config we ship, and the binds the
    # compositor says it registered. If either changes, this mode stops claiming
    # what it can no longer prove.
    if grep -qE '^[[:space:]]*hl\.bind\(' "$REPO/hypr/hyprland-nested.conf"; then
        echo "hypr/hyprland-nested.conf declares binds now — a workspace move is no"
        echo "long proof of a pointer click; change this mode before trusting a frame."
        exit 1
    fi
    # An unreadable answer is not "zero binds": the guard has to fail closed, or
    # the whole claim of this mode would rest on a hyprctl that errored out.
    BINDS_JSON="$(hyprctl -i "$NESTED_IS" -j binds 2>/dev/null)"
    case "$BINDS_JSON" in
        '['*) ;;
        *)
            echo "the nested compositor would not answer 'binds' — this mode cannot show that no key"
            echo "moved the workspace, so it refuses to attribute the move to your pointer."
            exit 1
            ;;
    esac
    BINDS_REGISTERED="$(printf '%s' "$BINDS_JSON" | tr -d ' \n' | grep -o '"key":' | wc -l | tr -d ' ')"
    if [ "$BINDS_REGISTERED" != 0 ]; then
        echo "the nested compositor registered $BINDS_REGISTERED bind(s) while our config declares none —"
        echo "a key could then move a workspace with no pointer in sight, so this mode refuses to claim one."
        exit 1
    fi

    # The colour an active pill is painted in is not a constant of this harness:
    # it is the design's own `accent` token, read from shell/Theme.qml, so the
    # pill is found by the colour the bar was told to use and nothing else.
    ACCENT="$(nested_accent_hex "$REPO/shell/Theme.qml")"
    [ -n "$ACCENT" ] || { echo "no accent token in shell/Theme.qml — there is nothing to look for"; exit 1; }

    nested_workspace() {
        nested_active_id_of "$(hyprctl -i "$NESTED_IS" -j activeworkspace 2>/dev/null)"
    }

    # Everything that must be true before a pixel of the nested window is
    # believed. Sets CROP (the window on the parent display), BAND (the bar band in
    # parent pixels, for grim) and SCAN (the same band inside the captured file,
    # for the accent scan), and answers with a verdict code.
    # The pid the pidfile holds is `timeout`, which forks Hyprland rather than
    # exec'ing it (measured: /proc/<recorded>/task/<recorded>/children is the
    # compositor). The parent session lists the nested *window* under the
    # compositor's pid, so that is the number the window pick compares against.
    # Children are read from our own recorded pid — never by name-matching
    # somebody else's process (L1).
    nested_compositor_pid() {
        local p c
        p="$(cat "$PIDDIR/hyprland.pid" 2>/dev/null)"
        [ -n "$p" ] || return 0
        for c in $(cat "/proc/$p/task/$p/children" 2>/dev/null); do
            [ "$(cat "/proc/$c/comm" 2>/dev/null)" = Hyprland ] || continue
            printf '%s' "$c"
            return 0
        done
    }

    # Everything that must be true before a pixel of the nested window is
    # believed. Sets CROP (the window on the parent display), BAND (the bar band in
    # parent pixels, for grim) and SCAN (the same band inside the captured file,
    # for the accent scan), and answers with a verdict code.
    SUBJECT_ERR=""
    read_subject() {
        local aqua want_pid clients mon outsize band scale x y w h px py pw ph cx cy
        # Our own nested Hyprland, by pid — not "the first aquamarine client".
        # A stale instance from an earlier run is also aquamarine, and cropping
        # it would describe that run instead of this one (measured 2026-11-27).
        want_pid="$(nested_compositor_pid)"
        [ -n "$want_pid" ] || { SUBJECT_ERR="no-compositor-pid"; return 1; }
        clients="$(WAYLAND_DISPLAY="$PARENT_DISPLAY" hyprctl -j clients 2>/dev/null)"
        aqua="$(nested_pick_window "$clients" "$want_pid")"
        [ -n "$aqua" ] || { SUBJECT_ERR="no-window:$want_pid"; return 1; }
        PARENT_WS="$(nested_active_id_of "$(hyprctl -j activeworkspace 2>/dev/null)")"
        SUBJECT_ERR="$(nested_window_verdict "$aqua" "$PARENT_WS")"
        [ "$SUBJECT_ERR" = ok ] || { SUBJECT_ERR="${SUBJECT_ERR#err }"; return 1; }
        CROP="$(nested_crop_of "$aqua")"
        [ -n "$CROP" ] || { SUBJECT_ERR="no-geometry"; return 1; }
        mon="$(hyprctl -i "$NESTED_IS" -j monitors 2>/dev/null)"
        outsize="$(nested_output_size_of "$mon")"
        nested_crop_matches_output "$CROP" "$outsize" ||
            { SUBJECT_ERR="size-mismatch:${CROP##* }_vs_$outsize"; return 1; }
        band="$(nested_bar_band_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
        case "$band" in
            'ok '*) band="${band#ok }" ;;
            *) SUBJECT_ERR="band:${band#err }"; return 1 ;;
        esac
        scale="$(nested_scale_of "$mon")"
        [ -n "$scale" ] || { SUBJECT_ERR="no-scale"; return 1; }
        set -- $band
        x="$1" y="$2" w="$3" h="$4"
        px="$(nested_scale_up "$x" "$scale")"
        py="$(nested_scale_up "$y" "$scale")"
        pw="$(nested_scale_up "$w" "$scale")"
        ph="$(nested_scale_up "$h" "$scale")"
        nested_band_matches_crop "$px,$py ${pw}x${ph}" "$CROP" ||
            { SUBJECT_ERR="band-width:${pw}_vs_crop:${CROP##* }"; return 1; }
        cx="${CROP%%,*}"
        cy="${CROP#*,}"
        cy="${cy%% *}"
        BAND="$(( cx + px )),$(( cy + py )) ${pw}x${ph}"
        SCAN="$px $py $pw $ph"
        # The same band in the units the *nested* compositor counts in, which is
        # what its own cursor position is reported in.
        BAND_LOGICAL="$x,$y ${w}x${h}"
        return 0
    }
    refuse_subject() {
        case "$1" in
            no-compositor-pid)
                echo "the nested Hyprland is not a child of the pid this run recorded — there is no window"
                echo "we can call ours, and cropping some other aquamarine client would describe a session"
                echo "this harness did not start"
                ;;
            no-window*)
                echo "no client of class aquamarine belongs to the nested Hyprland this run started"
                echo "(pid ${1#no-window:}) — there is nothing here to crop, and a window belonging to"
                echo "another instance would describe that one, not this run"
                ;;
            no-geometry) echo "the nested window has no readable geometry on the parent display" ;;
            unmapped) echo "the nested window is not mapped: it has no pixels to photograph yet" ;;
            not-visible)
                echo "the parent compositor reports the nested window as visible:false — something else"
                echo "holds that rectangle (measured 2026-11-27: a fullscreen window in the live session"
                echo "leaves our window mapped and on the active workspace, but not shown)"
                ;;
            hidden) echo "the parent compositor reports the nested window as hidden" ;;
            other-workspace) echo "the nested window is not on the parent workspace that is on screen" ;;
            no-parent-workspace) echo "the parent session's active workspace could not be read" ;;
            size-mismatch:*)
                echo "the nested output ($1) is not the size of the window it is painted into. Every band"
                echo "computed from the layer geometry would then point at the wrong pixels. This harness"
                echo "reads the parent at its own scale and the nested output at physical pixels, so a"
                echo "parent session with scale != 1 is outside what it can prove."
                ;;
            band:none)
                echo "the nested compositor reported no surface in the top-left corner: the bar is not in"
                echo "its own layers, so there is no band to look at"
                ;;
            band:ambiguous:*)
                echo "two layer surfaces claim the top-left corner at the same width ($1) — the band would"
                echo "be a guess, and a guessed band is not the bar"
                ;;
            band:no-strut-witness)
                echo "the widest top-left surface is not reserved by anything below it — that surface is"
                echo "the whole output, not a bar. The bar reserves its own height (EXCLUSIVE), so the"
                echo "wallpaper should start exactly where the band ends."
                ;;
            band-width:*)
                echo "the band is $1 — the logical-to-physical mapping this harness assumes is wrong, and a"
                echo "wrong mapping photographs the wrong pixels"
                ;;
            no-scale)
                echo "the nested session did not answer with exactly one output and one scale — this loop"
                echo "has no way to know which screen holds the nested window"
                ;;
            *) echo "the nested window could not be verified ($1)" ;;
        esac
        echo "Nothing is published: a crop that cannot be proved to be our bar is not evidence."
        KEEP_WORK=1
        exit 1
    }

    grab() { # $1 = file, $2 = grim region in parent-display pixels
        local f="$1" region="$2" try=0
        # Bounded retry, not a relaxed assertion: a parent-side screencopy request
        # was measured to stall past 6 s and die silently (grim printed nothing and
        # timeout cut it), while the same crop captured fine seconds before and
        # after. A tool flake must not be reported as a failed click — but a frame
        # that never arrives still exits 1 with nothing staged.
        #
        # WAYLAND_DISPLAY is pinned to the parent here on purpose. The variable
        # carries the nested display by now, and grim chooses its compositor from
        # it: without this, the "parent crop" would be a crop of the nested output
        # — which is the one thing measured to freeze across a workspace move.
        while [ "$try" -lt 3 ]; do
            try=$(( try + 1 ))
            if WAYLAND_DISPLAY="$PARENT_DISPLAY" timeout 10 grim -g "$region" "$f" 2>/dev/null; then
                GRAB_TRIES="$try"
                return 0
            fi
            rm -f "$f"
            sleep 1
        done
        GRAB_TRIES="$try"
        return 1
    }
    pill_bbox() { # $1 = png, $2 = "x y w h" inside it -> "x,y WxH" of the accent pixels, or none
        local out
        out="$(gjs "$REPO/tools/pill-scan.gjs" "$1" "$ACCENT" $2 2>/dev/null)" || return 1
        case "$out" in
            *'bbox='*) printf '%s' "${out#*bbox=}" ;;
            # An answer we cannot parse is not an answer: treating it as "no pill
            # found" would refuse, but treating it as a missing field would let a
            # broken scan through the `!= none` check.
            *) return 1 ;;
        esac
    }
    pill_count() { # $1 = png, $2 = region -> the number of accent pixels in it
        local out
        out="$(gjs "$REPO/tools/pill-scan.gjs" "$1" "$ACCENT" $2 2>/dev/null)" || return 1
        printf '%s' "${out#*count=}" | cut -d' ' -f1
    }

    WS_BEFORE="$(nested_workspace)"
    if [ -z "$WS_BEFORE" ]; then
        echo "cannot read the active workspace of instance $NESTED_IS — nothing to compare a click against"
        exit 1
    fi
    if [ "$WS_BEFORE" = "$CLICK_TARGET" ]; then
        echo "the nested session already sits on workspace $CLICK_TARGET — a click could not show a change here"
        exit 1
    fi

    # Pixels come from the parent display, cropped to the nested window. What
    # measurements on 2026-11-27 established, and the limits they set:
    #
    #   - capturing from inside the nested session goes stale across a workspace
    #     move: a dispatch into the nested instance reported 1 -> 3 while the
    #     nested-display grim returned two byte-identical PNGs. That is why grab
    #     pins WAYLAND_DISPLAY to the parent — the variable carries the nested
    #     display by now, and grim chooses its compositor from it.
    #   - the parent's client list spans every workspace and every window, so a
    #     "},{"-split paired firefox's rectangle (964,46) with our class and cropped
    #     the wrong window; nested_client_objects reads one object at a time, and
    #     the window is then chosen by the pid of the compositor we started.
    #   - being on the same workspace as the parent, and even being reported
    #     visible, is not being photographed: measured with a fullscreen client
    #     over us (visible:false) and with a layer-shell overlay of the user's own
    #     shell (every client flag true, the crop full of a lock screen). The band
    #     has to contain the accent pill before either frame means anything.
    # L-B baseline, taken *before* the pre-click frame: a click that lands while the
    # frame is being photographed must still count as a transition after this
    # baseline. Measured 2026-11-27 — sampling after the grab lost exactly that race
    # (the user clicked at 15:58:44.129, the baseline read at ~44.2) and reported a
    # real click as a bar that never reacted.
    WITNESS_BEFORE="$(nested_bar_witness_count "$(cat "$PIDDIR/ui.log" 2>/dev/null)" "$CLICK_TARGET")"
    read_subject || refuse_subject "$SUBJECT_ERR"
    CROP_BEFORE="$CROP"
    BAND_BEFORE="$BAND"
    grab "$WORK/$STEM-click-before.png" "$CROP" || {
        echo "grim could not capture the crop \"$CROP\" in $GRAB_TRIES tries — nothing is staged"
        exit 1
    }
    TRIES_BEFORE="$GRAB_TRIES"
    grab "$WORK/$STEM-click-band-before.png" "$BAND" || {
        echo "grim could not capture the bar band \"$BAND\" in $GRAB_TRIES tries"
        exit 1
    }
    PILL_BEFORE="$(pill_bbox "$WORK/$STEM-click-band-before.png" "$SCAN")" || {
        echo "the accent scan failed on the pre-click band"
        exit 1
    }
    COUNT_BEFORE="$(pill_count "$WORK/$STEM-click-band-before.png" "$SCAN")"
    # A band with no accent pill in it is a band that is not our bar, whatever the
    # geometry said: the active workspace always paints exactly one. This is the
    # occlusion test that geometry alone cannot pass, because a window sitting
    # *behind* ours also intersects the rectangle.
    if [ "$PILL_BEFORE" = none ]; then
        echo "the bar band \"$BAND\" of the pre-click frame contains no accent pixel (#$ACCENT) — the crop is"
        echo "not showing our bar, so this run has nothing to compare and publishes nothing."
        KEEP_WORK=1
        exit 1
    fi

    # A click that arrived during the pre-click frames cannot be measured as a
    # change: both frames would show the state it produced. Fail with that reason
    # rather than grading a pair that cannot show the click (same invariant as the
    # "never accept a frame that cannot show it" rule for the band).
    WS_AT_BEFORE="$(nested_workspace)"
    if [ "$WS_AT_BEFORE" != "$WS_BEFORE" ]; then
        echo "the nested session is already on workspace $WS_AT_BEFORE, having left $WS_BEFORE during the"
        echo "pre-click captures — the pair cannot show a transition it was inside of, so nothing is published."
        KEEP_WORK=1
        exit 1
    fi

    echo ">>> click pill $CLICK_TARGET in the nested window (from workspace $WS_BEFORE, ${CLICK_WAIT}s)"
    deadline=$(( SECONDS + CLICK_WAIT ))
    started=$(( deadline - CLICK_WAIT ))
    WS_AFTER=""
    CURSOR=""
    CURSOR_PREV=""
    CURSOR_IN_BAND=""
    LAST_POS=""
    WAITED=0
    while [ "$SECONDS" -lt "$deadline" ] && [ ! -e "$PIDDIR/hold.stop" ]; do
        cur="$(nested_workspace)"
        pos="$(hyprctl -i "$NESTED_IS" cursorpos 2>/dev/null | head -1)"
        pos="${pos// /}"
        if [ -n "$cur" ] && [ "$cur" != "$WS_BEFORE" ]; then
            WS_AFTER="$cur"
            WAITED=$(( SECONDS - started ))
            CURSOR="${pos:-unknown}"
            CURSOR_PREV="${LAST_POS:-nothing}"
            if [ -n "$pos" ] && nested_point_in_rect "$pos" "$BAND_LOGICAL"; then
                CURSOR_IN_BAND=yes
            else
                CURSOR_IN_BAND="${pos:+no}"
            fi
            [ "$cur" = "$CLICK_TARGET" ] && break
            echo "workspace moved to $cur, not $CLICK_TARGET — keep going until pill $CLICK_TARGET is active"
        fi
        LAST_POS="$pos"
        sleep 0.5
    done
    if [ "$WS_AFTER" != "$CLICK_TARGET" ]; then
        echo "no click reached workspace $CLICK_TARGET within ${CLICK_WAIT}s (last seen: ${WS_AFTER:-$WS_BEFORE, unmoved})"
        echo "click evidence NOT published — a run that timed out must not leave a passing frame behind"
        exit 1
    fi

    # The whole subject check runs again *after* the click, not only its geometry:
    # between the two frames the window can have been covered, resized or moved to
    # another workspace, and then the second half would photograph a different
    # subject than the first.
    read_subject || refuse_subject "$SUBJECT_ERR"
    if [ "$CROP" != "$CROP_BEFORE" ] || [ "$BAND" != "$BAND_BEFORE" ]; then
        echo "the nested window moved on the parent display ($CROP_BEFORE → $CROP, band $BAND_BEFORE → $BAND)"
        echo "— the two halves would frame different pixels, so the pair is dropped, not published"
        exit 1
    fi
    grab "$WORK/$STEM-click-after.png" "$CROP" || {
        echo "grim failed on the post-click crop after $GRAB_TRIES tries"
        exit 1
    }
    TRIES_AFTER="$GRAB_TRIES"
    grab "$WORK/$STEM-click-band-after.png" "$BAND" || {
        echo "grim failed on the post-click bar band after $GRAB_TRIES tries"
        exit 1
    }
    PILL_AFTER="$(pill_bbox "$WORK/$STEM-click-band-after.png" "$SCAN")" || {
        echo "the accent scan failed on the post-click band"
        exit 1
    }
    COUNT_AFTER="$(pill_count "$WORK/$STEM-click-band-after.png" "$SCAN")"

    H_CB=$(sha256sum "$WORK/$STEM-click-before.png" | cut -d' ' -f1)
    H_CA=$(sha256sum "$WORK/$STEM-click-after.png" | cut -d' ' -f1)
    H_BB=$(sha256sum "$WORK/$STEM-click-band-before.png" | cut -d' ' -f1)
    H_BA=$(sha256sum "$WORK/$STEM-click-band-after.png" | cut -d' ' -f1)

    # L-B — the bar's own words, and the decisive half of a click. Measured
    # 2026-11-27: the UI commits no buffer to the nested compositor after its first
    # frames, and the parent's screencopy of the nested window is stale on its own
    # account (a control whose state side the compositor confirmed left the crop
    # byte-identical while the user watched it happen on screen). Identical frames
    # therefore say nothing about the bar in either direction, and the only witness
    # of "the click reached the model" that cannot lie is the process itself.
    WITNESS_AFTER="$(nested_bar_witness_count "$(cat "$PIDDIR/ui.log" 2>/dev/null)" "$CLICK_TARGET")"
    if [ "${WITNESS_AFTER:-0}" -le "${WITNESS_BEFORE:-0}" ]; then
        echo "L-B: the compositor moved to $CLICK_TARGET without the bar ever reporting its own model"
        echo "reaching workspace $CLICK_TARGET ($WITNESS_BEFORE witness lines before the click, $WITNESS_AFTER"
        echo "after). A move the bar did not react to is not a click on that pill — nothing is published."
        KEEP_WORK=1
        exit 1
    fi

    # L-C — calibrate the instrument before letting it judge the subject. The control
    # makes a change the nested compositor has to confirm for itself (the session's
    # one client leaves the workspace being looked at, and the view returns), then
    # asks the parent crop whether it saw anything. Only a crop that reports a
    # confirmed change is allowed to call a flat pair of frames a missing repaint.
    CTL_TITLE=cattinum-evidence
    CTL_WS=9
    CTL_FROM="$(nested_workspace_id_of "$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" "$CTL_TITLE")")"
    CTL_NOW=""
    CTL_VIEW=""
    CTL_STATE="err no-client-to-move"
    if [ -n "$CTL_FROM" ]; then
        # `hl.dsp.window.move` acts on the focused window: a click onto an empty
        # workspace leaves nothing focused, the dispatcher prints `ok` and moves
        # nothing, and the control silently grades nothing (measured 2026-11-27).
        # So the view goes to the client first, and both frames are taken with the
        # view on the same workspace — only the client's presence differs.
        if [ "$(nested_control_needs_focus_of "$(nested_workspace)" "$CTL_FROM")" = yes ]; then
            hyprctl -i "$NESTED_IS" dispatch "hl.dsp.focus({ workspace = $CTL_FROM })" >/dev/null 2>&1
            sleep 1
        fi
        grab "$WORK/$STEM-control-a.png" "$CROP" || echo "the control could not photograph its first frame"
        hyprctl -i "$NESTED_IS" dispatch "hl.dsp.window.move({ workspace = $CTL_WS })" >/dev/null 2>&1
        sleep 2
        hyprctl -i "$NESTED_IS" dispatch "hl.dsp.focus({ workspace = $CTL_FROM })" >/dev/null 2>&1
        sleep 1
        CTL_NOW="$(nested_workspace_id_of "$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" "$CTL_TITLE")")"
        CTL_VIEW="$(nested_workspace)"
        if [ "$CTL_NOW" = "$CTL_WS" ] && [ "$CTL_VIEW" = "$CTL_FROM" ]; then
            CTL_STATE=ok
        else
            CTL_STATE="err client-on-${CTL_NOW:-unknown}-view-on-${CTL_VIEW:-unknown}"
        fi
    fi
    grab "$WORK/$STEM-control-b.png" "$CROP" || echo "the control could not photograph its second frame"
    H_CTL_A=$(sha256sum "$WORK/$STEM-control-a.png" 2>/dev/null | cut -d' ' -f1)
    H_CTL_B=$(sha256sum "$WORK/$STEM-control-b.png" 2>/dev/null | cut -d' ' -f1)
    CAPTURE="$(nested_capture_verdict_of "$CTL_STATE" "$H_CTL_A" "$H_CTL_B")"
    case "$CAPTURE" in
        live) CTL_OUTCOME="different, so this crop does track content inside the nested window" ;;
        inert) CTL_OUTCOME="byte-identical while the nested compositor confirmed the change, so this crop cannot witness a repaint of anything" ;;
        *) CTL_OUTCOME="not comparable — the control never witnessed a change, so this crop is neither proved blind nor proved live" ;;
    esac
    echo "L-C: capture-path $CAPTURE — control moved \"$CTL_TITLE\" $CTL_FROM → ${CTL_NOW:-?} with the view held on ${CTL_VIEW:-?}"
    echo "     and the two crops are ${H_CTL_A:0:12} vs ${H_CTL_B:0:12} ($CTL_OUTCOME)"

    if [ "$CAPTURE" = live ]; then
        # The band is the assertion; the whole crop is corroboration. Reachable only
        # when the control just proved this crop can see a confirmed change.
        FRAMES=yes
        CLICK_FILES=" and $STEM-click-{before,after}.{png,txt} + $STEM-click-band-{before,after}.{png,txt}"
        PIXELS="evaluated, and passed"
        if [ "$H_BB" = "$H_BA" ]; then
            echo "L-C: the capture saw the control change but not the bar: band $BAND is byte-identical"
            echo "across a move the compositor reported and the bar's own log confirms. That is a missing"
            echo "repaint, not a blind instrument — nothing is published."
            KEEP_WORK=1
            exit 1
        fi
        if [ "$H_CB" = "$H_CA" ]; then
            echo "L-C: the whole-window crop is byte-identical even though its bar band changed — the two"
            echo "captures cannot both be true, so nothing is published."
            KEEP_WORK=1
            exit 1
        fi
        if [ "$PILL_AFTER" = none ]; then
            echo "the post-click bar band contains no accent pixel — no workspace is active in the frame the"
            echo "compositor says moved, so this is not a repaint, it is a missing subject. Nothing is published."
            KEEP_WORK=1
            exit 1
        fi
        EXPECT_DIR="$(nested_expected_direction "$WS_BEFORE" "$WS_AFTER")"
        MOVE="$(nested_pill_move_of "$PILL_BEFORE" "$PILL_AFTER" "$EXPECT_DIR")"
        case "$MOVE" in
            'ok '*) ;;
            *)
                echo "the active pill did not travel as the workspace did ($MOVE): before $PILL_BEFORE,"
                echo "after $PILL_AFTER, expected to move $EXPECT_DIR from $WS_BEFORE to $WS_AFTER."
                echo "A pill that changed in place is not a pill that followed the click — nothing is published."
                KEEP_WORK=1
                exit 1
                ;;
        esac
    else
        # No verdict about pixels is available, so none is implied by their silence:
        # a frame a blind instrument produced is not evidence about the subject. The
        # run records the verdict and the control's outcome in prose instead — the
        # rule is that a full sha256 appears only for a file this run published,
# because a digest of an artifact nobody can open proves nothing.
        FRAMES=no
        CLICK_FILES=" and $STEM-click-{before,after}.txt + $STEM-click-band-{before,after}.txt — logs only: the capture reported $CAPTURE, so the pixels of this run prove nothing either way"
        PIXELS="not evaluated — $CAPTURE"
        EXPECT_DIR="$(nested_expected_direction "$WS_BEFORE" "$WS_AFTER")"
        MOVE="not evaluated"
        echo "click frames withheld (capture-path $CAPTURE): this run publishes its log, not its pixels"
    fi
    # The control's own frames are never evidence about the bar — they calibrate the
    # instrument — so they are dropped either way and only their comparison survives,
    # in the L-C line of the log.
    rm -f "$WORK/$STEM-control-a.png" "$WORK/$STEM-control-b.png"
    [ "$FRAMES" = yes ] || rm -f "$WORK/$STEM-click-before.png" "$WORK/$STEM-click-after.png" \
        "$WORK/$STEM-click-band-before.png" "$WORK/$STEM-click-band-after.png"

    # The lines every click frame of this run carries, so no file claims less
    # than the run proved — and none claims more than the harness observed. The
    # pointer event itself is NOT observed: nothing taps the input device, so the
    # claim is the move the nested compositor reported after a user action.
    click_report() {
        # Counted again here, not reused from the boot phase: the click happens
        # after those frames, and an error line the bar logged while repainting
        # would otherwise be reported as zero.
        local errs_now libs_now
        errs_now=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
        if [ "$EXPECT_DAEMON" = 0 ]; then
            errs_now=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" |
                grep -av 'cattinum core: unavailable' | wc -l)
        fi
        libs_now=$(grep -acE "$LIB_PATTERN" "$PIDDIR/ui.log" 2>/dev/null || true)
        printf '%-28s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
        printf '%-28s %s\n' 'decisive check:' "hyprctl -j activeworkspace of instance $NESTED_IS reached id $CLICK_TARGET"
        printf '%-28s %s\n' 'L-B bar model:' "$WITNESS_BEFORE → $WITNESS_AFTER logged transitions of the bar's own state to workspace $CLICK_TARGET (ui.log, \"cattinum bar: workspace …\")"
        printf '%-28s %s\n' 'L-C capture-path:' "$CAPTURE — control moved \"$CTL_TITLE\" ws $CTL_FROM → ${CTL_NOW:-?} with the view left on ${CTL_VIEW:-?}; the two control crops are $CTL_OUTCOME"
        printf '%-28s %s\n' 'pixel layers:' "$PIXELS"
        printf '%-28s %s\n' 'workspace:' "$WS_BEFORE → $WS_AFTER (nested compositor, polled every 0.5 s)"
        printf '%-28s %s\n' 'observed:' "the nested compositor reported workspace $WS_AFTER after this harness waited for input from you"
        printf '%-28s %s\n' 'not observed:' "the pointer event itself — nothing taps the input device, so this run claims a user action moved the compositor, not that the action was a mouse button"
        printf '%-28s %s\n' 'binds:' "$BINDS_REGISTERED registered by the nested compositor, 0 declared in hypr/hyprland-nested.conf — no key in that session could move a workspace"
        printf '%-28s %s\n' 'nested cursor at move:' "${CURSOR:-unknown} (logical px of the nested output; the previous poll saw $CURSOR_PREV)"
        printf '%-28s %s\n' 'cursor over the band:' "${CURSOR_IN_BAND:-unknown} — recorded, not asserted: a 0.5 s poll can sample after the pointer has already left the bar"
        printf '%-28s %s\n' 'waited:' "${WAITED}s of ${CLICK_WAIT}s"
        printf '%-28s %s\n' 'frame source:' "the PARENT display ($PARENT_DISPLAY), cropped to the nested window — not the nested output the boot pair is taken from"
        printf '%-28s %s\n' 'crop:' "$CROP (parent px, verified equal to the nested output size)"
        printf '%-28s %s\n' 'bar band:' "$BAND (parent px) = $BAND_LOGICAL (nested logical px, from the nested compositor's own layers, reserved by the surface below it)"
        printf '%-28s %s\n' 'accent token:' "#$ACCENT, read from shell/Theme.qml"
        printf '%-28s %s\n' 'active pill before:' "$PILL_BEFORE ($COUNT_BEFORE accent px)"
        printf '%-28s %s\n' 'active pill after:' "$PILL_AFTER ($COUNT_AFTER accent px)"
        printf '%-28s %s\n' 'pill move:' "$MOVE (expected $EXPECT_DIR for $WS_BEFORE → $WS_AFTER)"
        printf '%-28s %s\n' 'pill bbox caveat:' "the box is the union of every accent pixel inside the band; .tray-item.attention is accent too, and a tray item in attention would widen it and fail this run closed rather than pass it"
        printf '%-28s %s\n' 'window state:' "mapped, visible and on parent workspace $PARENT_WS at both captures (read_subject, run twice)"
        printf '%-28s %s\n' 'grim tries:' "before $TRIES_BEFORE, after $TRIES_AFTER"
        printf '%-28s %s\n' 'ui error lines:' "$errs_now"
        printf '%-28s %s\n' 'library diagnostics:' "$libs_now"
        printf '%-28s %s\n' 'frames published:' "$FRAMES — with no, this file lists no digests: the frames were measured to grade the instrument, then withheld"
        printf '%-28s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
    }
    for state in click-before click-after; do
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            if [ "$FRAMES" = yes ]; then
                printf '%-28s %s\n' 'sha256 click-before:' "$H_CB"
                printf '%-28s %s\n' 'sha256 click-after:' "$H_CA"
                printf '%-28s %s\n' 'sha256 bar-band before:' "$H_BB"
                printf '%-28s %s\n' 'sha256 bar-band after:' "$H_BA"
            else
                printf '%-28s %s\n' 'digests withheld:' "the four click frames were measured and dropped; a full sha256 belongs to a file this run published, and these describe a capture the L-C control called $CAPTURE"
            fi
            click_report
        } > "$WORK/$STEM-$state.txt"
    done
    for state in click-band-before click-band-after; do
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            if [ "$FRAMES" = yes ]; then
                printf '%-28s %s\n' 'sha256 bar-band before:' "$H_BB"
                printf '%-28s %s\n' 'sha256 bar-band after:' "$H_BA"
            else
                printf '%-28s %s\n' 'digests withheld:' "the two band frames were measured and dropped — capture-path $CAPTURE, so their equality says nothing about the bar"
            fi
            printf '%-28s %s\n' 'this frame is:' "the bar band alone, from the same run as $STEM-click-{before,after}"
            click_report
        } > "$WORK/$STEM-$state.txt"
    done
    echo "click measured: workspace $WS_BEFORE → $WS_AFTER after ${WAITED}s, bar model reached $CLICK_TARGET ($WITNESS_BEFORE → $WITNESS_AFTER witness lines), capture-path $CAPTURE, pill $PILL_BEFORE → $PILL_AFTER ($MOVE)"
fi

# The repaint contract, graded without a single pixel. The defect this
# mode exists for: the bar's model logged `workspace 3 -> 2` and the UI process
# never emitted another wl_surface.commit for the rest of its life. Layers:
#
#   W1 model   — the log carries the bar's own transition line to the target.
#   W2 widget  — the log carries the property read back from the widget inside
#                the process (class of the pill of the target id, clock label).
#   W3 commit  — the bar's own surface submitted a frame after that line, on a
#                client whose idle window committed nothing.
#
# The move here is caused by this harness (hyprctl into our own nested instance),
# so unlike CATTINUM_NESTED_CLICK_WAIT this mode says nothing about a pointer and
# needs none: it asks only whether a state change repaints the bar.
if [ "${CATTINUM_NESTED_REPAINT:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl"; exit 1; }
    BAR_HEIGHT="$(grep -oE 'barHeight: *[0-9]+' "$REPO/shell/Theme.qml" | grep -oE '[0-9]+$')"
    [ -n "$BAR_HEIGHT" ] || { echo "no barHeight token — the bar surface cannot be named"; exit 1; }

    ws_now="$(nested_active_id_of "$(hyprctl -i "$NESTED_IS" -j activeworkspace 2>/dev/null)")"
    [ -n "$ws_now" ] || { echo "repaint mode: cannot read the nested active workspace"; exit 1; }
    if [ "$ws_now" = "$REPAINT_TARGET" ]; then
        echo "repaint mode: the session already sits on $REPAINT_TARGET — a dispatch could not show a transition"
        exit 1
    fi

    SURFACE="$(nested_ui_bar_surface "$(cat "$PIDDIR/ui.log" 2>/dev/null)" "$BAR_HEIGHT")"
    [ -n "$SURFACE" ] || {
        echo "W3: no layer surface reserves $BAR_HEIGHT px — the bar is not in the compositor's layers at all"
        KEEP_WORK=1
        exit 1
    }

    # The idle baseline: with the tick frozen nothing inside the bar changes, so
    # a client that still commits in this window is repainting on its own account
    # and no later commit can be credited to the event (measured 2026-11-28:
    # 0 commits across 4 idle seconds, 2 within 19 ms of the dispatch).
    idle_start_lines="$(wc -l < "$PIDDIR/ui.log")"
    sleep 4
    idle_window="$(tail -n +$(( idle_start_lines + 1 )) "$PIDDIR/ui.log")"
    idle_bar_commits="$(nested_ui_surface_commits_of "$idle_window" "$SURFACE")"

    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.focus({ workspace = $REPAINT_TARGET })" >/dev/null 2>&1 || {
        echo "repaint mode: the nested instance refused the dispatch"; exit 1; }

    rep_deadline=$(( SECONDS + 20 ))
    rep_w1=""
    while [ "$SECONDS" -lt "$rep_deadline" ]; do
        ui_log_now="$(cat "$PIDDIR/ui.log" 2>/dev/null)"
        if [ "$(nested_bar_witness_count "$ui_log_now" "$REPAINT_TARGET")" -gt 0 ]; then
            rep_w1=yes
            break
        fi
        sleep 1
    done
    if [ -z "$rep_w1" ]; then
        echo "W1: no \"cattinum bar: workspace $ws_now -> $REPAINT_TARGET\" line within 20 s of the dispatch"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    REP_MARKER="cattinum bar: workspace $ws_now -> $REPAINT_TARGET"
    # the frame lands within one display interval of the write; 3 s of grace
    sleep 3
    ui_log_now="$(cat "$PIDDIR/ui.log" 2>/dev/null)"

    if ! printf '%s' "$ui_log_now" | grep -qE "cattinum bar-widget: pill-$REPAINT_TARGET "; then
        echo "W2: the model reached $REPAINT_TARGET but the bar logged no widget readback at all —"
        echo "    the witness never ran, which is the harness's failure, not the strip's"
        grep -a 'cattinum bar' "$PIDDIR/ui.log" | tail -10
        KEEP_WORK=1
        exit 1
    fi
    W2_LINE="$(printf '%s' "$ui_log_now" | grep -aE "cattinum bar-widget: pill-$REPAINT_TARGET " | tail -1)"
    case "$W2_LINE" in
        *absent*)
            echo "W2: the strip named no pill for $REPAINT_TARGET — the widget never received the id"
            echo "     $W2_LINE"
            KEEP_WORK=1
            exit 1
            ;;
        *"active=true"*) ;;
        *)
            echo "W2: the pill of $REPAINT_TARGET exists but is not the active one — the class write did not land"
            echo "     $W2_LINE"
            KEEP_WORK=1
            exit 1
            ;;
    esac
    W2_CLOCK=""
    case "$W2_LINE" in
        *' clock="'[0-9][0-9]":"[0-9][0-9]'"')
            W2_CLOCK="$(printf '%s' "$W2_LINE" | sed -n 's/.*clock="\([^"]*\)".*/\1/p')" ;;
        *)
            echo "W2: the witness carried no clock reading — the label property is not what the view set"
            KEEP_WORK=1
            exit 1
            ;;
    esac

    if [ "${idle_bar_commits:-0}" -ne 0 ]; then
        echo "W3: the bar committed $idle_bar_commits time(s) across a 4 s idle window with the tick frozen —"
        echo "     something repaints on its own account, so no later commit can be credited to the event"
        KEEP_WORK=1
        exit 1
    fi
    rep_after="$(nested_ui_surface_commits_after "$ui_log_now" "$SURFACE" "$REP_MARKER")"
    if [ "$rep_after" = "-1" ]; then
        echo "W3: the transcript does not order after the W1 line — nothing can be graded"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$rep_after" -le 0 ]; then
        echo "W3: the model logged and the widget read back, but wl_surface#$SURFACE committed nothing after"
        echo "     the W1 line — the defect of the handoff run is still alive; nothing is published"
        KEEP_WORK=1
        exit 1
    fi
    DAM_EVENT="$(nested_ui_frame_damages "$ui_log_now" "$SURFACE")"
    REP_TITLE_WITNESS=no
    if printf '%s' "$ui_log_now" | grep -aq 'cattinum bar: title '; then
        REP_TITLE_WITNESS=yes
    fi
    N_ALL="$(nested_ui_commits "$ui_log_now")"

    {
        printf 'evidence %s — repaint\n' "$STEM"
        printf '%-28s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
        printf '%-28s %s\n' 'mode:' "CATTINUM_NESTED_REPAINT — the harness dispatched this move, NOT a pointer (contrast the click contract)"
        printf '%-28s %s\n' 'dispatch:' "hyprctl -i $NESTED_IS dispatch hl.dsp.focus workspace $ws_now → $REPAINT_TARGET"
        printf '%-28s %s\n' 'tick:' "CATTINUM_UI_TICK_MS=$REPAINT_TICK — the slow refresh is frozen so only the event can author a frame"
        printf '%-28s %s\n' 'W1 model:' "yes — $REP_MARKER (ui.log)"
        printf '%-28s %s\n' 'W1 title:' "$REP_TITLE_WITNESS — a title transition line in the same log"
        printf '%-28s %s\n' 'W2 widget:' "$W2_LINE (properties read back from the widget in the UI process)"
        printf '%-28s %s\n' 'W2 clock:' "$W2_CLOCK — read from the label node, not re-derived from the clock"
        printf '%-28s %s\n' 'W3 bar surface:' "wl_surface#$SURFACE, named by its own set_exclusive_zone($BAR_HEIGHT) — the height the token sheet gives the bar"
        printf '%-28s %s\n' 'W3 idle:' "$idle_bar_commits commit(s) on that surface across the 4 s window before the dispatch"
        printf '%-28s %s\n' 'W3 commits:' "$rep_after commit(s) on wl_surface#$SURFACE after the W1 line, same interleaved stream"
        printf '%-28s %s\n' 'W3 event frame:' "$(printf '%s' "$DAM_EVENT" | tr '\n' ' ') — the damage the newest submitted frame carries"
        printf '%-28s %s\n' 'commits total:' "$N_ALL outgoing commit(s) of any interface in this stream"
        printf '%-28s %s\n' 'pixels:' "not evaluated — the screencopy of the nested window is stale on its own account (see the click-path notes above), so this contract is the transcript's"
        printf '%-28s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
    } > "$WORK/$STEM-repaint.txt"
    echo "repaint measured: W1 yes, W2 pill-$REPAINT_TARGET active, W3 $rep_after commit(s) after the model line on wl_surface#$SURFACE (idle baseline $idle_bar_commits)"
fi

# The panel contract. One panel (syspanel) of the SAME bar run, photographed
# in three states the enter animation is designed to separate: closed (never
# toggled), mid (grabbed while the lengthened tween is in flight → translucent and
# offset), open (settled). The frames are the whole nested output, as in the
# without-bar/with-bar pair — a gross surface appearing is exactly the change that
# path was shown to record, and this run needs no pointer.
#
# Two things make a sha claim honest here rather than a coincidence of timing:
#   * the decisive witness is the UI's own log — "cattinum panel: open syspanel" only
#     appears when the request reached the registry (spec §3.1), so an open
#     frame is credited to the code path, not to a stray surface;
#   * the three digests are asserted pairwise distinct, and the run fails closed
#     otherwise — a frame the compositor did not paint differently is not a state.
# Escape and click-outside (§9) are Human AC: this mode is headless and never
# presses a key, so their verdict is recorded as "to be observed", not asserted.
if [ "${CATTINUM_NESTED_PANEL:-0}" = "1" ]; then
    PANEL_NAME="syspanel"
    # The grab windows, in seconds, scaled to the lengthened enter: mid lands at
    # about a third of the way through (clearly in flight), open after the tween
    # has certainly settled. Fractional sleep is why these are computed, not typed.
    mid_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/3000}')"
    settle_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/1000 + 1}')"
    PANEL_OPEN_BEFORE="$(grep -ac "cattinum panel: open $PANEL_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    PANEL_OPEN_BEFORE="${PANEL_OPEN_BEFORE:-0}"

    grim "$WORK/$STEM-closed.png" || { echo "panel mode: grim on the closed state failed"; exit 1; }
    # Corroboration sampled around the toggle (the decisive witness is the log
    # line): how many layer surfaces the compositor attributes to our namespace. A
    # panel mapping adds one, so the count moves from closed to open. A tolerant
    # token count — this harness has no fixture for the surface↔geometry pairing.
    PANEL_SURF_BEFORE="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$PANEL_NAME" >/dev/null 2>&1; then
        echo "panel mode: 'qs ipc --any-display call cattinum togglePanel $PANEL_NAME' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        exit 1
    fi
    sleep "$mid_s"
    grim "$WORK/$STEM-mid.png" || { echo "panel mode: grim on the mid-enter state failed"; exit 1; }
    sleep "$settle_s"
    grim "$WORK/$STEM-open.png" || { echo "panel mode: grim on the open state failed"; exit 1; }
    PANEL_SURF_AFTER="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"

    H_PC=$(sha256sum "$WORK/$STEM-closed.png" | cut -d' ' -f1)
    H_PM=$(sha256sum "$WORK/$STEM-mid.png" | cut -d' ' -f1)
    H_PO=$(sha256sum "$WORK/$STEM-open.png" | cut -d' ' -f1)
    PANEL_OPEN_AFTER="$(grep -ac "cattinum panel: open $PANEL_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    PANEL_OPEN_AFTER="${PANEL_OPEN_AFTER:-0}"

    if [ "$PANEL_OPEN_AFTER" -le "$PANEL_OPEN_BEFORE" ]; then
        echo "panel mode: the compositor request never logged 'cattinum panel: open $PANEL_NAME' — the"
        echo "          registry did not take the slot, so an open frame here would be a coincidence."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_PC" = "$H_PM" ] || [ "$H_PM" = "$H_PO" ] || [ "$H_PC" = "$H_PO" ]; then
        echo "panel mode: the three states are not three distinct frames"
        echo "          closed=$H_PC mid=$H_PM open=$H_PO"
        echo "          (identical digests mean the capture saw no difference — the enter animation did"
        echo "           not reach the pixels, or the grab landed outside the tween; nothing published)"
        KEEP_WORK=1
        exit 1
    fi
    # Re-graded here, after the toggle: an error the UI logged while opening a panel
    # must not be hidden by the count taken before it happened.
    PANEL_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$PANEL_ERRS" -ne 0 ]; then
        echo "panel mode: the UI logged $PANEL_ERRS error line(s) across the open —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in closed mid open; do
        case "$state" in
            closed) h="$H_PC" ;;
            mid)    h="$H_PM" ;;
            open)   h="$H_PO" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'panel:' "$PANEL_NAME, one panel across all three states"
            printf '%-24s %s\n' 'sha256 panel-closed:' "$H_PC"
            printf '%-24s %s\n' 'sha256 panel-mid:' "$H_PM"
            printf '%-24s %s\n' 'sha256 panel-open:' "$H_PO"
            printf '%-24s %s\n' 'three states differ:' "yes (pairwise distinct, asserted)"
            printf '%-24s %s\n' 'enter animation:' "CATTINUM_PANEL_ENTER_MS=$CATTINUM_PANEL_ENTER_MS — mid grabbed ~${mid_s}s, open after ~${settle_s}s"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open $PANEL_NAME' in ui.log ($PANEL_OPEN_BEFORE → $PANEL_OPEN_AFTER) — the toggle reached the registry, not a stray surface"
            printf '%-24s %s\n' 'compositor surfaces:' "cattinum layer surfaces $PANEL_SURF_BEFORE (closed) → $PANEL_SURF_AFTER (open) — corroboration only, the log line is decisive"
            printf '%-24s %s\n' 'keyboard §9 (Escape):' "ON_DEMAND keymode, recorded not asserted — this run never presses a key; judge whether Escape closes the panel while holding the session"
            printf '%-24s %s\n' 'keyboard §9 (click-out):' "focused-client → closeAll is wired; a click on this instance's own wallpaper may not refocus, so observe whether an outside click closes it"
            printf '%-24s %s\n' 'ui error lines:' "$PANEL_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "panel measured: $PANEL_NAME open via registry ($PANEL_OPEN_BEFORE → $PANEL_OPEN_AFTER witness lines); three distinct frames closed/mid/open, cattinum surfaces $PANEL_SURF_BEFORE → $PANEL_SURF_AFTER"
fi

# The quickactions surface contract. The panel is toggled through the registry door
# (`qs ipc --any-display call cattinum togglePanel quickactions`, never a stray visible=true) and
# photographed in three states: closed, open (settled), and restored after a close. Two
# things make the sha claim honest rather than a timing coincidence:
#   * the decisive witness is the UI's own log — "cattinum panel: open quickactions" and
#     "... close quickactions" only appear when the request reached the registry
#     (spec §3.1), so an open/restored frame is credited to the code path;
#   * with the bar clock frozen, `closed` and `restored` are asserted byte-IDENTICAL (the
#     surface returns to its resting state — a leak or a panel that never fully hid shows
#     up here), while `open` differs from both by the card that painted.
# This run is headless: it never presses a key and injects no pointer, so hover,
# focus-visible, keyboard and the aesthetic read stay Human AC (§11 of the brief).
# The reduced-motion contract. `CATTINUM_REDUCED_MOTION=1` and both lengthened
# durations are exported in the preamble above, before the UI starts, so `Theme.qml` reads
# them once and every duration becomes 0. The machine witness is that motion is *absent*, not
# merely short:
#   * a panel's first photographable frame already equals its settled frame — under the
#     default 160 ms enter those two frames differ (that is the panel mode's whole contract);
#   * the OSD leaves on the frame its deadline fires: the post-deadline grab equals the
#     control, so there is no ramp and no plate mounted at zero opacity.
# The hover ramp is a Behavior duration on the same flag (`Theme.hoverMs`). A nested frame
# cannot see a hover, so that half is graded by reading Theme.qml itself — not here.
if [ "${CATTINUM_NESTED_REDUCED_MOTION:-0}" = "1" ]; then
    # The panel chosen for the byte comparison is the calendar, not the syspanel: the
    # syspanel paints a live feed (CPU %, net throughput, history bars), so two of its
    # frames differ with or without motion and the equality below would grade the feed.
    # The calendar is date arithmetic under the frozen tick — the calendar scene already
    # relies on its closed↔restored byte-equality.
    RM_NAME="calendar"
    osd_quiesce() {
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum hideOsd >/dev/null 2>&1; then
            echo "reduced-motion mode: 'qs ipc --any-display call cattinum hideOsd' did not reach the UI"
            KEEP_WORK=1
            exit 1
        fi
        sleep 0.4
    }
    osd_quiesce
    grim "$WORK/$STEM-rm-base.png" || { echo "reduced-motion mode: grim on the control frame failed"; KEEP_WORK=1; exit 1; }

    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$RM_NAME" >/dev/null 2>&1; then
        echo "reduced-motion mode: 'qs ipc call cattinum togglePanel $RM_NAME' did not reach the UI"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    # The same instant the panel mode grabs its mid frame — one third of the lengthened
    # enter, after the window has certainly mapped. Earlier than this the two frames would
    # differ because the panel had not painted yet, which is not the claim being graded.
    RM_EARLY_S="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/3000}')"
    sleep "$RM_EARLY_S"
    grim "$WORK/$STEM-rm-panel-early.png" || { echo "reduced-motion mode: grim on the early panel frame failed"; KEEP_WORK=1; exit 1; }
    sleep 2
    grim "$WORK/$STEM-rm-panel-settled.png" || { echo "reduced-motion mode: grim on the settled panel frame failed"; KEEP_WORK=1; exit 1; }
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$RM_NAME" >/dev/null 2>&1; then
        echo "reduced-motion mode: the second toggle (close) did not reach the UI"
        KEEP_WORK=1
        exit 1
    fi
    sleep 1

    # The OSD keeps its 1500 ms window under the preference — the preference is about
    # motion, not about when a transient hides. With CATTINUM_EXIT_MS=4000 an animated
    # plate would still be on screen at this grab (its ramp ends at 5.5 s); under the
    # preference it cleared the moment the deadline fired.
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum osd volume >/dev/null 2>&1; then
        echo "reduced-motion mode: the osd preview request did not reach the UI"
        KEEP_WORK=1
        exit 1
    fi
    sleep 1
    grim "$WORK/$STEM-rm-osd.png" || { echo "reduced-motion mode: grim on the OSD frame failed"; KEEP_WORK=1; exit 1; }
    sleep 2
    osd_quiesce
    grim "$WORK/$STEM-rm-osd-gone.png" || { echo "reduced-motion mode: grim on the post-deadline frame failed"; KEEP_WORK=1; exit 1; }

    H_RB=$(sha256sum "$WORK/$STEM-rm-base.png" | cut -d' ' -f1)
    H_RE=$(sha256sum "$WORK/$STEM-rm-panel-early.png" | cut -d' ' -f1)
    H_RS=$(sha256sum "$WORK/$STEM-rm-panel-settled.png" | cut -d' ' -f1)
    H_RO=$(sha256sum "$WORK/$STEM-rm-osd.png" | cut -d' ' -f1)
    H_RG=$(sha256sum "$WORK/$STEM-rm-osd-gone.png" | cut -d' ' -f1)
    if [ "$H_RE" != "$H_RS" ]; then
        echo "reduced-motion mode: the $RM_NAME panel still animates in — early=$H_RE settled=$H_RS."
        echo "          CATTINUM_REDUCED_MOTION did not reach Theme.qml, so the durations are not 0"
        echo "          the final frame at once; nothing published."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_RE" = "$H_RB" ]; then
        echo "reduced-motion mode: the instant panel frame is the control frame — the panel never painted."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_RO" = "$H_RB" ]; then
        echo "reduced-motion mode: the OSD never painted (osd=$H_RO base=$H_RB) — the preview seam is dead."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_RG" != "$H_RB" ]; then
        echo "reduced-motion mode: a surface survived the deadline (gone=$H_RG base=$H_RB) —"
        echo "          reduced motion must clear synchronously, it must not grow a ramp."
        KEEP_WORK=1
        exit 1
    fi
    RM_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$RM_ERRS" -ne 0 ]; then
        echo "reduced-motion mode: the UI logged $RM_ERRS error line(s) —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in base panel-early panel-settled osd osd-gone; do
        case "$state" in
            base)          h="$H_RB" ;;
            panel-early)   h="$H_RE" ;;
            panel-settled) h="$H_RS" ;;
            osd)           h="$H_RO" ;;
            osd-gone)      h="$H_RG" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'reduced motion:' "CATTINUM_REDUCED_MOTION=1 exported before the UI launched; Theme.qml reads it once"
            printf '%-24s %s\n' 'state of this frame:' "$state"
            printf '%-24s %s\n' 'sha256 rm-base:' "$H_RB"
            printf '%-24s %s\n' 'sha256 rm-panel-early:' "$H_RE"
            printf '%-24s %s\n' 'sha256 rm-panel-settled:' "$H_RS"
            printf '%-24s %s\n' 'sha256 rm-osd:' "$H_RO"
            printf '%-24s %s\n' 'sha256 rm-osd-gone:' "$H_RG"
            printf '%-24s %s\n' 'panel enter instant:' "rm-panel-early (at ${RM_EARLY_S}s of CATTINUM_PANEL_ENTER_MS=$CATTINUM_PANEL_ENTER_MS) == rm-panel-settled and != rm-base (asserted) — the enter landed on the first frame"
            printf '%-24s %s\n' 'osd exit instant:' "rm-osd != rm-base and rm-osd-gone == rm-base (asserted) — the hide is synchronous, no ramp and no ghost plate"
            printf '%-24s %s\n' 'clock frozen:' "CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS — the byte comparisons have one author each"
            printf '%-24s %s\n' 'ui error lines:' "$RM_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-rm-$state.txt"
    done
    echo "reduced-motion measured: panel early == settled (instant enter, $H_RE), OSD painted ($H_RO) then gone == base ($H_RG); ui error lines: $RM_ERRS"
fi

if [ "${CATTINUM_NESTED_QUICKACTIONS:-0}" = "1" ]; then
    QA_NAME="quickactions"
    settle_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/1000 + 1}')"
    QA_OPEN_BEFORE="$(grep -ac "cattinum panel: open $QA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    QA_OPEN_BEFORE="${QA_OPEN_BEFORE:-0}"
    QA_CLOSE_BEFORE="$(grep -ac "cattinum panel: close $QA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    QA_CLOSE_BEFORE="${QA_CLOSE_BEFORE:-0}"

    grim "$WORK/$STEM-qa-closed.png" || { echo "quickactions mode: grim on the closed state failed"; KEEP_WORK=1; exit 1; }
    QA_SURF_BEFORE="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$QA_NAME" >/dev/null 2>&1; then
        echo "quickactions mode: 'qs ipc --any-display call cattinum togglePanel $QA_NAME' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    grim "$WORK/$STEM-qa-open.png" || { echo "quickactions mode: grim on the open state failed"; KEEP_WORK=1; exit 1; }
    QA_SURF_MID="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    # Close it back down through the same door and settle, so `restored` proves the surface
    # returns to its resting pixels rather than leaving a half-hidden window behind.
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$QA_NAME" >/dev/null 2>&1; then
        echo "quickactions mode: the second toggle (close) did not reach the UI on the private bus"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    grim "$WORK/$STEM-qa-restored.png" || { echo "quickactions mode: grim on the restored state failed"; KEEP_WORK=1; exit 1; }
    QA_SURF_AFTER="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"

    H_QC=$(sha256sum "$WORK/$STEM-qa-closed.png" | cut -d' ' -f1)
    H_QO=$(sha256sum "$WORK/$STEM-qa-open.png" | cut -d' ' -f1)
    H_QR=$(sha256sum "$WORK/$STEM-qa-restored.png" | cut -d' ' -f1)
    QA_OPEN_AFTER="$(grep -ac "cattinum panel: open $QA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    QA_OPEN_AFTER="${QA_OPEN_AFTER:-0}"
    QA_CLOSE_AFTER="$(grep -ac "cattinum panel: close $QA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    QA_CLOSE_AFTER="${QA_CLOSE_AFTER:-0}"

    if [ "$QA_OPEN_AFTER" -le "$QA_OPEN_BEFORE" ]; then
        echo "quickactions mode: the compositor request never logged 'cattinum panel: open $QA_NAME' — the"
        echo "          registry did not take the slot, so an open frame here would be a coincidence."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$QA_CLOSE_AFTER" -le "$QA_CLOSE_BEFORE" ]; then
        echo "quickactions mode: no 'cattinum panel: close $QA_NAME' witness appeared — the panel never"
        echo "          returned through the registry, so `restored` cannot be credited to a real close."
        KEEP_WORK=1
        exit 1
    fi
    # The open state must visibly differ from the resting surface, or the capture saw nothing.
    if [ "$H_QC" = "$H_QO" ]; then
        echo "quickactions mode: the open frame equals the closed frame (closed=$H_QC open=$H_QO)"
        echo "          (identical digests mean the panel never painted — nothing published)"
        KEEP_WORK=1
        exit 1
    fi
    # Surface returns to its resting pixels: with the clock frozen, a leaked window or a
    # panel that did not fully hide would leave `restored` differing from `closed`.
    if [ "$H_QC" != "$H_QR" ]; then
        echo "quickactions mode: the restored frame differs from closed (closed=$H_QC restored=$H_QR)"
        echo "          (the surface did not return to its resting state — a panel/timer leak?)"
        KEEP_WORK=1
        exit 1
    fi
    QA_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$QA_ERRS" -ne 0 ]; then
        echo "quickactions mode: the UI logged $QA_ERRS error line(s) across the open/close —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in closed open restored; do
        case "$state" in
            closed)   h="$H_QC" ;;
            open)     h="$H_QO" ;;
            restored) h="$H_QR" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'panel:' "$QA_NAME, one panel across closed/open/restored"
            printf '%-24s %s\n' 'sha256 qa-closed:' "$H_QC"
            printf '%-24s %s\n' 'sha256 qa-open:' "$H_QO"
            printf '%-24s %s\n' 'sha256 qa-restored:' "$H_QR"
            printf '%-24s %s\n' 'open differs from closed:' "yes (asserted)"
            printf '%-24s %s\n' 'restored equals closed:' "yes (surface returns to resting pixels, clock frozen)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open/close $QA_NAME' in ui.log (open $QA_OPEN_BEFORE → $QA_OPEN_AFTER, close $QA_CLOSE_BEFORE → $QA_CLOSE_AFTER) — the toggle reached the registry, not a stray surface"
            printf '%-24s %s\n' 'compositor surfaces:' "cattinum layer surfaces $QA_SURF_BEFORE (closed) → $QA_SURF_MID (open) → $QA_SURF_AFTER (restored) — corroboration only, the log lines are decisive"
            printf '%-24s %s\n' 'clock frozen:' "CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS — closed/restored are byte-comparable; the diff is the card, not a ticking clock"
            printf '%-24s %s\n' 'lifecycle note:' "nested proves the surface paints and leaves via the registry; that the refresh timer is start/stop-scoped to open/close is proven by the shell panel lifecycle log lines above, not by a frame"
            printf '%-24s %s\n' 'hover/focus (Human AC):' "this run is headless — it never presses a key or injects a pointer; judge hover/pressed/focus-visible and the on/off reading on the live session"
            printf '%-24s %s\n' 'ui error lines:' "$QA_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-qa-$state.txt"
    done
    echo "quickactions measured: $QA_NAME open+close via registry (open $QA_OPEN_BEFORE→$QA_OPEN_AFTER, close $QA_CLOSE_BEFORE→$QA_CLOSE_AFTER); open differs from closed, restored==closed, surfaces $QA_SURF_BEFORE→$QA_SURF_MID→$QA_SURF_AFTER"
fi

# The overview contract. The fullscreen surface is toggled through the registry door and
# photographed five ways — closed, open, restored, re-opened, focused — and every claim below has its
# own witness:
#   * the frames: closed ≠ open (the sheet painted), restored == closed (nothing leaked, the desktop
#     is back — §C of the task), and re-open == open (an unchanged desktop publishes one grid, not a
#     stale or a drifting one);
#   * the compositor: `cattinum-overview` is absent from the layer dump while closed and sits on
#     level 3 (overlay) while open, so the surface is credited to the layershell rather than to a
#     stray window — and it is absent again after both closes, including the close that follows a
#     live rebuild, which is where an orphaned overview would be caught;
#   * the model: one `cattinum overview: rebuild` line per open of an unchanged desktop, then a
#     larger count across a real focus change. That pair is the only way AC-10 can be measured at
#     all: a gate that publishes nothing would also pass a "frames never change" check.
# The grid needs more than one workspace to show anything, so the fixture moves the one nested window
# to a second workspace and brings the view back: the occupied card, the empty card and the active
# mark then all exist in one frame, each caused by this harness and read back from the compositor.
# Headless as every other mode: Escape is logged as Human AC, never pressed here.
if [ "${CATTINUM_NESTED_OVERVIEW:-0}" = "1" ]; then
    OV_NAME="overview"
    settle_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/1000 + 1}')"
    OV_BASE="$(nested_active_id_of "$(hyprctl -i "$NESTED_IS" -j activeworkspace 2>/dev/null)")"
    OV_BASE="${OV_BASE:-1}"
    OV_OTHER=$(( OV_BASE + 1 ))

    OV_OPEN_BEFORE="$(grep -ac "cattinum panel: open $OV_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    OV_OPEN_BEFORE="${OV_OPEN_BEFORE:-0}"
    OV_CLOSE_BEFORE="$(grep -ac "cattinum panel: close $OV_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    OV_CLOSE_BEFORE="${OV_CLOSE_BEFORE:-0}"
    OV_REBUILD_BEFORE="$(grep -ac "cattinum overview: rebuild" "$PIDDIR/ui.log" 2>/dev/null || true)"
    OV_REBUILD_BEFORE="${OV_REBUILD_BEFORE:-0}"

    # The fixture, on our own instance, read back before it is believed. This compositor answers
    # `dispatch` through the Lua registry (a stock name comes back `expected a dispatcher (e.g.
    # hl.dsp.window.close()) or a lua function`, measured 2026-12-05), so the scene uses the same
    # dispatchers the click control at L-A has already proven here: `hl.dsp.window.move` moves the
    # *focused* client without the view following it. The view therefore goes to the client first —
    # measured on 2026-11-27 that a move with nothing focused prints `ok` and moves nothing.
    # Outcome: `$OV_OTHER` holds the window and `$OV_BASE` stays empty *and active*, which Hyprland
    # never destroys, so one frame carries an occupied card, an empty card and the active mark —
    # each caused by this harness and read back from the compositor.
    OV_TITLE="cattinum-evidence"
    OV_CLIENT_WS="$(nested_workspace_id_of "$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" "$OV_TITLE")")"
    if [ -z "${OV_CLIENT_WS:-}" ]; then
        echo "overview mode: no \"$OV_TITLE\" client on the nested instance — there is no window to make a card from"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$OV_CLIENT_WS" != "$OV_BASE" ]; then
        echo "overview mode: the fixture needs the client and the view on one workspace (client on $OV_CLIENT_WS,"
        echo "          view on $OV_BASE); otherwise the move would act on whatever else is focused."
        KEEP_WORK=1
        exit 1
    fi
    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.window.move({ workspace = $OV_OTHER })" >/dev/null 2>&1 \
        || { echo "overview mode: the fixture dispatch hl.dsp.window.move to workspace $OV_OTHER failed"; KEEP_WORK=1; exit 1; }
    sleep 2
    # Measured 2026-12-05 on this nested instance: the move carries the view with it, which leaves
    # `$OV_BASE` empty *and inactive* — and an inactive empty workspace is destroyed, so the grid
    # would show one card. Focusing back is therefore part of the fixture, not a nicety: it creates
    # the empty-and-active workspace the scene is about, and the read-back refuses a fixture where
    # the view never came back.
    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.focus({ workspace = $OV_BASE })" >/dev/null 2>&1 \
        || { echo "overview mode: returning the view to workspace $OV_BASE failed"; KEEP_WORK=1; exit 1; }
    sleep 1
    OV_WIN_WS="$(nested_workspace_id_of "$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" "$OV_TITLE")")"
    OV_VIEW_WS="$(nested_active_id_of "$(hyprctl -i "$NESTED_IS" -j activeworkspace 2>/dev/null)")"
    OV_WS_LIST="$(hyprctl -i "$NESTED_IS" -j workspaces 2>/dev/null)"
    # Special workspaces carry a negative id; the overview hides them, so the count does too.
    OV_WS_COUNT="$(printf '%s' "$OV_WS_LIST" | tr -d ' \n' | grep -o '"id":[0-9-]*' | grep -cv ':-')"
    if [ "${OV_VIEW_WS:-none}" != "$OV_BASE" ]; then
        echo "overview mode: the view sits on ${OV_VIEW_WS:-nothing}, not $OV_BASE — the frame's active mark would"
        echo "          belong to a workspace this scene never arranged."
        KEEP_WORK=1
        exit 1
    fi
    if [ "${OV_WIN_WS:-none}" != "$OV_OTHER" ]; then
        echo "overview mode: the fixture moved no window — \"$OV_TITLE\" sits on ${OV_WIN_WS:-nothing} while the frame"
        echo "          is meant to show $OV_OTHER occupied and $OV_BASE empty and active."
        KEEP_WORK=1
        exit 1
    fi
    if [ "${OV_WS_COUNT:-0}" -lt 2 ]; then
        echo "overview mode: the compositor lists $OV_WS_COUNT workspace(s) after the fixture — an empty"
        echo "          workspace is the subject of one card, so without a second one the frame proves nothing."
        KEEP_WORK=1
        exit 1
    fi

    grim "$WORK/$STEM-ov-closed.png" || { echo "overview mode: grim on the closed state failed"; KEEP_WORK=1; exit 1; }
    OV_LEVELS_CLOSED="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" "cattinum-$OV_NAME" | sort -u | tr '\n' ' ')"
    if [ -n "${OV_LEVELS_CLOSED// /}" ]; then
        echo "overview mode: the closed state already reports the surface on level(s) [$OV_LEVELS_CLOSED] —"
        echo "          a mapped overview behind a closed desktop is the orphan the task forbids."
        KEEP_WORK=1
        exit 1
    fi
    # The door, addressed by the pid this run recorded (L1: only what this script started).
    # `qs ipc --any-display` cannot reach the shell at all — the config is not under an XDG config
    # directory, so the client answers `Could not find "default" config directory or shell.qml in
    # any valid config path.` and exits 0 (measured 2026-12-05, and it is the reason the toggle
    # below never logged). Addressing by config path would additionally match a *different*
    # session's instance, which is exactly what the nested run exists to avoid.
    nested_ipc() {
        DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" \
            qs ipc --pid "$(cat "$PIDDIR/ui.pid" 2>/dev/null || echo 0)" call cattinum "$@" 2>&1
    }
    # Which processes this run still owns, read from the pids it recorded (L1). A failure line that
    # cannot say whether the compositor outlived the call is a guess dressed up as a measurement.
    # `ps` rather than `kill -0`: this only ever looks, and the harness must not hold a signalling
    # form that a later edit could turn into one.
    nested_alive() {
        local p out=""
        for p in hyprland ui core dbus; do
            [ -n "$(ps -o stat= -p "$(cat "$PIDDIR/$p.pid" 2>/dev/null || true)" 2>/dev/null)" ] \
                && out="$out $p"
        done
        printf '%s' "${out# }"
    }
    # One toggle, with the process set read on both sides of it.
    ov_toggle() {
        local pre post reply
        pre="$(nested_alive)"
        reply="$(nested_ipc togglePanel "$OV_NAME")"
        post="$(nested_alive)"
        if [ "$pre" != "$post" ]; then
            echo "overview mode: a process of this run died on the toggle (reply [$reply]) —"
            echo "          alive before [$pre], after [$post]"
            tail -20 "$PIDDIR/ui.log"
            KEEP_WORK=1
            exit 1
        fi
        # The set is read from the pidfiles this run wrote, so a daemon it reused rather than
        # started is legitimately missing from it — the compositor and the UI never are.
        case " $pre " in *" hyprland "*) ;; *)
            echo "overview mode: the nested compositor is not running before the toggle: [$pre]"
            KEEP_WORK=1; exit 1;; esac
        case " $pre " in *" ui "*) ;; *)
            echo "overview mode: the UI this run started is not running before the toggle: [$pre]"
            KEEP_WORK=1; exit 1;; esac
    }

    ov_toggle
    if ! grep -aq "cattinum panel: open $OV_NAME" "$PIDDIR/ui.log"; then
        echo "overview mode: the toggle answered but the shell never logged the open — alive [$(nested_alive)]"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    grim "$WORK/$STEM-ov-open.png" || { echo "overview mode: grim on the open state failed"; KEEP_WORK=1; exit 1; }
    OV_LEVELS="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" "cattinum-$OV_NAME" | sort -u | tr '\n' ' ')"
    OV_REBUILDS=$(( $(grep -ac "cattinum overview: rebuild" "$PIDDIR/ui.log" 2>/dev/null || true) - OV_REBUILD_BEFORE ))
    H_OC=$(sha256sum "$WORK/$STEM-ov-closed.png" | cut -d' ' -f1)
    H_OO=$(sha256sum "$WORK/$STEM-ov-open.png" | cut -d' ' -f1)

    if [ "$OV_LEVELS" != "3 " ]; then
        echo "overview mode: the open surface reached level(s) [${OV_LEVELS:-none}], expected 3 (overlay) —"
        echo "          below the bar band it would be hidden by it, above it nothing changes."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OC" = "$H_OO" ]; then
        echo "overview mode: the open frame equals the closed frame ($H_OC) — the sheet never painted, nothing published"
        KEEP_WORK=1
        exit 1
    fi
    # AC-10, measured: one publish for one unchanged desktop.
    if [ "$OV_REBUILDS" -ne 1 ]; then
        echo "overview mode: the surface rebuilt $OV_REBUILDS time(s) while the desktop stood still, expected 1 —"
        echo "          the signature gate is not holding: an unchanged desktop must publish exactly once."
        KEEP_WORK=1
        exit 1
    fi

    # Close, and the desktop has to come back exactly: the same bytes as the closed frame and no
    # surface left in the layer dump. The order is measured, not cosmetic — the focus dispatch
    # below destroys a workspace, so the byte pair must be taken while the desktop is still the one
    # the closed frame saw.
    ov_toggle
    sleep "$settle_s"
    grim "$WORK/$STEM-ov-restored.png" || { echo "overview mode: grim on the restored state failed"; KEEP_WORK=1; exit 1; }
    H_OR=$(sha256sum "$WORK/$STEM-ov-restored.png" | cut -d' ' -f1)
    OV_LEVELS_R="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" "cattinum-$OV_NAME" | sort -u | tr '\n' ' ')"
    if [ -n "${OV_LEVELS_R// /}" ]; then
        echo "overview mode: the close left the surface on level(s) [$OV_LEVELS_R] — the orphan the task forbids."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OC" != "$H_OR" ]; then
        echo "overview mode: the restored frame differs from closed (closed=$H_OC restored=$H_OR)"
        echo "          (the desktop did not come back — a leaked surface or a timer still publishing)"
        KEEP_WORK=1
        exit 1
    fi

    # Re-open. The surface releases its model on the way out, so a second open of an unchanged
    # desktop must reproduce the first frame byte for byte and publish exactly once more: this is
    # where a stale grid, a leaked rebuild, or a model that was never released would show up.
    ov_toggle
    sleep "$settle_s"
    grim "$WORK/$STEM-ov-reopen.png" || { echo "overview mode: grim on the re-opened state failed"; KEEP_WORK=1; exit 1; }
    H_O2=$(sha256sum "$WORK/$STEM-ov-reopen.png" | cut -d' ' -f1)
    OV_REBUILDS_2=$(( $(grep -ac "cattinum overview: rebuild" "$PIDDIR/ui.log" 2>/dev/null || true) - OV_REBUILD_BEFORE ))
    if [ "$H_O2" != "$H_OO" ]; then
        echo "overview mode: the re-opened frame differs from the first open (open=$H_OO reopen=$H_O2) —"
        echo "          an unchanged desktop published two different grids."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$OV_REBUILDS_2" -ne 2 ]; then
        echo "overview mode: rebuilds across open+close+open on an unchanged desktop: $OV_REBUILDS_2, expected 2 —"
        echo "          one publish per open, and the desktop moved in between only because of this scene."
        KEEP_WORK=1
        exit 1
    fi

    # A real change must publish, or the gate is holding too well. Focus moves onto the occupied
    # workspace: the compositor destroys the now-empty-and-inactive `$OV_BASE` (so the grid loses a
    # card) and the window chip gains the focused mark (AC-06). Both the frame and the counter have
    # to move. The counter is asserted as "more than the unchanged desktop's two", not an exact
    # number: workspace-destroy and active-window are separate compositor events and may land on
    # different 250 ms polls, so a pinned total would be a coin flip, not a measurement.
    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.focus({ workspace = $OV_OTHER })" >/dev/null 2>&1 \
        || { echo "overview mode: the focus dispatch to workspace $OV_OTHER failed"; KEEP_WORK=1; exit 1; }
    sleep 1.2
    grim "$WORK/$STEM-ov-focus.png" || { echo "overview mode: grim on the focused state failed"; KEEP_WORK=1; exit 1; }
    H_OF=$(sha256sum "$WORK/$STEM-ov-focus.png" | cut -d' ' -f1)
    OV_LEVELS_F="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" "cattinum-$OV_NAME" | sort -u | tr '\n' ' ')"
    OV_REBUILDS_F=$(( $(grep -ac "cattinum overview: rebuild" "$PIDDIR/ui.log" 2>/dev/null || true) - OV_REBUILD_BEFORE ))
    OV_WS_F="$(printf '%s' "$(hyprctl -i "$NESTED_IS" -j workspaces 2>/dev/null)" | tr -d ' \n' | grep -o '"id":[0-9-]*' | grep -cv ':-')"
    if [ "$OV_LEVELS_F" != "3 " ]; then
        echo "overview mode: after the focus dispatch the surface reached level(s) [${OV_LEVELS_F:-none}], expected 3 (overlay)"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OF" = "$H_O2" ]; then
        echo "overview mode: the focus frame equals the re-opened frame ($H_OF) — a workspace was destroyed and a"
        echo "          window focused, yet nothing repainted: the signature gate is freezing the grid."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$OV_REBUILDS_F" -le "$OV_REBUILDS_2" ]; then
        echo "overview mode: rebuilds went $OV_REBUILDS_2 → $OV_REBUILDS_F across a real change, expected to grow —"
        echo "          the changed desktop never reached the model."
        KEEP_WORK=1
        exit 1
    fi

    # Close on the changed desktop: after a live rebuild the surface still has to leave the layer
    # dump, which is the state an orphaned overview would be caught in.
    ov_toggle
    sleep "$settle_s"
    OV_LEVELS_END="$(nested_layer_levels_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)" "cattinum-$OV_NAME" | sort -u | tr '\n' ' ')"
    if [ -n "${OV_LEVELS_END// /}" ]; then
        echo "overview mode: after a live rebuild the close left the surface on level(s) [$OV_LEVELS_END]"
        KEEP_WORK=1
        exit 1
    fi

    OV_OPEN_AFTER="$(grep -ac "cattinum panel: open $OV_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    OV_OPEN_AFTER="${OV_OPEN_AFTER:-0}"
    OV_CLOSE_AFTER="$(grep -ac "cattinum panel: close $OV_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    OV_CLOSE_AFTER="${OV_CLOSE_AFTER:-0}"
    if [ "$OV_OPEN_AFTER" -lt $(( OV_OPEN_BEFORE + 2 )) ] || [ "$OV_CLOSE_AFTER" -lt $(( OV_CLOSE_BEFORE + 2 )) ]; then
        echo "overview mode: the toggles never logged two open/close pairs (open $OV_OPEN_BEFORE → $OV_OPEN_AFTER,"
        echo "          close $OV_CLOSE_BEFORE → $OV_CLOSE_AFTER) — the registry did not take the slot."
        KEEP_WORK=1
        exit 1
    fi
    OV_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$OV_ERRS" -ne 0 ]; then
        echo "overview mode: the UI logged $OV_ERRS error line(s) across the open/close —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in closed open restored reopen focus; do
        case "$state" in
            closed)   h="$H_OC" ;;
            open)     h="$H_OO" ;;
            restored) h="$H_OR" ;;
            reopen)   h="$H_O2" ;;
            focus)    h="$H_OF" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'panel:' "$OV_NAME, one surface across closed/open/restored/reopen/focus"
            printf '%-24s %s\n' 'sha256 ov-closed:' "$H_OC"
            printf '%-24s %s\n' 'sha256 ov-open:' "$H_OO"
            printf '%-24s %s\n' 'sha256 ov-restored:' "$H_OR"
            printf '%-24s %s\n' 'sha256 ov-reopen:' "$H_O2"
            printf '%-24s %s\n' 'sha256 ov-focus:' "$H_OF"
            printf '%-24s %s\n' 'open differs from closed:' "yes (asserted) — the sheet painted over the desktop"
            printf '%-24s %s\n' 'restored equals closed:' "yes (asserted, clock frozen) — the desktop comes back, nothing leaks"
            printf '%-24s %s\n' 'reopen equals open:' "yes (asserted) — an unchanged desktop publishes the same grid twice"
            printf '%-24s %s\n' 'compositor level:' "closed: none; open: [$OV_LEVELS]; after the close: [${OV_LEVELS_R:-none}]; re-opened: [$OV_LEVELS]; after the focus dispatch: [$OV_LEVELS_F]; after the final close: [${OV_LEVELS_END:-none}] — 3 is the overlay level, read from hyprctl layers"
            printf '%-24s %s\n' 'workspaces in frame:' "$OV_WS_COUNT reported by the nested compositor: $OV_BASE empty and active, $OV_OTHER occupied by the one real window — moved by this harness's own hl.dsp.window.move and read back from hyprctl clients; $OV_WS_F after the focus dispatch ($OV_BASE destroyed as an empty inactive workspace)"
            printf '%-24s %s\n' 'rebuilds, unchanged desktop:' "$OV_REBUILDS open, $OV_REBUILDS_2 after re-open — the 250 ms poll ran through ${settle_s}s settles and published once per open (AC-10)"
            printf '%-24s %s\n' 'rebuilds, changed desktop:' "$OV_REBUILDS_F — focusing $OV_OTHER removed the empty card and focused a window chip, and the grid repainted (focus frame differs, asserted)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open/close $OV_NAME' in ui.log (open $OV_OPEN_BEFORE → $OV_OPEN_AFTER, close $OV_CLOSE_BEFORE → $OV_CLOSE_AFTER) — the toggle reached the registry, not a stray surface"
            printf '%-24s %s\n' 'ipc door:' "qs ipc --pid $(cat "$PIDDIR/ui.pid") call cattinum togglePanel $OV_NAME — the pid this run wrote, so the call cannot land on another session"
            printf '%-24s %s\n' 'clock frozen:' "CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS — closed/restored are byte-comparable; the diff is the sheet, not a ticking clock"
            printf '%-24s %s\n' 'escape (Human AC):' "this run never presses a key or injects a pointer — Escape and the bar cell's own click are judged on the live session"
            printf '%-24s %s\n' 'ui error lines:' "$OV_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-ov-$state.txt"
    done
    echo "overview measured: $OV_NAME toggled twice via qs ipc --pid (open $OV_OPEN_BEFORE→$OV_OPEN_AFTER, close $OV_CLOSE_BEFORE→$OV_CLOSE_AFTER); level 3 while open, none after either close; $OV_WS_COUNT workspaces in frame ($OV_BASE empty+active, $OV_OTHER occupied) → $OV_WS_F after the focus dispatch; rebuild $OV_REBUILDS/$OV_REBUILDS_2 unchanged vs $OV_REBUILDS_F after a real change; restored==closed, reopen==open"
fi

# The media panel photographed closed, open (settled), and restored — the same registry
# door the quickactions mode uses (`qs ipc --any-display call cattinum togglePanel media`). This machine has no
# real MPRIS player, so the open frame is the honest *empty* card ("No player" / "Nothing
# playing"), never a fabricated track (spec §8/§9): the run proves the panel opens through the
# registry, paints its actual empty state, and returns to its resting pixels, nothing more.
# Like the quickactions mode it is headless — it never presses a key or injects a pointer, so
# hover, the disabled control, keyboard focus and the on-a-real-player reading stay Human AC.
if [ "${CATTINUM_NESTED_MEDIA:-0}" = "1" ]; then
    MEDIA_NAME="media"
    settle_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/1000 + 1}')"
    MEDIA_OPEN_BEFORE="$(grep -ac "cattinum panel: open $MEDIA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    MEDIA_OPEN_BEFORE="${MEDIA_OPEN_BEFORE:-0}"
    MEDIA_CLOSE_BEFORE="$(grep -ac "cattinum panel: close $MEDIA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    MEDIA_CLOSE_BEFORE="${MEDIA_CLOSE_BEFORE:-0}"

    grim "$WORK/$STEM-media-closed.png" || { echo "media mode: grim on the closed state failed"; KEEP_WORK=1; exit 1; }
    MEDIA_SURF_BEFORE="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$MEDIA_NAME" >/dev/null 2>&1; then
        echo "media mode: 'qs ipc --any-display call cattinum togglePanel $MEDIA_NAME' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    grim "$WORK/$STEM-media-open.png" || { echo "media mode: grim on the open state failed"; KEEP_WORK=1; exit 1; }
    MEDIA_SURF_MID="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$MEDIA_NAME" >/dev/null 2>&1; then
        echo "media mode: the second toggle (close) did not reach the UI on the private bus"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    grim "$WORK/$STEM-media-restored.png" || { echo "media mode: grim on the restored state failed"; KEEP_WORK=1; exit 1; }
    MEDIA_SURF_AFTER="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"

    H_MC=$(sha256sum "$WORK/$STEM-media-closed.png" | cut -d' ' -f1)
    H_MO=$(sha256sum "$WORK/$STEM-media-open.png" | cut -d' ' -f1)
    H_MR=$(sha256sum "$WORK/$STEM-media-restored.png" | cut -d' ' -f1)
    MEDIA_OPEN_AFTER="$(grep -ac "cattinum panel: open $MEDIA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    MEDIA_OPEN_AFTER="${MEDIA_OPEN_AFTER:-0}"
    MEDIA_CLOSE_AFTER="$(grep -ac "cattinum panel: close $MEDIA_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    MEDIA_CLOSE_AFTER="${MEDIA_CLOSE_AFTER:-0}"

    if [ "$MEDIA_OPEN_AFTER" -le "$MEDIA_OPEN_BEFORE" ]; then
        echo "media mode: the compositor request never logged 'cattinum panel: open $MEDIA_NAME' — the"
        echo "          registry did not take the slot, so an open frame here would be a coincidence."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$MEDIA_CLOSE_AFTER" -le "$MEDIA_CLOSE_BEFORE" ]; then
        echo "media mode: no 'cattinum panel: close $MEDIA_NAME' witness appeared — the panel never"
        echo "          returned through the registry, so `restored` cannot be credited to a real close."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_MC" = "$H_MO" ]; then
        echo "media mode: the open frame equals the closed frame (closed=$H_MC open=$H_MO)"
        echo "          (identical digests mean the panel never painted — nothing published)"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_MC" != "$H_MR" ]; then
        echo "media mode: the restored frame differs from closed (closed=$H_MC restored=$H_MR)"
        echo "          (the surface did not return to its resting state — a panel/timer leak?)"
        KEEP_WORK=1
        exit 1
    fi
    MEDIA_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$MEDIA_ERRS" -ne 0 ]; then
        echo "media mode: the UI logged $MEDIA_ERRS error line(s) across the open/close —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in closed open restored; do
        case "$state" in
            closed)   h="$H_MC" ;;
            open)     h="$H_MO" ;;
            restored) h="$H_MR" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'panel:' "$MEDIA_NAME, one panel across closed/open/restored"
            printf '%-24s %s\n' 'sha256 media-closed:' "$H_MC"
            printf '%-24s %s\n' 'sha256 media-open:' "$H_MO"
            printf '%-24s %s\n' 'sha256 media-restored:' "$H_MR"
            printf '%-24s %s\n' 'open differs from closed:' "yes (asserted)"
            printf '%-24s %s\n' 'restored equals closed:' "yes (surface returns to resting pixels, clock frozen)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open/close $MEDIA_NAME' in ui.log (open $MEDIA_OPEN_BEFORE → $MEDIA_OPEN_AFTER, close $MEDIA_CLOSE_BEFORE → $MEDIA_CLOSE_AFTER) — the toggle reached the registry, not a stray surface"
            printf '%-24s %s\n' 'compositor surfaces:' "cattinum layer surfaces $MEDIA_SURF_BEFORE (closed) → $MEDIA_SURF_MID (open) → $MEDIA_SURF_AFTER (restored) — corroboration only, the log lines are decisive"
            printf '%-24s %s\n' 'clock frozen:' "CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS — closed/restored are byte-comparable; the diff is the card, not a ticking clock"
            printf '%-24s %s\n' 'empty-player note:' "this machine has no real MPRIS player (playerctl -l empty), so the open frame is the honest empty card — it does NOT show a real track, play/pause, or next"
            printf '%-24s %s\n' 'lifecycle note:' "nested proves the surface paints and leaves via the registry; that the refresh timer is start/stop-scoped to open/close is proven by the shell panel lifecycle log lines above, not by a frame"
            printf '%-24s %s\n' 'hover/focus/disabled (Human AC):' "this run is headless — it never presses a key or injects a pointer; judge hover/pressed/focus-visible, the disabled control and the metadata on the live session with a real player"
            printf '%-24s %s\n' 'ui error lines:' "$MEDIA_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-media-$state.txt"
    done
    echo "media measured: $MEDIA_NAME open+close via registry (open $MEDIA_OPEN_BEFORE→$MEDIA_OPEN_AFTER, close $MEDIA_CLOSE_BEFORE→$MEDIA_CLOSE_AFTER); open differs from closed, restored==closed, surfaces $MEDIA_SURF_BEFORE→$MEDIA_SURF_MID→$MEDIA_SURF_AFTER (empty MPRIS card)"
fi

# The network panel photographed closed, open (settled), and restored — the same
# registry door the media mode uses (`qs ipc --any-display call cattinum togglePanel network`). Whether the
# nested session sees a wireless device or any APs is the machine's business, not this
# scene's: the open frame carries the panel's *honest* reading (a real scan, or the truthful
# off/none-found/no-device line), never a fabricated AP list (spec §8). The run proves
# the panel opens through the registry, paints its actual state, and returns to its resting
# pixels, nothing more. Like the other panel modes it is headless — it never presses a key or
# injects a pointer, so hover, the insensitive radio, keyboard focus, and the reading of a
# real roaming scan stay Human AC. Each grab first quiesces the OSD pill through the
# `osd hide` seam: the pill is a wall-clock transient (a late volume notify paints it for
# 1.5 s) and would otherwise decide the closed-vs-restored byte comparison by itself.
if [ "${CATTINUM_NESTED_NETWORK:-0}" = "1" ]; then
    NET_NAME="network"
    settle_s="$(awk -v ms="$CATTINUM_PANEL_ENTER_MS" 'BEGIN{printf "%.2f", ms/1000 + 1}')"
    NET_OPEN_BEFORE="$(grep -ac "cattinum panel: open $NET_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    NET_OPEN_BEFORE="${NET_OPEN_BEFORE:-0}"
    NET_CLOSE_BEFORE="$(grep -ac "cattinum panel: close $NET_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    NET_CLOSE_BEFORE="${NET_CLOSE_BEFORE:-0}"

    # Quiesce the OSD pill before each grab (see the gate block above): a transient
    # the scene does not own must not decide the byte comparison. Fail closed —
    # without the seam the pill is uncontrollable and the comparison would be luck.
    net_osd_quiesce() {
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum hideOsd >/dev/null 2>&1; then
            echo "network mode: 'qs ipc --any-display call cattinum hideOsd' did not reach the UI on the private bus"
            KEEP_WORK=1
            exit 1
        fi
        sleep 0.4
    }

    net_osd_quiesce
    grim "$WORK/$STEM-net-closed.png" || { echo "network mode: grim on the closed state failed"; KEEP_WORK=1; exit 1; }
    NET_SURF_BEFORE="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$NET_NAME" >/dev/null 2>&1; then
        echo "network mode: 'qs ipc --any-display call cattinum togglePanel $NET_NAME' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    net_osd_quiesce
    grim "$WORK/$STEM-net-open.png" || { echo "network mode: grim on the open state failed"; KEEP_WORK=1; exit 1; }
    NET_SURF_MID="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel "$NET_NAME" >/dev/null 2>&1; then
        echo "network mode: the second toggle (close) did not reach the UI on the private bus"
        KEEP_WORK=1
        exit 1
    fi
    sleep "$settle_s"
    net_osd_quiesce
    grim "$WORK/$STEM-net-restored.png" || { echo "network mode: grim on the restored state failed"; KEEP_WORK=1; exit 1; }
    NET_SURF_AFTER="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"

    H_NC=$(sha256sum "$WORK/$STEM-net-closed.png" | cut -d' ' -f1)
    H_NO=$(sha256sum "$WORK/$STEM-net-open.png" | cut -d' ' -f1)
    H_NR=$(sha256sum "$WORK/$STEM-net-restored.png" | cut -d' ' -f1)
    NET_OPEN_AFTER="$(grep -ac "cattinum panel: open $NET_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    NET_OPEN_AFTER="${NET_OPEN_AFTER:-0}"
    NET_CLOSE_AFTER="$(grep -ac "cattinum panel: close $NET_NAME" "$PIDDIR/ui.log" 2>/dev/null || true)"
    NET_CLOSE_AFTER="${NET_CLOSE_AFTER:-0}"

    if [ "$NET_OPEN_AFTER" -le "$NET_OPEN_BEFORE" ]; then
        echo "network mode: the compositor request never logged 'cattinum panel: open $NET_NAME' — the"
        echo "          registry did not take the slot, so an open frame here would be a coincidence."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$NET_CLOSE_AFTER" -le "$NET_CLOSE_BEFORE" ]; then
        echo "network mode: no 'cattinum panel: close $NET_NAME' witness appeared — the panel never"
        echo "          returned through the registry, so 'restored' cannot be credited to a real close."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_NC" = "$H_NO" ]; then
        echo "network mode: the open frame equals the closed frame (closed=$H_NC open=$H_NO)"
        echo "          (identical digests mean the panel never painted — nothing published)"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_NC" != "$H_NR" ]; then
        echo "network mode: the restored frame differs from closed (closed=$H_NC restored=$H_NR)"
        echo "          (the surface did not return to its resting state — a panel/timer leak?)"
        KEEP_WORK=1
        exit 1
    fi
    NET_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$NET_ERRS" -ne 0 ]; then
        echo "network mode: the UI logged $NET_ERRS error line(s) across the open/close —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in closed open restored; do
        case "$state" in
            closed)   h="$H_NC" ;;
            open)     h="$H_NO" ;;
            restored) h="$H_NR" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'panel:' "$NET_NAME, one panel across closed/open/restored"
            printf '%-24s %s\n' 'sha256 net-closed:' "$H_NC"
            printf '%-24s %s\n' 'sha256 net-open:' "$H_NO"
            printf '%-24s %s\n' 'sha256 net-restored:' "$H_NR"
            printf '%-24s %s\n' 'open differs from closed:' "yes (asserted)"
            printf '%-24s %s\n' 'restored equals closed:' "yes (surface returns to resting pixels, clock frozen)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open/close $NET_NAME' in ui.log (open $NET_OPEN_BEFORE → $NET_OPEN_AFTER, close $NET_CLOSE_BEFORE → $NET_CLOSE_AFTER) — the toggle reached the registry, not a stray surface"
            printf '%-24s %s\n' 'compositor surfaces:' "cattinum layer surfaces $NET_SURF_BEFORE (closed) → $NET_SURF_MID (open) → $NET_SURF_AFTER (restored) — corroboration only, the log lines are decisive"
            printf '%-24s %s\n' 'clock frozen:' "CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS — closed/restored are byte-comparable; the diff is the card, not a ticking clock"
            printf '%-24s %s\n' 'osd note:' "each grab is preceded by 'qs ipc call cattinum hideOsd' (the OSD seam) — the OSD pill is a wall-clock transient this scene does not own; quiescing it keeps the byte comparison about the panel, not a fading overlay"
            printf '%-24s %s\n' 'ap note:' "the open frame is the panel's honest reading of this session's wifi (device-less or AP-less sessions paint the truthful empty line); no AP was invented for this capture"
            printf '%-24s %s\n' 'lifecycle note:' "nested proves the surface paints and leaves via the registry; that the refresh timer is start/stop-scoped to open/close is proven by the shell panel lifecycle log lines above, not by a frame"
            printf '%-24s %s\n' 'hover/focus/roaming (Human AC):' "this run is headless — it never presses a key or injects a pointer; judge hover/pressed/focus-visible, the insensitive radio and real AP roaming on the live session"
            printf '%-24s %s\n' 'ui error lines:' "$NET_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-net-$state.txt"
    done
    echo "network measured: $NET_NAME open+close via registry (open $NET_OPEN_BEFORE→$NET_OPEN_AFTER, close $NET_CLOSE_BEFORE→$NET_CLOSE_AFTER); open differs from closed, restored==closed, surfaces $NET_SURF_BEFORE→$NET_SURF_MID→$NET_SURF_AFTER (honest wifi reading)"
fi

# The clipboard panel on the van. Three frames — `empty` (panel open, no
# history yet), `stack` (two benign pushes landed), `pinned` (one entry starred). The store
# is filled only through the daemon's internal feeder verbs, never by reading the real
# session clipboard, and the evidence `.txt` carries `nested_clip_summary_of` output (counts
# and pin flags, no text), which is the L7 instrument on this side. Like the panel mode, the
# decisive witness is the UI's own log line (`cattinum panel: open clipboard`) and the run fails
# closed unless the three frames differ byte-for-byte.
#
# This scene owns its daemon: the van and the fixture both live in the cattinum-core process, so
# reusing a daemon this run did not start would push fixtures into a history we do not own —
# that path fails closed instead. Whether `wl-paste --watch` sees the nested selection is a
# separate question (spec §9); the fixture path does not depend on it, so the machine AC holds
# either way, and a compositor that never exposes a clipboard cannot turn a green run red.
if [ "${CATTINUM_NESTED_CLIP:-0}" = "1" ]; then
    if [ ! -f "$PIDDIR/core.pid" ]; then
        echo "clip mode: this run did not start cattinum-core (no $PIDDIR/core.pid) — a daemon it merely reuses"
        echo "          would receive our fixtures into a history it owns. Stop that daemon (bin/cattinum core-stop)"
        echo "          and re-run so the clipboard van is ours; nothing published."
        KEEP_WORK=1
        exit 1
    fi
    CLIP_OPEN_BEFORE="$(grep -ac "cattinum panel: open clipboard" "$PIDDIR/ui.log" 2>/dev/null || true)"
    CLIP_OPEN_BEFORE="${CLIP_OPEN_BEFORE:-0}"
    # State `empty`: open the panel on the fresh, empty store the daemon started with.
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel clipboard >/dev/null 2>&1; then
        echo "clip mode: 'qs ipc --any-display call cattinum togglePanel clipboard' did not reach the UI on the private bus"
        echo "          (the panel registers only behind CATTINUM_CLIPBOARD, which this run exported)"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep 2
    nested_grim "$WORK/$STEM-clipboard-empty.png" || { echo "clip mode: grim on empty failed"; KEEP_WORK=1; exit 1; }
    # State `stack`: two benign pushes, then wait past the panel's 1 s pull so it repaints.
    printf 'cattinum-alpha' | "$CORE" __clip-push || { echo "clip mode: __clip-push alpha failed"; KEEP_WORK=1; exit 1; }
    printf 'cattinum-beta'  | "$CORE" __clip-push || { echo "clip mode: __clip-push beta failed";  KEEP_WORK=1; exit 1; }
    sleep 1.4
    nested_grim "$WORK/$STEM-clipboard-stack.png" || { echo "clip mode: grim on stack failed"; KEEP_WORK=1; exit 1; }
    CLIP_STACK_SUMMARY="$(nested_clip_summary_of "$("$CORE" __clip-list)")"
    # State `pinned`: star the oldest entry (id 1) through the internal verb — a pin is an
    # id, never a string, so it carries no content — and let the panel repaint it.
    "$CORE" __clip-pin 1 || { echo "clip mode: __clip-pin 1 failed"; KEEP_WORK=1; exit 1; }
    sleep 1.4
    nested_grim "$WORK/$STEM-clipboard-pinned.png" || { echo "clip mode: grim on pinned failed"; KEEP_WORK=1; exit 1; }
    CLIP_PIN_SUMMARY="$(nested_clip_summary_of "$("$CORE" __clip-list)")"

    H_CE=$(sha256sum "$WORK/$STEM-clipboard-empty.png" | cut -d' ' -f1)
    H_CS=$(sha256sum "$WORK/$STEM-clipboard-stack.png"  | cut -d' ' -f1)
    H_CP=$(sha256sum "$WORK/$STEM-clipboard-pinned.png"  | cut -d' ' -f1)
    CLIP_OPEN_AFTER="$(grep -ac "cattinum panel: open clipboard" "$PIDDIR/ui.log" 2>/dev/null || true)"
    CLIP_OPEN_AFTER="${CLIP_OPEN_AFTER:-0}"

    if [ "$CLIP_OPEN_AFTER" -le "$CLIP_OPEN_BEFORE" ]; then
        echo "clip mode: no 'cattinum panel: open clipboard' log line appeared — the registry never took the"
        echo "          slot, so a frame here would be credited to a stray surface, not to the toggle."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_CE" = "$H_CS" ] || [ "$H_CS" = "$H_CP" ] || [ "$H_CE" = "$H_CP" ]; then
        echo "clip mode: the three states are not three distinct frames (empty=$H_CE stack=$H_CS pinned=$H_CP)"
        echo "          If nested exposes no clipboard the panel paints empty regardless — record this as"
        echo "          Human-AC todo with this reason; do NOT publish a fake (spec §9). Nothing published."
        KEEP_WORK=1
        exit 1
    fi

    for state in empty stack pinned; do
        {
            printf 'evidence %s — clipboard-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'van:' "CATTINUM_CLIPBOARD=1 — the panel registers only behind it; this run owns the daemon"
            printf '%-24s %s\n' 'clipboard state:' "$state — empty=no history, stack=two benign pushes, pinned=one starred"
            printf '%-24s %s\n' 'store @stack:' "$CLIP_STACK_SUMMARY"
            printf '%-24s %s\n' 'store @pinned:' "$CLIP_PIN_SUMMARY"
            printf '%-24s %s\n' 'content note:' "rows/pins are counted by nested_clip_summary_of off the daemon reply; the clipboard strings are the harness fixture (cattinum-alpha/beta) and are NOT written here (L7)"
            printf '%-24s %s\n' 'sha256 clipboard-empty:' "$H_CE"
            printf '%-24s %s\n' 'sha256 clipboard-stack:' "$H_CS"
            printf '%-24s %s\n' 'sha256 clipboard-pinned:' "$H_CP"
            printf '%-24s %s\n' 'three states differ:' "yes (pairwise distinct, asserted)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open clipboard' in ui.log ($CLIP_OPEN_BEFORE → $CLIP_OPEN_AFTER) — the toggle reached the registry"
            printf '%-24s %s\n' 'keyboard §9:' "ON_DEMAND keymode, Escape/click-out recorded not asserted — this run never presses a key; judge whether an outside click closes the panel"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-clipboard-$state.txt"
    done
    echo "clip measured: clipboard empty→stack→pinned via registry ($CLIP_OPEN_BEFORE → $CLIP_OPEN_AFTER); three distinct frames; summaries [$CLIP_STACK_SUMMARY | $CLIP_PIN_SUMMARY] (no content in evidence)"
fi

# The launcher panel. Two frames — `idle` (panel open, empty query: ranked
# apps, no file rows, no scan) and `query` (the seam types a benign term: apps plus the daemon's
# capped file hits from CATTINUM_SEARCH_ROOTS). The decisive machine claim is by construction, not
# by pixels: the search reply is reduced through `nested_launcher_summary_of`, which counts rows
# and never echoes a path (L6/L7), so the scanned tree stays out of the evidence file. The frame
# pair proves the panel repainted on a real answer, and the open-witness log line proves the
# toggle reached the registry rather than a stray surface.
#
# This scene owns its daemon: CATTINUM_SEARCH_ROOTS was exported for the cattinum-core THIS run
# started, so reusing a foreign daemon would search a root set we never set — that path fails
# closed. Whether a row count appears depends only on the fixture dir, never on the compositor
# exposing a clipboard, so the machine AC holds regardless of pixel timing.
if [ "${CATTINUM_NESTED_LAUNCHER:-0}" = "1" ]; then
    if [ ! -f "$PIDDIR/core.pid" ]; then
        echo "launcher mode: this run did not start cattinum-core (no $PIDDIR/core.pid) — a reused daemon"
        echo "          would search a CATTINUM_SEARCH_ROOTS set this run never set. Stop it (bin/cattinum core-stop)"
        echo "          and re-run so the launcher roots are ours; nothing published."
        KEEP_WORK=1
        exit 1
    fi
    LAUNCH_OPEN_BEFORE="$(grep -ac "cattinum panel: open launcher" "$PIDDIR/ui.log" 2>/dev/null || true)"
    LAUNCH_OPEN_BEFORE="${LAUNCH_OPEN_BEFORE:-0}"
    # State `idle`: open the panel on an empty query. App rows render from the dock's own
    # AstalApps list; the file list is empty and no scan runs (the "idle stays off the filesystem" AC).
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel launcher >/dev/null 2>&1; then
        echo "launcher mode: 'qs ipc --any-display call cattinum togglePanel launcher' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep 2
    nested_grim "$WORK/$STEM-launcher-idle.png" || { echo "launcher mode: grim on idle failed"; KEEP_WORK=1; exit 1; }
    # State `query`: drive the seam so the open panel types the fixture term and asks the daemon.
    LAUNCH_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum launcher cattinum 2>/dev/null || true)"
    LAUNCH_KIND="$(nested_launcher_reply_of "$LAUNCH_REPLY")"
    sleep 1.4
    nested_grim "$WORK/$STEM-launcher-query.png" || { echo "launcher mode: grim on query failed"; KEEP_WORK=1; exit 1; }
    # The row count is read straight off the daemon (deterministic, independent of pixel timing) and
    # reduced to a path-free summary before it can reach any file.
    LAUNCH_SUMMARY="$(nested_launcher_summary_of "$("$CORE" __search cattinum)")"
    LAUNCH_OPEN_AFTER="$(grep -ac "cattinum panel: open launcher" "$PIDDIR/ui.log" 2>/dev/null || true)"
    LAUNCH_OPEN_AFTER="${LAUNCH_OPEN_AFTER:-0}"

    if [ "$LAUNCH_KIND" != ok ]; then
        echo "launcher mode: the seam did not drive the panel (reply classified '$LAUNCH_KIND')"
        echo "          CATTINUM_LAUNCHER_SEAM must be set before the UI, and the panel built by the toggle above."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$LAUNCH_OPEN_AFTER" -le "$LAUNCH_OPEN_BEFORE" ]; then
        echo "launcher mode: no 'cattinum panel: open launcher' log line appeared — the registry never took the"
        echo "          slot, so a frame here would be credited to a stray surface, not to the toggle."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$LAUNCH_SUMMARY" = files=0 ]; then
        echo "launcher mode: the daemon answered the query with no file rows ($LAUNCH_SUMMARY) — CATTINUM_SEARCH_ROOTS"
        echo "          fixture produced nothing, so the 'query reveals file hits' claim cannot be made. Nothing published."
        KEEP_WORK=1
        exit 1
    fi
    H_LI=$(sha256sum "$WORK/$STEM-launcher-idle.png" | cut -d' ' -f1)
    H_LQ=$(sha256sum "$WORK/$STEM-launcher-query.png" | cut -d' ' -f1)
    if [ "$H_LI" = "$H_LQ" ]; then
        echo "launcher mode: idle and query frames are byte-identical (idle=$H_LI query=$H_LQ)"
        echo "          If nested painted no rows the diff is the clock alone — record as Human-AC todo with"
        echo "          this reason; do NOT publish a fake. Nothing published."
        KEEP_WORK=1
        exit 1
    fi

    for state in idle query; do
        {
            printf 'evidence %s — launcher-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'seam:' "CATTINUM_LAUNCHER_SEAM=1 — the request door drives the open panel; a plain run never opens it"
            printf '%-24s %s\n' 'launcher state:' "$state — idle=empty query (apps only, no scan), query=fixture term (apps + file hits)"
            printf '%-24s %s\n' 'seam reply:' "$LAUNCH_KIND"
            printf '%-24s %s\n' 'search @query:' "$LAUNCH_SUMMARY"
            printf '%-24s %s\n' 'content note:' "files are counted by nested_launcher_summary_of off the daemon reply; the roots are a benign per-run fixture (CATTINUM_SEARCH_ROOTS) and no path is written here (L6/L7)"
            printf '%-24s %s\n' 'sha256 launcher-idle:' "$H_LI"
            printf '%-24s %s\n' 'sha256 launcher-query:' "$H_LQ"
            printf '%-24s %s\n' 'two states differ:' "yes (byte-distinct, asserted)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open launcher' in ui.log ($LAUNCH_OPEN_BEFORE → $LAUNCH_OPEN_AFTER) — the toggle reached the registry"
            printf '%-24s %s\n' 'keyboard §9:' "ON_DEMAND keymode, Escape/click-out recorded not asserted — this run never presses a key"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-launcher-$state.txt"
    done
    echo "launcher measured: idle→query via registry seam ($LAUNCH_OPEN_BEFORE → $LAUNCH_OPEN_AFTER); two distinct frames; search summary [$LAUNCH_SUMMARY] (no path in evidence)"
fi

# The calendar panel. Two frames — `month` (panel open on the current month, the
# today cell highlighted) and `next` (the seam shifts +1 month). The calendar owns no daemon and
# reads no state (pure Date arithmetic, L9-clean), so there is nothing to reduce to a path-free
# summary like the launcher has; the machine claim is that the seam moved the open panel, and the
# two byte-distinct frames (with the bar clock frozen above) prove the grid repainted on it rather
# than a stray surface. This scene is captured only through the seam valve, so a plain run never
# exposes a door that navigates a panel.
if [ "${CATTINUM_NESTED_CALENDAR:-0}" = "1" ]; then
    CAL_OPEN_BEFORE="$(grep -ac "cattinum panel: open calendar" "$PIDDIR/ui.log" 2>/dev/null || true)"
    CAL_OPEN_BEFORE="${CAL_OPEN_BEFORE:-0}"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel calendar >/dev/null 2>&1; then
        echo "calendar mode: 'qs ipc --any-display call cattinum togglePanel calendar' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep 2
    nested_grim "$WORK/$STEM-calendar-month.png" || { echo "calendar mode: grim on month failed"; KEEP_WORK=1; exit 1; }
    # Drive the seam so the already-open panel moves one month forward.
    CAL_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum calendar 1 2>/dev/null || true)"
    CAL_KIND="$(nested_calendar_reply_of "$CAL_REPLY")"
    sleep 1.2
    nested_grim "$WORK/$STEM-calendar-next.png" || { echo "calendar mode: grim on next failed"; KEEP_WORK=1; exit 1; }
    CAL_OPEN_AFTER="$(grep -ac "cattinum panel: open calendar" "$PIDDIR/ui.log" 2>/dev/null || true)"
    CAL_OPEN_AFTER="${CAL_OPEN_AFTER:-0}"

    if [ "$CAL_KIND" != ok ]; then
        echo "calendar mode: the seam did not move the panel (reply classified '$CAL_KIND')"
        echo "          CATTINUM_CALENDAR_SEAM must be set before the UI, and the panel built by the toggle above."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$CAL_OPEN_AFTER" -le "$CAL_OPEN_BEFORE" ]; then
        echo "calendar mode: no 'cattinum panel: open calendar' log line appeared — the registry never took the"
        echo "          slot, so a frame here would be credited to a stray surface, not to the toggle."
        KEEP_WORK=1
        exit 1
    fi
    H_CM=$(sha256sum "$WORK/$STEM-calendar-month.png" | cut -d' ' -f1)
    H_CN=$(sha256sum "$WORK/$STEM-calendar-next.png" | cut -d' ' -f1)
    if [ "$H_CM" = "$H_CN" ]; then
        echo "calendar mode: month and next frames are byte-identical (month=$H_CM next=$H_CN)"
        echo "          The clock is frozen, so an identical pair means the grid never repainted — record as a"
        echo "          Human-AC todo with this reason; do NOT publish a fake. Nothing published."
        KEEP_WORK=1
        exit 1
    fi

    for state in month next; do
        {
            printf 'evidence %s — calendar-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'seam:' "CATTINUM_CALENDAR_SEAM=1 — the request door moves the open panel; a plain run never opens it"
            printf '%-24s %s\n' 'calendar state:' "$state — month=current anchor (today highlighted), next=seam shifted +1 month"
            printf '%-24s %s\n' 'seam reply:' "$CAL_KIND"
            printf '%-24s %s\n' 'sha256 calendar-month:' "$H_CM"
            printf '%-24s %s\n' 'sha256 calendar-next:' "$H_CN"
            printf '%-24s %s\n' 'two states differ:' "yes (byte-distinct, asserted)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open calendar' in ui.log ($CAL_OPEN_BEFORE → $CAL_OPEN_AFTER) — the toggle reached the registry"
            printf '%-24s %s\n' 'clock:' "frozen (CATTINUM_UI_TICK_MS) — the only author of the month↔next diff is the grid"
            printf '%-24s %s\n' 'no daemon:' "the calendar is pure Date arithmetic; it reads no state and owns no core (L9)"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-calendar-$state.txt"
    done
    echo "calendar measured: month→next via registry seam ($CAL_OPEN_BEFORE → $CAL_OPEN_AFTER); two distinct frames (clock frozen)"
fi

# The runner allowlist door. Three frames — `idle` (the panel open, the full
# allowlist suggested, "Enter to run …"), `prefix` (a half-typed allowlisted stem "ki", the
# suggestion list narrowed to the one command it prefixes, the verdict line still refusing since the
# stem is not itself a command) and `blocked` (a typed command the allowlist refuses, the suggestion
# list collapsed and the verdict line showing why). The seam submits a command that is NOT on the
# allowlist, so the pure resolver is the only thing that can stop it and nothing reaches the exec
# door — no process is ever spawned in the nested session. The machine claim is that the seam drove
# the open panel through three states the suggestion filter and verdict line author; the three
# byte-distinct frames (clock frozen above) prove the panel repainted on each rather than a stray
# surface. The `dispatched` path (a real door request) is proven by `runner.test.ts` (every
# dispatched verdict clears compositor.exec) and the exec-probe block, not here: a frame cannot show
# a process the door never reports — `dispatched` is only "the request left the door".
if [ "${CATTINUM_NESTED_RUNNER:-0}" = "1" ]; then
    RUN_OPEN_BEFORE="$(grep -ac "cattinum panel: open runner" "$PIDDIR/ui.log" 2>/dev/null || true)"
    RUN_OPEN_BEFORE="${RUN_OPEN_BEFORE:-0}"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel runner >/dev/null 2>&1; then
        echo "runner mode: 'qs ipc --any-display call cattinum togglePanel runner' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep 2
    nested_grim "$WORK/$STEM-runner-idle.png" || { echo "runner mode: grim on idle failed"; KEEP_WORK=1; exit 1; }
    # A half-typed allowlisted stem: the resolver refuses it (it is not a command), but suggestFor
    # narrows the list to the single entry it prefixes — the frame proves the filter is driven by the
    # input, not a static list. Nothing dispatches, so this is safe to type on a real session.
    RUN_PRE_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum runner ki 2>/dev/null || true)"
    RUN_PRE_KIND="$(nested_runner_reply_of "$RUN_PRE_REPLY")"
    sleep 1.2
    nested_grim "$WORK/$STEM-runner-prefix.png" || { echo "runner mode: grim on prefix failed"; KEEP_WORK=1; exit 1; }
    # Then a command outside the allowlist. The word is the witness; nothing dispatches.
    RUN_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum runner htop 2>/dev/null || true)"
    RUN_KIND="$(nested_runner_reply_of "$RUN_REPLY")"
    sleep 1.2
    nested_grim "$WORK/$STEM-runner-blocked.png" || { echo "runner mode: grim on blocked failed"; KEEP_WORK=1; exit 1; }
    RUN_OPEN_AFTER="$(grep -ac "cattinum panel: open runner" "$PIDDIR/ui.log" 2>/dev/null || true)"
    RUN_OPEN_AFTER="${RUN_OPEN_AFTER:-0}"

    if [ "$RUN_PRE_KIND" != blocked ] || [ "$RUN_KIND" != blocked ]; then
        echo "runner mode: the seam did not report a blocked verdict (prefix '$RUN_PRE_KIND'/'$RUN_PRE_REPLY', blocked '$RUN_KIND'/'$RUN_REPLY')"
        echo "          CATTINUM_RUNNER_SEAM must be set before the UI, and the panel built by the toggle above."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$RUN_OPEN_AFTER" -le "$RUN_OPEN_BEFORE" ]; then
        echo "runner mode: no 'cattinum panel: open runner' log line appeared — the registry never took the"
        echo "          slot, so a frame here would be credited to a stray surface, not to the toggle."
        KEEP_WORK=1
        exit 1
    fi
    H_RI=$(sha256sum "$WORK/$STEM-runner-idle.png" | cut -d' ' -f1)
    H_RP=$(sha256sum "$WORK/$STEM-runner-prefix.png" | cut -d' ' -f1)
    H_RB=$(sha256sum "$WORK/$STEM-runner-blocked.png" | cut -d' ' -f1)
    if [ "$H_RI" = "$H_RP" ] || [ "$H_RI" = "$H_RB" ] || [ "$H_RP" = "$H_RB" ]; then
        echo "runner mode: idle/prefix/blocked frames are not pairwise distinct (idle=$H_RI prefix=$H_RP blocked=$H_RB)"
        echo "          The clock is frozen, so an identical pair means the verdict or suggestion list never"
        echo "          repainted — record as a Human-AC todo with this reason; do NOT publish a fake. Nothing published."
        KEEP_WORK=1
        exit 1
    fi

    for state in idle prefix blocked; do
        case "$state" in
            idle)    RUN_STATE_DESC='idle=full allowlist suggested, "Enter to run an allowlisted command"' ;;
            prefix)  RUN_STATE_DESC='prefix=half-typed stem "ki" — suggestion list narrowed to kitty, verdict refuses the stem' ;;
            blocked) RUN_STATE_DESC='blocked=non-allowlisted "htop" refused and the suggestion list collapsed' ;;
        esac
        {
            printf 'evidence %s — runner-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'seam:' "CATTINUM_RUNNER_SEAM=1 — the request door types into the open panel; a plain run never exposes it"
            printf '%-24s %s\n' 'runner state:' "$RUN_STATE_DESC"
            printf '%-24s %s\n' 'seam reply:' "$RUN_KIND"
            printf '%-24s %s\n' 'sha256 runner-idle:' "$H_RI"
            printf '%-24s %s\n' 'sha256 runner-prefix:' "$H_RP"
            printf '%-24s %s\n' 'sha256 runner-blocked:' "$H_RB"
            printf '%-24s %s\n' 'states differ:' "yes (three pairwise byte-distinct frames, asserted before publish)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum panel: open runner' in ui.log ($RUN_OPEN_BEFORE → $RUN_OPEN_AFTER) — the toggle reached the registry"
            printf '%-24s %s\n' 'allowlist:' "ki prefixes kitty but is not itself a command, htop is not on it — the pure resolver refused both before the exec door"
            printf '%-24s %s\n' 'no stdout:' "the exec door returns no output; the panel reports the decision, so a frame proves the verdict line, not command output"
            printf '%-24s %s\n' 'clock:' "frozen (CATTINUM_UI_TICK_MS) — the only author of the idle↔prefix↔blocked diffs is the suggestion list and the verdict line"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-runner-$state.txt"
    done
    echo "runner measured: idle→prefix→blocked via registry seam ($RUN_OPEN_BEFORE → $RUN_OPEN_AFTER); three distinct frames (clock frozen)"
fi

# The region selector and the grim door. Two frames — `select` (overlay open,
# band painted) and `saved` (capture dispatched, overlay closed) — plus the claim a frame cannot
# make: the PNG `grim` wrote exists, is a PNG, and is the *region* rather than the whole output.
# The seam only places a rect and runs the release path a pointer would drive here; everything
# after the rect is the widget's own code — the pure builder, the SAFE_CMD door, the nested
# compositor's exec — so the harness never assembles the command it asserts on. The capture lands
# in the run's own isolated XDG_DATA_HOME ($NESTED_DATA, under the staging dir), so teardown
# removes the file and a scene never writes into the user's tree.
if [ "${CATTINUM_NESTED_SHOT:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl (the selected rect is read off the nested output's own geometry)"; KEEP_WORK=1; exit 1; }
    MON_JSON="$(hyprctl -i "$NESTED_IS" -j monitors 2>/dev/null)"
    SHOT_PHYS="$(nested_output_size_of "$MON_JSON")"
    # Geometry measured, never typed: a nested window of another size selects a quarter of *that*
    # size, and the reducer refusing is the run refusing — not a made-up rect.
    SHOT_RECT="$(nested_shot_rect_of "$MON_JSON")"
    if [ -z "$SHOT_RECT" ] || [ -z "$SHOT_PHYS" ]; then
        echo "shot mode: 'hyprctl -j monitors' for instance $NESTED_IS gave no single-output geometry"
        echo "          (one output plus a scale are required). Selecting an invented rect would put"
        echo "          the capture outside the frame this evidence photographs. Nothing published."
        KEEP_WORK=1
        exit 1
    fi
    read -r SHOT_X SHOT_Y SHOT_W SHOT_H <<<"$SHOT_RECT"
    SHOT_DIR="$NESTED_DATA/cattinum/screenshots"
    SHOT_WIT_BEFORE="$(grep -ac 'cattinum shot: captured ' "$PIDDIR/ui.log" 2>/dev/null || true)"
    SHOT_WIT_BEFORE="${SHOT_WIT_BEFORE:-0}"
    SHOT_OPEN_BEFORE="$(grep -ac 'cattinum panel: open screenshot' "$PIDDIR/ui.log" 2>/dev/null || true)"
    SHOT_OPEN_BEFORE="${SHOT_OPEN_BEFORE:-0}"
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel screenshot >/dev/null 2>&1; then
        echo "shot mode: 'qs ipc --any-display call cattinum togglePanel screenshot' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        KEEP_WORK=1
        exit 1
    fi
    sleep 2
    # State `select`: the band, through the widget's own `select` hook — the one a drag-end calls.
    # A refusal means the registry never built the panel, so nothing below has a subject.
    SHOT_SEL_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum screenshot "rect $SHOT_X $SHOT_Y $SHOT_W $SHOT_H" 2>/dev/null || true)"
    SHOT_SEL_KIND="$(nested_shot_step_of "$SHOT_SEL_REPLY")"
    sleep 1
    nested_grim "$WORK/$STEM-select.png" || { echo "shot mode: grim on the band failed"; KEEP_WORK=1; exit 1; }
    # State `saved`: the release. Asserted on the file, not on the seam's word.
    SHOT_CAP_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum screenshot capture 2>/dev/null || true)"
    SHOT_CAP_KIND="$(nested_shot_step_of "$SHOT_CAP_REPLY")"
    SHOT_NAME=""
    SHOT_PX=""
    for _ in $(seq 1 20); do
        # Only witness lines this run added can name the file, so a stale line from an earlier
        # capture in the same log can never be credited to this one.
        SHOT_NAME="$(nested_shot_name_of "$(grep -a 'cattinum shot: captured ' "$PIDDIR/ui.log" 2>/dev/null | tail -n +$(( SHOT_WIT_BEFORE + 1 )))")"
        [ -n "$SHOT_NAME" ] && [ -s "$SHOT_DIR/$SHOT_NAME" ] && { SHOT_PX="$(nested_png_size_of "$SHOT_DIR/$SHOT_NAME")"; break; }
        sleep 0.25
    done
    sleep 1.5
    nested_grim "$WORK/$STEM-saved.png" || { echo "shot mode: grim on the closed overlay failed"; KEEP_WORK=1; exit 1; }
    SHOT_OPEN_AFTER="$(grep -ac 'cattinum panel: open screenshot' "$PIDDIR/ui.log" 2>/dev/null || true)"
    SHOT_OPEN_AFTER="${SHOT_OPEN_AFTER:-0}"
    SHOT_BYTES="$(wc -c <"$SHOT_DIR/$SHOT_NAME" 2>/dev/null | tr -d ' ' || true)"

    if [ "$SHOT_SEL_KIND" != ok ]; then
        echo "shot mode: the seam did not paint a band (rect reply classified '$SHOT_SEL_KIND', got '$SHOT_SEL_REPLY')"
        echo "          CATTINUM_SCREENSHOT_SEAM must be set before the UI, and the panel built by the toggle above."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$SHOT_CAP_KIND" != ok ]; then
        echo "shot mode: the seam refused the release (reply '$SHOT_CAP_REPLY')"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$SHOT_OPEN_AFTER" -le "$SHOT_OPEN_BEFORE" ]; then
        echo "shot mode: no 'cattinum panel: open screenshot' log line appeared — the registry never took the"
        echo "          slot, so a frame here would be credited to a stray surface, not to the toggle."
        KEEP_WORK=1
        exit 1
    fi
    # The plan's decisive machine AC: the file really appeared. `captured` alone only says the
    # widget handed a command to the door; grim failing, or writing elsewhere, must go red here.
    if [ -z "$SHOT_NAME" ] || [ ! -s "$SHOT_DIR/$SHOT_NAME" ]; then
        echo "shot mode: no non-empty screenshot file behind the release (witness '$SHOT_NAME')"
        echo "          the seam said '$SHOT_CAP_REPLY' but $SHOT_DIR holds nothing this run created —"
        echo "          the exec door, the nested compositor, or grim itself did not deliver."
        KEEP_WORK=1
        exit 1
    fi
    # Content of the file, read off its own header: a PNG whose box is smaller than the output is
    # the region `grim -g` was asked for, not a whole-screen grab wearing a filename.
    if [ -z "$SHOT_PX" ]; then
        echo "shot mode: $SHOT_NAME is not a readable PNG (no IHDR) — a zero-byte or truncated write"
        KEEP_WORK=1
        exit 1
    fi
    if [ "${SHOT_PX%x*}" -ge "${SHOT_PHYS%x*}" ] || [ "${SHOT_PX#*x}" -ge "${SHOT_PHYS#*x}" ]; then
        echo "shot mode: the captured region is $SHOT_PX, not smaller than the $SHOT_PHYS output —"
        echo "          the geometry argument did not reach grim, so the frame is a full-screen grab."
        KEEP_WORK=1
        exit 1
    fi

    H_SS=$(sha256sum "$WORK/$STEM-select.png" | cut -d' ' -f1)
    H_SV=$(sha256sum "$WORK/$STEM-saved.png" | cut -d' ' -f1)
    if [ "$H_SS" = "$H_SV" ]; then
        echo "shot mode: select and saved frames are byte-identical (select=$H_SS saved=$H_SV)"
        echo "          With the clock frozen the band is the only author of a diff, so an identical"
        echo "          pair means the overlay never painted — record as Human-AC todo with this"
        echo "          reason; do NOT publish a fake. Nothing published."
        KEEP_WORK=1
        exit 1
    fi

    for state in select saved; do
        {
            printf 'evidence %s — screenshot-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'seam:' "CATTINUM_SCREENSHOT_SEAM=1 — the request door places the band and runs the release; a plain run never opens either"
            printf '%-24s %s\n' 'screenshot state:' "$state — select=overlay with the band, saved=release dispatched and overlay closed"
            printf '%-24s %s\n' 'selected rect:' "x=$SHOT_X y=$SHOT_Y w=$SHOT_W h=$SHOT_H (logical, read off the nested output ${SHOT_PHYS} at scale $(nested_scale_of "$MON_JSON"); grim receives it as \"$SHOT_X,$SHOT_Y ${SHOT_W}x${SHOT_H}\")"
            printf '%-24s %s\n' 'seam replies:' "rect: $SHOT_SEL_REPLY / capture: $SHOT_CAP_REPLY"
            printf '%-24s %s\n' 'captured file:' "$SHOT_NAME — $SHOT_BYTES bytes, IHDR $SHOT_PX (strictly inside the ${SHOT_PHYS} output, so the geometry argument reached grim)"
            printf '%-24s %s\n' 'write zone:' "the run's own isolated XDG_DATA_HOME under the staging dir, removed by teardown; only the file's name is recorded here (L6)"
            printf '%-24s %s\n' 'sha256 screenshot-select:' "$H_SS"
            printf '%-24s %s\n' 'sha256 screenshot-saved:' "$H_SV"
            printf '%-24s %s\n' 'two states differ:' "yes (byte-distinct, asserted)"
            printf '%-24s %s\n' 'decisive check:' "the PNG exists with bytes of its own and a region-sized IHDR — not the seam's word; bar clock frozen (CATTINUM_UI_TICK_MS) so the band is the only author of the diff"
            printf '%-24s %s\n' 'panel witness:' "'cattinum panel: open screenshot' in ui.log ($SHOT_OPEN_BEFORE → $SHOT_OPEN_AFTER)"
            printf '%-24s %s\n' 'keyboard §9:' "ON_DEMAND keymode; Escape and a real pointer drag recorded not asserted — this machine injects no pointer event"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "shot measured: band x=$SHOT_X y=$SHOT_Y w=$SHOT_W h=$SHOT_H → $SHOT_NAME ($SHOT_BYTES bytes, IHDR $SHOT_PX of a $SHOT_PHYS output); two distinct frames; panel witness $SHOT_OPEN_BEFORE → $SHOT_OPEN_AFTER"
fi

# The notification stack on the private bus. Three frames,
# but the test is by construction: the bar clock is frozen (CATTINUM_UI_TICK_MS above
# the window), so `before` and `after-close` must be byte-identical, and the only
# thing that can move a pixel between `stack` and those two is the toast itself.
if [ "${CATTINUM_NESTED_NOTIF:-0}" = "1" ]; then
    UI_PID="$(cat "$PIDDIR/ui.pid")"
    # The daemon is not a child of the shell pid, so
    # the owner check must accept ui.pid or any descendant. It walks /proc by PPid to
    # a fixed point (pidfile-anchored, never a name match — L1), because the
    # /proc/<pid>/task/<pid>/children file proved empty for the wrapper at the moment
    # of the query on this machine (measured 2026-11-28).
    subtree() {
        local all="$1" pid ppid added
        while :; do
            added=""
            for d in /proc/[0-9]*; do
                pid="${d#/proc/}"
                case "
$all
" in *"
$pid
"*) continue ;; esac
                ppid="$(awk '/^PPid:/{print $2; exit}' "$d/status" 2>/dev/null)"
                case "
$all
" in *"
$ppid
"*) added="$added
$pid" ;; esac
            done
            [ -z "$added" ] && break
            all="$all$added"
        done
        printf '%s\n' "$all" | sed '/^$/d' | sort -u
    }
    OUR_PIDS="$(subtree "$UI_PID")"

    # 1. Our UI must actually own the notification name on the private bus, or a
    #    Notify would be answered by nothing and the frames would say nothing.
    NOTIF_OWNER="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user call org.freedesktop.DBus \
        /org/freedesktop/DBus org.freedesktop.DBus GetNameOwner s org.freedesktop.Notifications 2>/dev/null \
        | sed -n 's/.*"\(:[^"]*\)".*/\1/p')"
    NOTIF_OWNER_PID=""
    if [ -n "$NOTIF_OWNER" ]; then
        NOTIF_OWNER_PID="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user call org.freedesktop.DBus \
            /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s "$NOTIF_OWNER" 2>/dev/null \
            | grep -oE '[0-9]+' | head -1)"
    fi
    if [ -z "$NOTIF_OWNER_PID" ] || ! printf '%s\n' "$OUR_PIDS" | grep -qx "$NOTIF_OWNER_PID"; then
        echo "notif mode: org.freedesktop.Notifications on the private bus is owned by pid '${NOTIF_OWNER_PID:-none}',"
        echo "          not by this capture (our pids: $(echo "$OUR_PIDS" | tr '\n' ' ')) — the van did not take the name."
        KEEP_WORK=1
        exit 1
    fi

    # The OSD is a wall-clock transient this scene does not own: the nested UI shares the
    # host's speaker, so a `notify::volume` can pop the plate at any moment, and with
    # CATTINUM_EXIT_MS lengthened it now stays up for the whole ramp instead of 1.5 s. The
    # same quiesce the network mode uses runs before every grab, so the only author of a
    # before↔after-close diff is the toast (and the only author of fading↔stack is the ramp).
    notif_osd_quiesce() {
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum hideOsd >/dev/null 2>&1; then
            echo "notif mode: 'qs ipc --any-display call cattinum hideOsd' did not reach the UI on the private bus"
            KEEP_WORK=1
            exit 1
        fi
        sleep 0.4
    }

    # 2. Control frame: nothing on screen but the (frozen) bar. The bus is hermetic
    #    (nested-bus.conf disables service activation), so no external notifier can
    #    have reached the daemon — the only notification this run can ever show is
    #    the harness's own toast below.
    notif_osd_quiesce
    grim "$WORK/$STEM-before.png" || { echo "notif mode: grim on the control frame failed"; exit 1; }

    # 3. Fire a plain notification on the private bus and record its id. Text is
    #    the harness's own (L6/L-E1: repo-visible pixels must not be the user's
    #    content). The id is what step 4 closes, so removal is driven by the daemon
    #    itself rather than by racing its timer.
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gdbus call --session \
        -d org.freedesktop.Notifications -o /org/freedesktop/Notifications \
        -m org.freedesktop.Notifications.Notify \
        "cattinum-evidence" 0 "audio-x-generic" "Cattinum harness" "toast body for capture" "[]" "{}" "$NOTIF_MS" \
        >"$PIDDIR/notify.out" 2>&1; then
        echo "notif mode: gdbus Notify on the private bus failed:"
        cat "$PIDDIR/notify.out"
        KEEP_WORK=1
        exit 1
    fi
    # The id is the uint32 in gdbus's `(uint32 N,)` reply. A bare `[0-9]+` would
    # match the "32" of the type name first (measured 2026-11-28: `(uint32 1,)` →
    # "32"), so anchor on the literal `uint32 ` and take the number after it.
    NOTIF_ID="$(sed -n 's/.*uint32 \([0-9]\+\).*/\1/p' "$PIDDIR/notify.out" | head -1)"
    [ -n "$NOTIF_ID" ] || { echo "notif mode: Notify returned no id ($(cat "$PIDDIR/notify.out"))"; KEEP_WORK=1; exit 1; }
    sleep 0.6
    notif_osd_quiesce
    grim "$WORK/$STEM-stack.png" || { echo "notif mode: grim on the stack frame failed"; exit 1; }

    # 4. Close the notification through the daemon's own CloseNotification, then
    #    re-grab. The daemon emits Resolved, the widget follows, so the toast must
    #    be gone. This proves the widget's remove path by construction: a timer race
    #    against the daemon's expire_timeout would only pass when the ambient
    #    default_timeout happened to be finite, which the hermetic bus cannot assume.
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gdbus call --session \
        -d org.freedesktop.Notifications -o /org/freedesktop/Notifications \
        -m org.freedesktop.Notifications.CloseNotification "$NOTIF_ID" \
        >"$PIDDIR/close.out" 2>&1; then
        echo "notif mode: gdbus CloseNotification($NOTIF_ID) on the private bus failed:"
        cat "$PIDDIR/close.out"
        KEEP_WORK=1
        exit 1
    fi
# The stack now unmaps at the end of the exit ramp, so the run grabs one
    # frame inside the ramp and one past it. Mid-fade must differ from both neighbours —
    # same cards, same frozen clock, so the fade is the only author — and the settled frame
    # must equal the control, which is the "no ghost plate" witness.
    TOAST_FADE_S=$(( CATTINUM_EXIT_MS / 2000 ))
    TOAST_SETTLE_S=$(( CATTINUM_EXIT_MS / 1000 + 2 - TOAST_FADE_S ))
    sleep "$TOAST_FADE_S"
    notif_osd_quiesce
    grim "$WORK/$STEM-fading.png" || { echo "notif mode: grim on the mid-fade frame failed"; exit 1; }
    sleep "$TOAST_SETTLE_S"
    notif_osd_quiesce
    grim "$WORK/$STEM-after-close.png" || { echo "notif mode: grim on the after-close frame failed"; exit 1; }

    H_BEF=$(sha256sum "$WORK/$STEM-before.png" | cut -d' ' -f1)
    H_STK=$(sha256sum "$WORK/$STEM-stack.png" | cut -d' ' -f1)
    H_FADE=$(sha256sum "$WORK/$STEM-fading.png" | cut -d' ' -f1)
    H_AFT=$(sha256sum "$WORK/$STEM-after-close.png" | cut -d' ' -f1)

    if [ "$H_FADE" = "$H_STK" ] || [ "$H_FADE" = "$H_BEF" ]; then
        echo "notif mode: the mid-fade frame is not its own state (before=$H_BEF stack=$H_STK fading=$H_FADE)."
        echo "          the exit ramp moved no pixels, or CATTINUM_EXIT_MS=$CATTINUM_EXIT_MS was photographed"
        echo "          outside the ramp — either way the fade is not evidence and nothing is published."
        KEEP_WORK=1
        exit 1
    fi

    if [ "$H_STK" = "$H_BEF" ]; then
        echo "notif mode: the stack frame is byte-identical to the control — the toast never reached the pixels."
        echo "          before=$H_BEF stack=$H_STK"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_AFT" != "$H_BEF" ]; then
        # This is the confound check: with a frozen clock and static wallpaper, any
        # drift here means a moving author other than the toast — the run cannot
        # attribute the stack↔after diff to the notification, so it is not evidence.
        echo "notif mode: after-close is NOT identical to the control ($H_AFT != $H_BEF)."
        echo "          a diff the toast cannot explain — the capture is confounded, nothing published."
        KEEP_WORK=1
        exit 1
    fi
    NOTIF_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$NOTIF_ERRS" -ne 0 ]; then
        echo "notif mode: the UI logged $NOTIF_ERRS error line(s) across the toast —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in before stack fading after-close; do
        case "$state" in
            before)         h="$H_BEF" ;;
            stack)          h="$H_STK" ;;
            fading)         h="$H_FADE" ;;
            after-close)    h="$H_AFT" ;;
        esac
        {
            printf 'evidence %s — %s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'notification:' "app_name=cattinum-evidence summary='Cattinum harness' body='toast body for capture' id=$NOTIF_ID (harness text, not user content — L6/L-E1)"
            printf '%-24s %s\n' 'bus:' "private session bus $BUS_ADDR — org.freedesktop.Notifications owned by pid $NOTIF_OWNER_PID (this capture), hermetic config (no service activation)"
            printf '%-24s %s\n' 'sha256 notif-before:' "$H_BEF"
            printf '%-24s %s\n' 'sha256 notif-stack:' "$H_STK"
            printf '%-24s %s\n' 'sha256 notif-fading:' "$H_FADE"
            printf '%-24s %s\n' 'sha256 notif-after-close:' "$H_AFT"
            printf '%-24s %s\n' 'exit ramp:' "CATTINUM_EXIT_MS=$CATTINUM_EXIT_MS — fading grabbed ~${TOAST_FADE_S}s, after-close after ~${TOAST_SETTLE_S}s more"
            printf '%-24s %s\n' 'toast appeared:' "Notify($NOTIF_ID) → stack != before (asserted)"
            printf '%-24s %s\n' 'toast vanished:' "CloseNotification($NOTIF_ID) → fading != stack and after-close == before — the widget dropped the daemon's Resolved, the ramp is the only author of the mid-fade diff, and nothing survives it"
            printf '%-24s %s\n' 'bar clock:' "frozen via CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS (the clock confound removed by construction, not by crop)"
            printf '%-24s %s\n' 'ui error lines:' "$NOTIF_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "notif measured: toast on the private bus (owner pid $NOTIF_OWNER_PID, id $NOTIF_ID); Notify→stack != before, CloseNotification→fading is its own state and after-close == before under a frozen clock — the diffs are the toast and its exit ramp alone"
fi

# The OSD contract. The overlay of the SAME bar run, photographed hidden, then
# with volume shown, then with brightness shown. The decisive witness is the UI's own
# log — "cattinum osd: show <channel>" only appears when the request reached the bridge
# (spec §3.1), so a shown frame is credited to the preview path rather than a stray
# surface. The overlay self-hides after OSD_HIDE_MS in the widget, so the harness spaces
# the two channel previews further apart than that and the second frame shows brightness,
# not a fading volume ghost. The three digests are asserted pairwise distinct and the run
# fails closed otherwise. No device moves: the value is osdPreviewView's own, rendered
# through the same volumeOsd/brightnessOsd the live signals call.
if [ "${CATTINUM_NESTED_OSD:-0}" = "1" ]; then
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum hideOsd >/dev/null 2>&1; then
        echo "osd mode: 'qs ipc --any-display call cattinum hideOsd' did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        exit 1
    fi
    sleep 1
    grim "$WORK/$STEM-osd-hidden.png" || { echo "osd mode: grim on the hidden state failed"; exit 1; }

    for ch in volume brightness; do
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum osd "$ch" >/dev/null 2>&1; then
            echo "osd mode: 'qs ipc call cattinum osd $ch' did not reach the UI on the private bus"
            tail -20 "$PIDDIR/ui.log"
            exit 1
        fi
        sleep 1
        grim "$WORK/$STEM-osd-$ch.png" || { echo "osd mode: grim on the $ch state failed"; exit 1; }
        # Space the next request beyond the widget's own self-hide so the following
        # frame cannot be a fade-out ghost of this one.
        sleep 2
    done

# The exit ramp, photographed. `OSD_HIDE_MS` still decides *when* the
    # hide starts (1500 ms after the reading, unmeasured by this run); CATTINUM_EXIT_MS only
    # lengthens the fade so a screencopy can land inside it. Two witnesses: the mid-fade
    # frame is its own state (the ramp moved pixels) and the settled frame equals `hidden`
    # (no plate is left mounted at zero opacity — the ghost this law is written against).
    OSD_FADE_S=$(( (1500 + CATTINUM_EXIT_MS / 2) / 1000 ))
    OSD_SETTLE_S=$(( CATTINUM_EXIT_MS / 1000 + 2 - OSD_FADE_S ))
    if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum osd volume >/dev/null 2>&1; then
        echo "osd mode: the exit-ramp preview did not reach the UI on the private bus"
        tail -20 "$PIDDIR/ui.log"
        exit 1
    fi
    sleep "$OSD_FADE_S"
    grim "$WORK/$STEM-osd-fading.png" || { echo "osd mode: grim on the mid-fade frame failed"; exit 1; }
    sleep "$OSD_SETTLE_S"
    grim "$WORK/$STEM-osd-gone.png" || { echo "osd mode: grim on the post-ramp frame failed"; exit 1; }

    OSD_VOL=$(grep -ac "cattinum osd: show volume" "$PIDDIR/ui.log" 2>/dev/null || true)
    OSD_BR=$(grep -ac "cattinum osd: show brightness" "$PIDDIR/ui.log" 2>/dev/null || true)
    H_OH=$(sha256sum "$WORK/$STEM-osd-hidden.png" | cut -d' ' -f1)
    H_OV=$(sha256sum "$WORK/$STEM-osd-volume.png" | cut -d' ' -f1)
    H_OB=$(sha256sum "$WORK/$STEM-osd-brightness.png" | cut -d' ' -f1)
    H_OFD=$(sha256sum "$WORK/$STEM-osd-fading.png" | cut -d' ' -f1)
    H_OGN=$(sha256sum "$WORK/$STEM-osd-gone.png" | cut -d' ' -f1)

    if [ "${OSD_VOL:-0}" -lt 1 ] || [ "${OSD_BR:-0}" -lt 1 ]; then
        echo "osd mode: the bridge logged show-volume=${OSD_VOL:-0} show-brightness=${OSD_BR:-0} — a request"
        echo "          that never logged means the overlay did not open through the seam, so nothing is published."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OH" = "$H_OV" ] || [ "$H_OH" = "$H_OB" ] || [ "$H_OV" = "$H_OB" ]; then
        echo "osd mode: the three OSD states are not three distinct frames"
        echo "          hidden=$H_OH volume=$H_OV brightness=$H_OB"
        echo "          (identical digests mean the capture saw no difference — the overlay never reached the"
        echo "           pixels, or a frame is a fading ghost of the previous one; nothing published)"
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OFD" = "$H_OV" ] || [ "$H_OFD" = "$H_OH" ]; then
        echo "osd mode: the mid-fade frame is not its own state (volume=$H_OV fading=$H_OFD hidden=$H_OH)."
        echo "          either the ramp moved no pixels or CATTINUM_EXIT_MS=$CATTINUM_EXIT_MS was photographed"
        echo "          outside the ramp; the exit is not evidence and nothing is published."
        KEEP_WORK=1
        exit 1
    fi
    if [ "$H_OGN" != "$H_OH" ]; then
        echo "osd mode: the post-ramp frame is NOT the hidden frame ($H_OGN != $H_OH)."
        echo "          a plate survived the fade, or a live volume/backlight reading re-opened the OSD during"
        echo "          the ramp (the nested UI shares the host's devices) — re-run on a quiet machine."
        KEEP_WORK=1
        exit 1
    fi
    # Re-graded after the previews: an error the UI logged while mapping the overlay
    # must not hide behind the count taken before it happened.
    OSD_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$OSD_ERRS" -ne 0 ]; then
        echo "osd mode: the UI logged $OSD_ERRS error line(s) across the previews —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi
    for state in hidden volume brightness fading gone; do
        case "$state" in
            hidden)   h="$H_OH" ;;
            volume)   h="$H_OV" ;;
            brightness) h="$H_OB" ;;
            fading)   h="$H_OFD" ;;
            gone)     h="$H_OGN" ;;
        esac
        {
            printf 'evidence %s — osd-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'osd state:' "$state"
            printf '%-24s %s\n' 'sha256 osd-hidden:' "$H_OH"
            printf '%-24s %s\n' 'sha256 osd-volume:' "$H_OV"
            printf '%-24s %s\n' 'sha256 osd-brightness:' "$H_OB"
            printf '%-24s %s\n' 'sha256 osd-fading:' "$H_OFD"
            printf '%-24s %s\n' 'sha256 osd-gone:' "$H_OGN"
            printf '%-24s %s\n' 'three states differ:' "yes (pairwise distinct, asserted)"
            printf '%-24s %s\n' 'frame of this state:' "$h"
            printf '%-24s %s\n' 'exit ramp:' "CATTINUM_EXIT_MS=$CATTINUM_EXIT_MS — fading grabbed ~${OSD_FADE_S}s after the reading (OSD_HIDE_MS=1500 + half the ramp), gone ${OSD_SETTLE_S}s later"
            printf '%-24s %s\n' 'no ghost plate:' "osd-gone == osd-hidden (asserted); fading is its own state (asserted)"
            printf '%-24s %s\n' 'decisive check:' "'cattinum osd: show volume/brightness' in ui.log (volume $OSD_VOL, brightness $OSD_BR) — the request reached the bridge, not a stray surface"
            printf '%-24s %s\n' 'seam:' "CATTINUM_OSD_PREVIEW=$CATTINUM_OSD_PREVIEW — value from shell/lib/osd.mjs + osdPreviewView, no device is written (L9)"
            printf '%-24s %s\n' 'self-hide:' "OSD_HIDE_MS=1500 in the widget; the harness spaces the two previews past it, so each frame is one channel"
            printf '%-24s %s\n' 'ui error lines:' "$OSD_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-osd-$state.txt"
    done
    echo "osd measured: bridge logged show volume=$OSD_VOL brightness=$OSD_BR; five frames — hidden/volume/brightness distinct, fading its own state, gone == hidden (no plate survives the exit)"
fi
# The dock contract. The dock is anchored BOTTOM with exclusivity NORMAL, i.e.
# it reserves no strut, so it paints a tile for a running/pinned app *over* the tiled
# window without shrinking it. Two states on the same bar run, graded on the
# compositor's own layer geometry (scale-free, logical px), not on a pixel delta:
#   running — the autostart client is mapped, so the dock has one entry: a bottom
#            layer surface with x>0 exists (nested_dock_band_of = "ok …"), and the
#            tiled client reaches BELOW that band's top → the dock floats over it.
#   empty   — that client is closed through the measured close dispatcher and the
#            isolated $XDG_DATA_HOME has no pins, so the dock has no entries and its
#            inner box is hidden → no such band exists ("err none").
# Closing the client also empties the bar's title cell, so a raw full-frame diff is
# NOT the dock's witness — the band appearing and vanishing is. Fails closed if the
# band is missing in `running` or still present in `empty`.
if [ "${CATTINUM_NESTED_DOCK:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl"; exit 1; }
    grim "$WORK/$STEM-running.png" || { echo "dock mode: grim on running failed"; exit 1; }
    DOCK_BAND="$(nested_dock_band_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    case "$DOCK_BAND" in
        ok\ *) set -- ${DOCK_BAND#ok }; DOCK_X=$1; DOCK_Y=$2; DOCK_W=$3; DOCK_H=$4 ;;
        *)     echo "dock mode: no single dock band while a window is open ('$DOCK_BAND') —";
               echo "          the dock is not painting its running tile; nothing published."
               KEEP_WORK=1; exit 1 ;;
    esac
    XTERM_OBJ="$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" cattinum-evidence)"
    [ -n "$XTERM_OBJ" ] || { echo "dock mode: the cattinum-evidence client vanished before it could be measured"; KEEP_WORK=1; exit 1; }
    # The address already carries its `0x` (e.g. "0x5582…"); capturing only hex chars
    # would stop at the `x` and yield "0". Keep the whole token and do NOT re-prefix.
    XTERM_ADDR="$(printf '%s' "$XTERM_OBJ" | grep -oP '"address":"\K[^"]+' | head -1)"
    CLIENT_BOTTOM="$(nested_client_bottom_of "$XTERM_OBJ")"
# Witness: the client is painted down past the dock band's top, so the dock
    # occupies pixels the tiling still uses — it reserved nothing.
    if [ -z "$CLIENT_BOTTOM" ] || [ "$CLIENT_BOTTOM" -le "$DOCK_Y" ]; then
        echo "dock mode: client bottom $CLIENT_BOTTOM does not reach under the dock band (y=$DOCK_Y) —";
        echo "          the window would be reflowed around the dock, contradicting the dock contract."
        KEEP_WORK=1; exit 1
    fi
    # Close that exact client by address through the dispatcher the dock uses; this is
# the live half of the contract (the string is unit-tested, the effect is measured here).
    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.window.close({ window = \"address:$XTERM_ADDR\" })" >/dev/null 2>&1 \
        || { echo "dock mode: window.close dispatch failed"; KEEP_WORK=1; exit 1; }
    sleep 1.5
    STILL="$(nested_client_of_title "$(hyprctl -i "$NESTED_IS" -j clients 2>/dev/null)" cattinum-evidence)"
    [ -z "$STILL" ] || { echo "dock mode: window.close left the client mapped — the close path is broken"; KEEP_WORK=1; exit 1; }
    grim "$WORK/$STEM-empty.png" || { echo "dock mode: grim on empty failed"; exit 1; }
    EMPTY_BAND="$(nested_dock_band_of "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    if [ "$EMPTY_BAND" != "err none" ]; then
        echo "dock mode: a dock band ('$EMPTY_BAND') survives with no window and no pins —";
        echo "          the dock is not hiding its empty box; nothing published."
        KEEP_WORK=1; exit 1
    fi
    H_RUN=$(sha256sum "$WORK/$STEM-running.png" | cut -d' ' -f1)
    H_EMP=$(sha256sum "$WORK/$STEM-empty.png" | cut -d' ' -f1)
    DOCK_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$DOCK_ERRS" -ne 0 ]; then
        echo "dock mode: the UI logged $DOCK_ERRS error line(s) —"; grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1; exit 1
    fi
    for state in running empty; do
        case "$state" in
            running) band="$DOCK_BAND"; sh="$H_RUN" ;;
            empty)   band="$EMPTY_BAND"; sh="$H_EMP" ;;
        esac
        {
            printf 'evidence %s — dock-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'dock band (logical):' "$band (x y w h; the centred bottom surface)"
            printf '%-24s %s\n' 'client bottom vs band top:' "running: cattinum-evidence bottom $CLIENT_BOTTOM > dock y $DOCK_Y → dock floats over the window, no strut"
            printf '%-24s %s\n' 'close path:' "window.close({ window = \"address:$XTERM_ADDR\" }) measured on the nested instance (client unmapped)"
            printf '%-24s %s\n' 'isolation:' "XDG_DATA_HOME=$NESTED_DATA (empty) → no user pins/wallpaper in frame (L6); empty state is by construction"
            printf '%-24s %s\n' 'sha256 dock-running:' "$H_RUN"
            printf '%-24s %s\n' 'sha256 dock-empty:' "$H_EMP"
            printf '%-24s %s\n' 'dock reacts:' "band present in running, 'err none' in empty (asserted) — the dock is the first WindowRegistry consumer"
            printf '%-24s %s\n' 'ui error lines:' "$DOCK_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "dock measured: band $DOCK_BAND over client bottom $CLIENT_BOTTOM (no reflow); window.close by address unmapped the client; band gone in empty"
fi

# Stops the tray stub the scene launched: its pid was recorded in $PIDDIR/tray-stub.pid the
# instant it was spawned, so teardown kills only that recorded pid (never a name match — L1) and
# drops the pidfile. One top-level definition so both the plain-tray and tray-menu
# scenes tear the same stub down through a single pidfile-scoped kill site.
stop_tray_stub() { kill "$STUB_PID" 2>/dev/null || true; rm -f "$PIDDIR/tray-stub.pid"; }   # pidfile-scoped: only the pid we recorded

# The tray contract. A real StatusNotifierItem is registered on the
# private bus by tools/tray-stub.js, so the bar's tray paints a tile; the stub is then
# closed and the frame must revert to empty. The bar clock is frozen, so the only author
# of the empty↔items diff is the item, and the tray repaints on AstalTray's
# item-added/item-removed rather than on the frozen timer. Fails closed if the watcher is
# not ours, if the item never reaches the pixels, or if the revert is not byte-exact.
if [ "${CATTINUM_NESTED_TRAY:-0}" = "1" ]; then
    command -v gjs >/dev/null 2>&1 || { echo "MISSING gjs"; exit 1; }
    command -v gdbus >/dev/null 2>&1 || { echo "MISSING gdbus"; exit 1; }

    # The watcher host: AstalTray must own org.kde.StatusNotifierWatcher on the PRIVATE
    # bus, and that owner must be a process in this capture's tree. The watcher lives in
    # the daemon is not a child of the shell, so the tree is walked by parent
    # pid (never a name match — L1) and the owner is matched against it.
    tray_tree() {
        local p="$1" c
        printf '%s\n' "$p"
        for c in $(ps -o pid= --ppid "$p" 2>/dev/null); do
            tray_tree "$c"
        done
    }
    OUR_PIDS="$(tray_tree "$(cat "$PIDDIR/ui.pid")")"
    TRAY_OWNER="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user call org.freedesktop.DBus \
        /org/freedesktop/DBus org.freedesktop.DBus GetNameOwner s org.kde.StatusNotifierWatcher 2>/dev/null \
        | sed -n 's/.*"\(:[^"]*\)".*/\1/p')"
    TRAY_OWNER_PID=""
    if [ -n "$TRAY_OWNER" ]; then
        TRAY_OWNER_PID="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user call org.freedesktop.DBus \
            /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s "$TRAY_OWNER" 2>/dev/null \
            | grep -oE '[0-9]+' | head -1)"
    fi
    if [ -z "$TRAY_OWNER_PID" ] || ! printf '%s\n' "$OUR_PIDS" | grep -qx "$TRAY_OWNER_PID"; then
        echo "tray mode: org.kde.StatusNotifierWatcher on the private bus is owned by pid '${TRAY_OWNER_PID:-none}',"
        echo "          not by this capture (our pids: $(echo "$OUR_PIDS" | tr '\n' ' ')) — AstalTray did not take the watcher."
        KEEP_WORK=1; exit 1
    fi

    # Control frame: the bar with no tray item.
    nested_grim "$WORK/$STEM-empty.png" || { echo "tray mode: grim on empty failed"; exit 1; }
    H_EMP=$(sha256sum "$WORK/$STEM-empty.png" | cut -d' ' -f1)

    # Launch the SNI stub on the private bus; its pid goes in a pidfile so cleanup reaps
    # exactly this process (L1).
    rm -f "$PIDDIR/tray-stub.out"
    SNI_TOKEN="$$-$RANDOM"
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" SNI_TOKEN="$SNI_TOKEN" gjs "$REPO/tools/tray-stub.js" >"$PIDDIR/tray-stub.out" 2>&1 &
    echo $! > "$PIDDIR/tray-stub.pid"
    STUB_PID="$(cat "$PIDDIR/tray-stub.pid")"
    EXPECTED_ITEM="org.kde.StatusNotifierItem-$SNI_TOKEN"

    # Wait for the item to reach the pixels. With the clock frozen, any diff from the
    # control can only be the tray tile, so the pixels are the gate; the watcher's
    # RegisteredStatusNotifierItems list is read best-effort for the witness line.
    REGISTERED=""
    H_ITM="$H_EMP"
    for _ in $(seq 1 40); do
        REGISTERED="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user get-property \
            org.kde.StatusNotifierWatcher /StatusNotifierWatcher \
            org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null || true)"
        # A transient screencopy miss is just another loop iteration; the post-loop
        # check is what decides whether the item ever reached the pixels.
        if nested_grim "$WORK/$STEM-items.png"; then
            H_ITM=$(sha256sum "$WORK/$STEM-items.png" | cut -d' ' -f1)
            [ "$H_ITM" != "$H_EMP" ] && break
        fi
        sleep 0.25
    done
    if [ "$H_ITM" = "$H_EMP" ]; then
        echo "tray mode: the items frame stayed byte-identical to empty — the item never reached the pixels."
        echo "          registered: ${REGISTERED:-<unreadable>} | stub output: $(cat "$PIDDIR/tray-stub.out" 2>/dev/null)"
        stop_tray_stub   # pidfile-scoped: only the tray-stub we recorded
        KEEP_WORK=1; exit 1
    fi
    # Re-read the watcher list now that the item is confirmed on the pixels: the
    # in-loop read happens before the repaint, so this is the accurate witness that
    # the registration reached the watcher, not just the frame.
    REGISTERED="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" busctl --user get-property \
        org.kde.StatusNotifierWatcher /StatusNotifierWatcher \
        org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null || true)"
    if printf '%s' "$REGISTERED" | grep -q "$EXPECTED_ITEM"; then
        TRAY_LIST="confirmed in RegisteredStatusNotifierItems"
    else
        TRAY_LIST="not exposed by the watcher — the pixel diff + revert is the witness"
    fi

    # Attribution: unregister the stub from the watcher — the exact call a real tray
    # app makes on quit — then close it (recorded pid only, SIGTERM). item-removed
    # repaints and the frame must revert to empty. The revert frame is staged outside
    # $WORK so it grades the run without being published as a file.
    #
    # The harness makes the Unregister call itself rather than the stub's signal
    # handler: a call_sync from inside a unix_signal_add callback races the very main
    # context that must deliver its reply, so it only collapses the tile intermittently.
    # An abrupt name-loss (no unregister) is worse — it updates the watcher's
    # RegisteredStatusNotifierItems property but leaves the TrayItem in items_model, so
    # the tile keeps its width. The collapse is asynchronous, so poll for the first
    # frame byte-identical to empty instead of guessing a sleep; a mid-collapse frame
    # would otherwise be mistaken for a confound. Bounded (12 × 0.3s, nested_grim tries
    # capped) so it stays inside the compositor's life.
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gdbus call --session \
        -d org.kde.StatusNotifierWatcher -o /StatusNotifierWatcher \
        -i org.kde.StatusNotifierWatcher -m UnregisterStatusNotifierItem \
        "$EXPECTED_ITEM" >/dev/null 2>&1 || true
    stop_tray_stub   # unregistered above; stop only the recorded tray-stub.pid
    H_REV="$H_ITM"
    for _ in $(seq 1 12); do
        sleep 0.3
        nested_grim "$PIDDIR/tray-revert.png" 3 || { echo "tray mode: grim on revert failed"; KEEP_WORK=1; exit 1; }
        H_REV=$(sha256sum "$PIDDIR/tray-revert.png" | cut -d' ' -f1)
        [ "$H_REV" = "$H_EMP" ] && break
    done
    if [ "$H_REV" != "$H_EMP" ]; then
        echo "tray mode: after the item was removed the frame is NOT identical to empty ($H_REV != $H_EMP)."
        echo "          a moving author other than the tray item — the capture is confounded, nothing published."
        KEEP_WORK=1; exit 1
    fi

    TRAY_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$TRAY_ERRS" -ne 0 ]; then
        echo "tray mode: the UI logged $TRAY_ERRS error line(s) —"; grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1; exit 1
    fi

    for state in empty items; do
        case "$state" in
            empty) reg="no item registered (control)" ;;
            items) reg="$EXPECTED_ITEM (stub pid $STUB_PID), $TRAY_LIST" ;;
        esac
        {
            printf 'evidence %s — tray-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'watcher host:' "org.kde.StatusNotifierWatcher on the private bus owned by pid $TRAY_OWNER_PID (this capture's UI, via AstalTray)"
            printf '%-24s %s\n' 'registered item:' "$reg"
            printf '%-24s %s\n' 'isolation:' "private session bus $BUS_ADDR; hermetic config (no service activation) — no desktop tray item can reach this watcher (L6)"
            printf '%-24s %s\n' 'sha256 tray-empty:' "$H_EMP"
            printf '%-24s %s\n' 'sha256 tray-items:' "$H_ITM"
            printf '%-24s %s\n' 'tray reacts:' "items != empty (asserted); after the stub closed the frame reverted to empty ($H_REV) — the SNI item alone authored the diff"
            printf '%-24s %s\n' 'bar clock:' "frozen via CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS; the tray repaints on item-added/item-removed, not on the timer"
            printf '%-24s %s\n' 'ui error lines:' "$TRAY_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
            printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "tray measured: AstalTray hosts the watcher (pid $TRAY_OWNER_PID); stub $EXPECTED_ITEM registered ($TRAY_LIST) → items != empty; stub closed → reverted to empty ($H_REV) — the SNI item alone authored the diff"
fi
# The tray context menu. A menu-stub StatusNotifierItem (SNI_MENU=1, which exports
# com.canonical.dbusmenu) is registered on the private bus; the seam pops its menu because no pointer
# can be injected here. Two frames — `closed` (the bar with the tray tile, popover down) and
# `menu` (the popover shown) — must be byte-distinct, which only holds if the appmenu importer turned
# the stub's dbusmenu into a populated menu_model (spec §9: an unpopulated menu is a red, not a fake).
# The dismiss contract — opening a registry panel pops the menu back down — is graded on the UI's own
# witness line, so the ≤1-open invariant is proven for a surface the registry cannot reach. Fail-closed
# on every branch: nothing is published unless the model populated, the frames differ, and the dismiss
# witness fired. The clock is frozen, so the popover is the only author of the closed↔menu diff.
if [ "${CATTINUM_NESTED_TRAY_MENU:-0}" = "1" ]; then
    command -v gjs >/dev/null 2>&1 || { echo "MISSING gjs"; exit 1; }
    command -v gdbus >/dev/null 2>&1 || { echo "MISSING gdbus"; exit 1; }

    # The seam keys on TrayItem.id — the SNI Id property the stub sets, not the bus name.
    TRAY_SNI_ID="cattinum-evidence-sni"

    # Watcher attribution: AstalTray must own org.kde.StatusNotifierWatcher from a pid in this
    # capture's tree, walked by parent pid (never a name match — L1).
    OUR_PIDS="$(nested_pid_tree "$(cat "$PIDDIR/ui.pid")")"
    TRAY_OWNER_PID="$(nested_sni_watcher_owner_pid "$BUS_ADDR")"
    if [ -z "$TRAY_OWNER_PID" ] || ! printf '%s\n' "$OUR_PIDS" | grep -qx "$TRAY_OWNER_PID"; then
        echo "tray-menu mode: org.kde.StatusNotifierWatcher is owned by pid '${TRAY_OWNER_PID:-none}',"
        echo "          not by this capture — AstalTray did not take the watcher, so no frame is credited to it."
        KEEP_WORK=1; exit 1
    fi

    # Register the menu stub; wait until its tile reaches the pixels (the item is on screen before a
    # menu can be shown for it).
    rm -f "$PIDDIR/tray-stub.out"
    SNI_TOKEN="$$-$RANDOM"
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" SNI_TOKEN="$SNI_TOKEN" SNI_MENU=1 gjs "$REPO/tools/tray-stub.js" >"$PIDDIR/tray-stub.out" 2>&1 &
    echo $! > "$PIDDIR/tray-stub.pid"
    STUB_PID="$(cat "$PIDDIR/tray-stub.pid")"
    EXPECTED_ITEM="org.kde.StatusNotifierItem-$SNI_TOKEN"

    H_EMP=""
    for _ in $(seq 1 40); do
        if nested_grim "$WORK/$STEM-closed.png"; then
            H_EMP=$(sha256sum "$WORK/$STEM-closed.png" | cut -d' ' -f1)
            break
        fi
        sleep 0.25
    done
    [ -n "$H_EMP" ] || { echo "tray-menu mode: no closed frame could be grabbed"; KEEP_WORK=1; exit 1; }

    # Drive the seam: pop the menu for the stub item. The reply is the machine claim — `tray menu n`
# with n ≥ 1 means menu_model arrived populated. Classified on words, not the exit code.
    MENU_BEFORE="$(grep -ac "cattinum tray: menu $TRAY_SNI_ID " "$PIDDIR/ui.log" 2>/dev/null || true)"
    MENU_BEFORE="${MENU_BEFORE:-0}"
    TM_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum trayMenu "$TRAY_SNI_ID" 2>/dev/null || true)"
    TM_KIND="$(nested_tray_reply_of "$TM_REPLY")"
    TM_COUNT="${TM_REPLY#tray menu }"
    sleep 1.2
    nested_grim "$WORK/$STEM-menu.png" 3 || { echo "tray-menu mode: grim on menu failed"; KEEP_WORK=1; exit 1; }
    MENU_AFTER="$(grep -ac "cattinum tray: menu $TRAY_SNI_ID " "$PIDDIR/ui.log" 2>/dev/null || true)"
    MENU_AFTER="${MENU_AFTER:-0}"

    if [ "$TM_KIND" != menu ]; then
        echo "tray-menu mode: the seam did not report a populated menu (reply '$TM_REPLY' → kind '$TM_KIND')."
        echo "          the dbusmenu stub did not become a menu_model — this is the spec §9 population risk."
        echo "          record as a Human-AC todo with this reason; do NOT publish a fake. Nothing published."
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi
    case "$TM_COUNT" in
        ''|*[!0-9]*) TM_COUNT=0 ;;
    esac
    if [ "$TM_COUNT" -lt 1 ]; then
        echo "tray-menu mode: the menu model reported 0 items ('$TM_REPLY') — an empty menu is not evidence."
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi
    if [ "$MENU_AFTER" -le "$MENU_BEFORE" ]; then
        echo "tray-menu mode: no 'cattinum tray: menu $TRAY_SNI_ID' witness line appeared — the seam never reached"
        echo "          the mounted popover, so a frame would be credited to a stray surface."
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi
    H_MNU=$(sha256sum "$WORK/$STEM-menu.png" | cut -d' ' -f1)
    if [ "$H_MNU" = "$H_EMP" ]; then
        echo "tray-menu mode: the menu frame is byte-identical to closed ($H_MNU)."
        echo "          the clock is frozen, so the popover never painted any new pixel — record as a Human-AC"
        echo "          todo with this reason; do NOT publish a fake. Nothing published."
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi

    # Dismiss contract: opening a registry panel must pop the menu down (popups.onYield → the Tray
    # hook). syspanel is always registered, so the toggle takes the slot and runs the yield for a
# surface close() itself cannot reach (a Gtk popover, not an Astal.Window).
    DISMISS_BEFORE="$(grep -ac "cattinum tray: dismissed " "$PIDDIR/ui.log" 2>/dev/null || true)"
    DISMISS_BEFORE="${DISMISS_BEFORE:-0}"
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum togglePanel syspanel >/dev/null 2>&1 || true
    sleep 1
    DISMISS_AFTER="$(grep -ac "cattinum tray: dismissed " "$PIDDIR/ui.log" 2>/dev/null || true)"
    DISMISS_AFTER="${DISMISS_AFTER:-0}"
    if [ "$DISMISS_AFTER" -le "$DISMISS_BEFORE" ]; then
        echo "tray-menu mode: opening another panel did not dismiss the popover (no 'cattinum tray: dismissed' witness)."
        echo "          the ≤1-open invariant would be broken — a tray menu could float over an open panel."
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi

    # Error gate: the UI must not have logged an app-graph error during any of this.
    TM_ERRS=$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l)
    if [ "$TM_ERRS" -ne 0 ]; then
        echo "tray-menu mode: the UI logged $TM_ERRS error line(s) —"; grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        stop_tray_stub
        KEEP_WORK=1; exit 1
    fi

    # Teardown the stub the same way the tray mode does: unregister, then stop the recorded pid.
    DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" gdbus call --session \
        -d org.kde.StatusNotifierWatcher -o /StatusNotifierWatcher \
        -i org.kde.StatusNotifierWatcher -m UnregisterStatusNotifierItem \
        "$EXPECTED_ITEM" >/dev/null 2>&1 || true
    stop_tray_stub

    for state in closed menu; do
        {
            printf 'evidence %s — tray-%s\n' "$STEM" "$state"
            printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
            printf '%-24s %s\n' 'seam:' "CATTINUM_TRAY_MENU=1 — the request door pops the popover; a plain run never exposes it"
            printf '%-24s %s\n' 'stub:' "menu-stub SNI $EXPECTED_ITEM, SNI_MENU=1 → exports com.canonical.dbusmenu at /Menu"
            printf '%-24s %s\n' 'watcher host:' "org.kde.StatusNotifierWatcher owned by pid $TRAY_OWNER_PID (this capture's UI, via AstalTray)"
            printf '%-24s %s\n' 'tray-menu state:' "$state — closed=tray tile with popover down, menu=dbusmenu model shown ($TM_COUNT items)"
            printf '%-24s %s\n' 'seam reply:' "$TM_REPLY"
            printf '%-24s %s\n' 'sha256 tray-closed:' "$H_EMP"
            printf '%-24s %s\n' 'sha256 tray-menu:' "$H_MNU"
            printf '%-24s %s\n' 'two states differ:' "yes (byte-distinct, asserted) — the frozen clock leaves the popover as the only author"
            printf '%-24s %s\n' 'menu populated:' "tray menu $TM_COUNT — the importer turned the stub's dbusmenu into a non-empty menu_model (the model, not a copy, is counted)"
            printf '%-24s %s\n' 'dismiss:' "opening syspanel ran the popups.onYield hook ('cattinum tray: dismissed' $DISMISS_BEFORE → $DISMISS_AFTER) — a popover is not a registry slot"
            printf '%-24s %s\n' 'isolation:' "private session bus $BUS_ADDR; hermetic config — no desktop tray item can reach this watcher (L6)"
            printf '%-24s %s\n' 'bar clock:' "frozen via CATTINUM_UI_TICK_MS=$CATTINUM_UI_TICK_MS; the popover paints on the seam, not on the timer"
            printf '%-24s %s\n' 'ui error lines:' "$TM_ERRS"
            printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
            printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        } > "$WORK/$STEM-$state.txt"
    done
    echo "tray-menu measured: menu stub registered ($EXPECTED_ITEM, $TM_COUNT-item dbusmenu); closed→menu via seam ($MENU_BEFORE → $MENU_AFTER open witness); opening syspanel dismissed the popover ($DISMISS_BEFORE → $DISMISS_AFTER dismiss witness); two distinct frames (clock frozen)"
fi
# The exec door. Every S3 surface that runs a shell command (screenshot,
# runner) reaches the compositor through compositor.exec → hl.dsp.exec_cmd, and
# The rule forbids believing a dispatch until its effect is read. So before any panel is
# built on the door, the harness proves the nested compositor actually runs a command
# whose side-effect is observable: dispatch a touch, then LOOK for the file. The verdict
# is `nested_exec_verdict_of`, keyed on the file alone — never on `ok`. inert stops the
# stage here (exit 1 EXEC_DOOR_INERT), not at a later panel that assumed the door worked.
if [ "${CATTINUM_NESTED_EXEC_PROBE:-0}" = "1" ]; then
    command -v hyprctl >/dev/null 2>&1 || { echo "MISSING hyprctl (the exec door is dispatched through the compositor)"; exit 1; }
    # The witness lives in PIDDIR, not $WORK: publish() moves every $WORK/* into
    # docs/evidence, and the touch file is a probe instrument, not evidence (it would
    # commit as a stray file). PIDDIR is this run's own runtime namespace and never the repo.
    PROBE="$PIDDIR/exec-probe-$$"
    # The exact request the door builds for a quote-free path: compositor.exec("touch …")
    # emits hl.dsp.exec_cmd("touch …"). Dispatching that here is the compositor's exec
    # path, the same one the UI reaches via AstalHyprland.dispatch (as every mode above
    # treats hyprctl dispatch as equivalent to the door).
    hyprctl -i "$NESTED_IS" dispatch "hl.dsp.exec_cmd(\"touch $PROBE\")" >/dev/null 2>&1 || true
    EXEC_FOUND=no
    for _ in $(seq 1 10); do
        [ -e "$PROBE" ] && { EXEC_FOUND=yes; break; }
        sleep 0.3
    done
    rm -f "$PROBE"   # instrument only; removed the moment its existence is read
    EXEC_VERDICT="$(nested_exec_verdict_of "$EXEC_FOUND")"
    for _f in "$WORK/$STEM-without-bar.txt" "$WORK/$STEM-with-bar.txt"; do
        [ -e "$_f" ] && printf '%-24s %s\n' 'exec door:' "$EXEC_VERDICT (hl.dsp.exec_cmd touch ran in nested, witness file seen=$EXEC_FOUND)" >> "$_f"
    done
    echo "exec_door=$EXEC_VERDICT"
    if [ "$EXEC_VERDICT" = "inert" ]; then
        echo "EXEC_DOOR_INERT: the nested session accepted hl.dsp.exec_cmd but no file appeared."
        echo "  The compositor's exec door produces no observable side-effect here, so"
        echo "  screenshot and runner cannot stand on it — the door must"
        echo "  reopen on this measurement (the earlier precedent). The stage stops at the probe."
        KEEP_WORK=1
        exit 1
    fi
    echo "exec door live: the side effect was read from disk, not inferred from the exit code."
fi
# Scene 1: the hidden-window budget. A panel's window is built on its first
# open, so "the cost of every hidden panel" only exists once each panel
# has been materialised and hidden again. The roster is read from the running UI
# (`qs ipc --any-display call cattinum panels`), never from a list duplicated in this script: a
# copy would keep reporting a full scene after a stage added a window nobody
# cycles. Every name must log exactly one open and one close, and the compositor
# must count the same cattinum surfaces it did before the cycle — otherwise the
# session tools/perf.sh measures is not the scene the ledger claims.
if [ "${CATTINUM_NESTED_PERF_HIDDEN:-0}" = "1" ]; then
    PANELS_REPLY="$(DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" timeout 10 \
        qs ipc --any-display call cattinum panels 2>/dev/null)"
    if ! PANEL_NAMES="$(nested_panel_names_of "$PANELS_REPLY")"; then
        echo "hidden scene: the UI did not report a panel roster (reply was: '${PANELS_REPLY:-<empty>}')"
        echo "          nothing is published — a scene measured over zero windows is not the S2 budget."
        KEEP_WORK=1
        exit 1
    fi
    PANEL_LIST="$(printf '%s,' $PANEL_NAMES)"
    PANEL_LIST="${PANEL_LIST%,}"
    PANEL_COUNT="$(printf '%s\n' $PANEL_NAMES | wc -l | tr -d ' ')"
    SURF_REST="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"

    for PANEL in $PANEL_NAMES; do
        # Two toggles per panel, each bounded: the first maps the window, the
        # second hides it. A request that does not come back is the run failing,
        # not a panel being skipped.
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" timeout 10 \
            qs ipc --any-display call cattinum togglePanel "$PANEL" >/dev/null 2>&1; then
            echo "hidden scene: toggle $PANEL (open) did not reach the UI on the private bus"
            KEEP_WORK=1
            exit 1
        fi
        sleep 0.4
        if ! DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" timeout 10 \
            qs ipc --any-display call cattinum togglePanel "$PANEL" >/dev/null 2>&1; then
            echo "hidden scene: toggle $PANEL (close) did not reach the UI on the private bus"
            KEEP_WORK=1
            exit 1
        fi
        sleep 0.4
    done

    SURF_END="$(nested_cattinum_surface_count "$(hyprctl -i "$NESTED_IS" -j layers 2>/dev/null)")"
    for PANEL in $PANEL_NAMES; do
        opens="$(grep -ac "cattinum panel: open $PANEL$" "$PIDDIR/ui.log" 2>/dev/null || true)"
        closes="$(grep -ac "cattinum panel: close $PANEL$" "$PIDDIR/ui.log" 2>/dev/null || true)"
        opens="${opens:-0}"
        closes="${closes:-0}"
        if [ "$opens" -ne 1 ] || [ "$closes" -ne 1 ]; then
            echo "hidden scene: $PANEL logged open=$opens close=$closes, expected 1 and 1 —"
            echo "            the registry did not take (or did not release) the slot, so the"
            echo "            window whose RSS is being budgeted never existed."
            KEEP_WORK=1
            exit 1
        fi
    done
    if [ "$SURF_END" -ne "$SURF_REST" ]; then
        echo "hidden scene: the cycle left $SURF_END cattinum layer surfaces, resting value was $SURF_REST —"
        echo "            something is still mapped, so the RSS below is not the hidden-window cost."
        KEEP_WORK=1
        exit 1
    fi
    # Re-graded after the cycle: an error the UI logged while materialising the
    # windows must not be hidden by a count taken before it happened.
    HIDDEN_ERRS="$(grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" 2>/dev/null | grep -avE "$LIB_PATTERN" | wc -l | tr -d ' ')"
    if [ "$HIDDEN_ERRS" -ne 0 ]; then
        echo "hidden scene: the UI logged $HIDDEN_ERRS error line(s) across the cycle —"
        grep -aiE "$OUR_PATTERN" "$PIDDIR/ui.log" | grep -avE "$LIB_PATTERN"
        KEEP_WORK=1
        exit 1
    fi

    nested_grim "$WORK/$STEM-hidden.png" || { echo "hidden scene: grim on the resting state failed"; exit 1; }
    HIDDEN_SHA="$(sha256sum "$WORK/$STEM-hidden.png" | cut -d' ' -f1)"
    {
        printf 'evidence %s — hidden-window scene (S2 budget, scene 1)\n' "$STEM"
        printf '%-24s %s\n' 'run:' "pid $RUN_ID, commit $COMMIT7, captured $(date +%FT%T%z)"
        printf '%-24s %s\n' 'roster source:' "qs ipc --any-display call cattinum panels — the UI's own registry, not a list in tools/nested.sh"
        printf '%-24s %s\n' 'panels cycled:' "$PANEL_COUNT ($PANEL_LIST) — each opened once, closed once"
        for PANEL in $PANEL_NAMES; do
            printf '%-24s %s\n' "witness $PANEL:" "1 open / 1 close line in ui.log (asserted equal to 1)"
        done
        printf '%-24s %s\n' 'compositor surfaces:' "cattinum layers $SURF_REST before the cycle → $SURF_END after (equal = nothing left mapped). The sensor is not dead at zero: mapping a panel raises it, measured 0 → 1 at the S2 stage"
        printf '%-24s %s\n' 'sha256 hidden-scene:' "$HIDDEN_SHA"
        printf '%-24s %s\n' 'ui error lines:' "$HIDDEN_ERRS"
        printf '%-24s %s\n' 'frame source:' "the nested output itself (grim, no crop) — instance cattinum"
        printf '%-24s %s\n' 'display:' "$NESTED_DISPLAY (nested, instance cattinum)"
        printf '%-24s %s\n' 'hyprland state:' "HYPRLAND_INSTANCE_SIGNATURE=$NESTED_IS (nested, not the live session)"
    } > "$WORK/$STEM-hidden.txt"
    echo "hidden scene measured: $PANEL_COUNT panel(s) [$PANEL_LIST] each built and hidden (1 open / 1 close), surfaces back to resting $SURF_END, $HIDDEN_ERRS error lines"
fi

# Recompute the real-bus digest now — after the UI had its whole life in
# this run — and refuse to publish if it moved. A name that appeared or changed
# owner here is our capture speaking the desktop's bus instead of the private one.
REAL_SHA_AFTER="$(real_bus_sha)"
if [ "$REAL_SHA_AFTER" != "$REAL_SHA_BEFORE" ]; then
    echo "the REAL session bus changed across this run (before $REAL_SHA_BEFORE, after $REAL_SHA_AFTER)."
    echo "       A private-bus capture must leave io.Astal.cattinum absent and the daemon names untouched;"
    echo "       this run leaked onto the session bus, so nothing is published."
    KEEP_WORK=1
    exit 1
fi
BUS_LINES="dbus_private_socket: $BUS_SOCKET
real_bus_sha_before: $REAL_SHA_BEFORE
real_bus_sha_after: $REAL_SHA_AFTER
real_bus_untouched: yes"
for f in "$WORK"/*.txt; do
    [ -e "$f" ] && printf '%s\n' "$BUS_LINES" >> "$f"
done
echo "real bus untouched: yes (sha $REAL_SHA_AFTER)"

# Publishing is the last thing a green run does. Everything above wrote into a
# per-run staging area, so a run that failed anywhere left no frame in
# docs/evidence: not half a pair, and not a file that could be read as this
# run's result when it is really the previous one's.
publish() {
    local f name moved=0
    # Only a file named for this run's stem is evidence (L-E1). Anything else in staging is a
# scene's own fixture tree — the launcher roots, the isolated XDG_DATA_HOME a capture
# writes into — and moving one into docs/evidence would commit a test artifact as if
    # it were a frame: measured 2026-11-30, a cross-device `mv` of a staged directory half-copied
    # it and left docs/evidence/xdg-data behind. A directory therefore stays where it is and goes
    # with the staging dir; a file that is not named for the stem is a misnamed frame, and the
    # run refuses to publish anything under that doubt.
    for f in "$WORK"/*; do
        [ -e "$f" ] || continue
        name="$(basename "$f")"
        if [ -d "$f" ]; then
            printf 'staging fixture, not evidence: %s\n' "$name"
            continue
        fi
        case "$name" in
            "$STEM-"*) : ;;
            *)
                printf 'stray file in the staging dir: %s — evidence must be named %s-…\n' \
                    "$name" "$STEM" >&2
                return 1
                ;;
        esac
    done
    for f in "$WORK"/"$STEM"-*; do
        [ -e "$f" ] || continue
        mv -f "$f" "$OUT/$(basename "$f")" || return 1
        moved=$(( moved + 1 ))
    done
    # A run that staged nothing has no result to publish, and saying so is not a green line.
    [ "$moved" -gt 0 ]
}
publish || { echo "could not publish the staged evidence into docs/evidence"; exit 1; }

# A caller that has to measure the live session (tools/perf.sh) needs the
# nested compositor and the UI to outlast this script's own 7 s. The hold runs
# only after every assertion above has passed, so a failed capture never sits on
# the machine; teardown still belongs to the trap, and the caller must raise
# CATTINUM_NESTED_SECONDS so the nested Hyprland does not timeout mid-window.
# Leaving is cooperative, not by signal: a trapped TERM would land in the
# `sleep` and the EXIT trap would never run, leaving our UI process on the
# machine. The stop file is in our own pidfile directory and is cleared at start.
if [ "${CATTINUM_NESTED_HOLD:-0}" -gt 0 ]; then
    echo "holding the nested session for ${CATTINUM_NESTED_HOLD}s (CATTINUM_NESTED_HOLD)"
    hold_until=$(( SECONDS + CATTINUM_NESTED_HOLD ))
    while [ "$SECONDS" -lt "$hold_until" ] && [ ! -e "$PIDDIR/hold.stop" ]; do
        sleep 1
    done
fi

echo "evidence published: $OUT/$STEM-{without-bar,with-bar}.{png,txt}$CLICK_FILES"
