#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# The read-only half of tools/nested.sh: every decision a capture makes about
# geometry, workspaces and window state is computed here, from a JSON string,
# and returns a string. Nothing in this file opens a window, talks to a socket
# or touches a process, which is what lets tools/nested-test.sh run the whole
# decision table offline against recorded fixtures.
#
# Shapes were read off Hyprland 0.57.2 on 2026-11-27, not recalled: `clients`
# nests a whole `"workspace":{…}` object between `size` and `class`, and a layer
# surface's x/y/w/h are in the output's *logical* pixels while the parent window
# rect is in physical ones.

# One client object per line, by brace depth. A `},{"` split used to glue
# firefox's rectangle to our class and crop the wrong window (measured).
nested_client_objects() {
    printf '%s' "${1:-}" | tr -d ' \n' | awk '
        { depth = 0; buf = ""; n = length($0)
          for (i = 1; i <= n; i++) {
              c = substr($0, i, 1)
              if (c == "{") { depth++; if (depth == 1) { buf = "{"; continue } }
              if (c == "}") { depth--; if (depth == 0) { print buf "}"; buf = ""; continue } }
              if (depth >= 1) buf = buf c
          }
        }'
}

# A one-line array/object of the shape `"key":[a,b]`.
nested_pair_of() { printf '%s' "${1:-}" | grep -oP "\"$2\":\\[\\K[0-9-]+,[0-9-]+" | head -1; }

nested_at_of()      { nested_pair_of "${1:-}" at; }
nested_size_of()    { nested_pair_of "${1:-}" size; }

# "WxH" of the nested framebuffer, from `monitors -j`. In 0.57.2 the reported
# width/height are the physical pixels the output is rendered in (measured: the
# whole-output grim is 950x1148 and the same numbers come out of monitors, while
# a layer surface spans 475 of them at scale 2), which is what makes the parent
# window rect and the nested output the same size.
#
# One output only. With two, "the first one" is a guess about which screen the
# nested window is painted on, so both readers here refuse instead of guessing.
nested_output_size_of() {
    local flat w h
    flat="$(printf '%s' "${1:-}" | tr -d ' \n')"
    [ "$(printf '%s' "$flat" | grep -o '"width":' | wc -l | tr -d ' ')" = 1 ] || return 0
    w="$(printf '%s' "$flat" | grep -oP '"width":\K[0-9]+' | head -1)"
    h="$(printf '%s' "$flat" | grep -oP '"height":\K[0-9]+' | head -1)"
    { [ -n "$w" ] && [ -n "$h" ]; } || return 0
    printf '%sx%s' "$w" "$h"
}

# grim wants "x,y WxH"; an object without either half yields "" so the caller
# refuses instead of capturing the whole screen.
nested_crop_of() {
    local at size
    at="$(nested_at_of "${1:-}")"
    size="$(nested_size_of "${1:-}")"
    { [ -n "$at" ] && [ -n "$size" ]; } || return 0
    printf '%s,%s %sx%s' "${at%,*}" "${at#*,}" "${size%,*}" "${size#*,}"
}

# The id inside the nested `"workspace":{"address":"1","id":1,…}` object. The
# outer object has other ids, so the match has to start at the workspace key.
nested_workspace_id_of() {
    printf '%s' "${1:-}" | grep -oP '"workspace":\{[^{}]*"id":\K[0-9]+' | head -1
}

# "true" / "false" / "" (absent) for a boolean field: mapped, hidden, visible.
nested_flag_of() { printf '%s' "${1:-}" | grep -oP "\"$2\":\K(true|false)" | head -1; }

nested_class_of()   { printf '%s' "${1:-}" | grep -oP '"class":"\K[^"]+' | head -1; }

# The bar-band reader's dock counterpart. The dock is the one layer surface
# that is *not* flush to the left edge and still touches the bottom of the output:
# the bar and the wallpaper both start at x=0 and span the full width, while the
# dock (anchored BOTTOM alone) is content-sized and centred, so x>0. Measured
# 2026-11-28: bar (0,0,954,34), wallpaper (0,34,954,540), dock (444,522,66,52) —
# only the dock has x>0 and y+h equal to the output bottom. "ok x y w h", or
# `err none` when no surface fits (the dock is hidden — it has no entries) and
# `err ambiguous:n` when more than one does, which is a panel left open, not a dock.
nested_dock_band_of() {
    local surfaces s x y w h bh maxbh=0 cand="" n=0
    surfaces="$(printf '%s' "${1:-}" | tr -d ' \n' | grep -oE '\{[^{}]*\}' || true)"
    [ -n "$surfaces" ] || { printf 'err none'; return 0; }
    # The output bottom, in the same logical units every surface uses: the largest
    # y+h any layer reaches. The wallpaper reaches it, so the dock does too when it
    # is anchored to a window that spans the full height.
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        y="$(printf '%s' "$s" | grep -oP '"y":\K[0-9]+' | head -1)"
        h="$(printf '%s' "$s" | grep -oP '"h":\K[0-9]+' | head -1)"
        { [ -n "$y" ] && [ -n "$h" ]; } || continue
        bh=$(( y + h ))
        [ "$bh" -gt "$maxbh" ] && maxbh="$bh"
    done <<< "$surfaces"
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        x="$(printf '%s' "$s" | grep -oP '"x":\K[0-9]+' | head -1)"
        y="$(printf '%s' "$s" | grep -oP '"y":\K[0-9]+' | head -1)"
        w="$(printf '%s' "$s" | grep -oP '"w":\K[0-9]+' | head -1)"
        h="$(printf '%s' "$s" | grep -oP '"h":\K[0-9]+' | head -1)"
        { [ -n "$x" ] && [ -n "$y" ] && [ -n "$w" ] && [ -n "$h" ]; } || continue
        # x>0 excludes the full-width bar and wallpaper; y+h==maxbh selects the
        # bottom-most centred surface, which is the dock.
        [ "$x" -gt 0 ] && [ $(( y + h )) -eq "$maxbh" ] || continue
        n=$(( n + 1 )); cand="$x $y $w $h"
    done <<< "$surfaces"
    if [ "$n" = 0 ]; then printf 'err none'; return 0; fi
    if [ "$n" -gt 1 ]; then printf 'err ambiguous:%s' "$n"; return 0; fi
    printf 'ok %s' "$cand"
}

# The bottom edge (logical y + h) of a client, from its `at`/`size` pair. Used to
# show a tiled window is painted *under* the dock band: if the dock reserved a
# strut (EXCLUSIVE), the tiled area would stop at the dock's top and the client's
# bottom would be <= that top. A client bottom below the dock top is the geometric
# witness that the dock floats over the window instead of pushing it.
nested_client_bottom_of() {
    local at size
    at="$(nested_at_of "${1:-}")"
    size="$(nested_size_of "${1:-}")"
    { [ -n "$at" ] && [ -n "$size" ]; } || return 0
    printf '%s' $(( ${at#*,} + ${size#*,} ))
}


# The pid that owns the client. For class `aquamarine` that is the nested
# Hyprland itself, which is the only way to tell OUR nested window from another
# one: a stale instance from a previous run is also class aquamarine, and
# cropping it would photograph the previous run — the exact fake evidence this
# task was written to avoid (measured 2026-11-27).
nested_pid_of()     { printf '%s' "${1:-}" | grep -oP '"pid":\K[0-9]+' | head -1; }

# The one client of class aquamarine owned by the pid we started, or nothing.
nested_pick_window() {
    local candidate pid="$2"
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        [ "$(nested_class_of "$candidate")" = aquamarine ] || continue
        [ "$pid" = "$(nested_pid_of "$candidate")" ] || continue
        printf '%s' "$candidate"
        return 0
    done <<< "$(nested_client_objects "${1:-}")"
}

# `activeworkspace -j` also carries "monitor":"eDP-1" and "monitorID":0, so the
# id is taken from the "id" key alone, first match.
nested_active_id_of() {
    printf '%s' "${1:-}" | tr -d ' \n' | grep -oP '"id":\K[0-9]+' | head -1
}

# The bar band out of a `layers -j` document: the one surface anchored at the
# top-left corner that spans the widest row. `ok x y w h`, or `err <code>` when
# the scene does not answer that description — an ambiguous band is a wrong
# band, so the caller fails closed instead of guessing.
#
# `layers` is an *object* at the top level (output name -> levels -> surfaces),
# so the depth walk that reads `clients` would return the whole document as one
# piece and mix one surface's x with another's h. A layer surface is a leaf
# object, and `{[^{}]*}` is what selects those.
nested_bar_band_of() {
    local surfaces s x y w h n=0 best=0 cand="" band_h seen_y
    local -a ys=()
    surfaces="$(printf '%s' "${1:-}" | tr -d ' \n' | grep -oE '\{[^{}]*\}' || true)"
    [ -n "$surfaces" ] || { printf 'err none'; return 0; }
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        x="$(printf '%s' "$s" | grep -oP '"x":\K[0-9]+' | head -1)"
        y="$(printf '%s' "$s" | grep -oP '"y":\K[0-9]+' | head -1)"
        w="$(printf '%s' "$s" | grep -oP '"w":\K[0-9]+' | head -1)"
        h="$(printf '%s' "$s" | grep -oP '"h":\K[0-9]+' | head -1)"
        { [ -n "$x" ] && [ -n "$y" ] && [ -n "$w" ] && [ -n "$h" ]; } || continue
        ys+=("$y")
        [ "$x" = 0 ] && [ "$y" = 0 ] || continue
        if [ "$w" -gt "$best" ]; then best="$w"; cand="$x $y $w $h"; n=1
        elif [ "$w" -eq "$best" ]; then n=$(( n + 1 ))
        fi
    done <<< "$surfaces"
    if [ "$n" = 0 ]; then printf 'err none'; return 0; fi
    if [ "$n" -gt 1 ]; then printf 'err ambiguous:%s' "$n"; return 0; fi
    # The band is only a band if something begins where it ends: the bar
    # reserves its own height (EXCLUSIVE), so the wallpaper starts at y = bar
    # height. Without that witness the widest top-left surface is the whole
    # output, the accent gradient falls inside the "band", and the pill check
    # silently degrades into the whole-window diff it was written to replace.
    band_h="${cand##* }"
    for seen_y in "${ys[@]}"; do
        [ "$seen_y" = "$band_h" ] && { printf 'ok %s' "$cand"; return 0; }
    done
    printf 'err no-strut-witness'
}

# The layer level of every surface of namespace $2 in a `layers -j` document —
# one line per surface, in document order: "0" background, "1" bottom, "2" top,
# "3" overlay. A surface reached before any level key (or a namespace found
# outside the levels tree) is reported as "none" so callers fail closed, and a
# namespace that is absent prints nothing at all.
#
# The walk is a single left-to-right token scan because `levels` interleaves the
# level keys with their surface arrays in one object: each `"namespace":"…"`
# carries the level key most recently seen before it.
nested_layer_levels_of() {
    local doc stream tok lvl="none"
    doc="$(printf '%s' "${1:-}" | tr -d ' \n')"
    [ -n "$doc" ] || return 0
    stream="$(printf '%s' "$doc" | grep -oE '"[0-3]":\[|"namespace":"[^"]*"' || true)"
    while IFS= read -r tok; do
        [ -n "$tok" ] || continue
        case "$tok" in
            '"'[0-3]'":[') lvl="${tok:1:1}" ;;
            "\"namespace\":\"$2\"") printf '%s\n' "$lvl" ;;
        esac
    done <<< "$stream"
}

# The scale of the single nested output, straight out of `monitors -j`; more
# than one output is a question this harness has no answer for, so it refuses.
nested_scale_of() {
    local flat
    flat="$(printf '%s' "${1:-}" | tr -d ' \n')"
    [ "$(printf '%s' "$flat" | grep -o '"scale":' | wc -l | tr -d ' ')" = 1 ] || return 0
    printf '%s' "$flat" | grep -oP '"scale":\K[0-9.]+' | head -1
}

# The design's accent colour, read from the one file that declares it. A
# constant here would let a design change turn every click run into a no-pill
# run with nobody noticing.
nested_accent_hex() {
    grep -oP 'accent: *"#\K[0-9a-fA-F]{6}' "${1:-}" 2>/dev/null | head -1
}

# Is a point inside a rect? "x,y" against "x,y WxH", both in the same units.
nested_point_in_rect() {
    awk -v p="${1:-}" -v r="${2:-}" 'BEGIN {
        if (split(p, Q, /,/) != 2 || split(r, A, /[ ,x]+/) != 4) exit 2
        exit (Q[1] >= A[1] && Q[1] < A[1] + A[3] && Q[2] >= A[2] && Q[2] < A[2] + A[4]) ? 0 : 1
    }'
}

# Logical output pixels -> physical ones, rounded to the nearest pixel. `awk`
# does the multiply because a scale of 1.5 is legal and shell arithmetic is not.
nested_scale_up() {
    awk -v v="$1" -v s="$2" 'BEGIN { printf "%d", v * s + 0.5 }' 2>/dev/null
}

# The verdict on the accent bounding boxes of the two band frames, each of the
# form "x,y WxH" (or "none"). A pill that repaints in place is not a repaint of
# a *move*, so the two boxes must not touch, and they must travel toward the
# workspace that was asked for. Echoes one of:
#   ok moved-right | ok moved-left | err no-pill-before | err no-pill-after
#   err still-there | err overlap
nested_pill_move_of() {
    local bx bw ax aw dir
    if [ "${1:-none}" = none ]; then printf 'err no-pill-before'; return 0; fi
    if [ "${2:-none}" = none ]; then printf 'err no-pill-after'; return 0; fi
    bx="${1%%,*}"; bx="$(( bx + 0 ))"
    bw="${1##* }"; bw="${bw%x*}"
    ax="${2%%,*}"; ax="$(( ax + 0 ))"
    aw="${2##* }"; aw="${aw%x*}"
    if [ "$ax" -gt $(( bx + bw - 1 )) ]; then dir=right
    elif [ "$bx" -gt $(( ax + aw - 1 )) ]; then dir=left
    else printf 'err overlap'; return 0; fi
    if [ "${3:-}" = "$dir" ]; then printf 'ok moved-%s' "$dir"
    else printf 'err still-there'; fi
}

# Which direction the requested pill sits relative to where we started.
nested_expected_direction() {
    local from="$1" to="$2"
    { [ -n "$from" ] && [ -n "$to" ]; } || return 2
    if [ "$to" -gt "$from" ]; then printf right
    elif [ "$to" -lt "$from" ]; then printf left
    else printf same
    fi
}

# The one place the "is this window ours to photograph" question is answered:
# mapped and shown by the compositor, on the workspace the parent is looking at,
# and not hidden. Echoes `ok` or `err <code>`.
nested_window_verdict() {
    local obj parent_ws
    obj="${1:-}"
    parent_ws="${2:-}"
    [ -n "$obj" ] || { printf 'err no-window'; return 0; }
    [ "$(nested_flag_of "$obj" mapped)" = true ] || { printf 'err unmapped'; return 0; }
    [ "$(nested_flag_of "$obj" visible)" = true ] || { printf 'err not-visible'; return 0; }
    [ "$(nested_flag_of "$obj" hidden)" = false ] || { printf 'err hidden'; return 0; }
    [ -n "$parent_ws" ] || { printf 'err no-parent-workspace'; return 0; }
    [ "$(nested_workspace_id_of "$obj")" = "$parent_ws" ] || { printf 'err other-workspace'; return 0; }
    printf ok
}

# The mapping invariant of a parent-side crop: the nested framebuffer has to be
# the size of the window it is painted into, or every band computed from the
# logical layer geometry lands on the wrong pixels. "WxH" from clients, "WxH"
# from monitors.
nested_crop_matches_output() {
    local crop mon
    crop="${1:-}"
    mon="${2:-}"
    [ -n "$crop" ] && [ -n "$mon" ] || return 2
    [ "${crop##* }" = "$mon" ]
}

# The bar is anchored left and right, so its band is exactly as wide as the
# window it is painted in. Band and crop disagreeing in width means the
# logical->physical mapping is wrong, and a wrong mapping photographs the wrong
# pixels, so the caller refuses instead of narrowing the claim.
nested_band_matches_crop() {
    awk -v band="${1:-}" -v crop="${2:-}" 'BEGIN {
        if (split(band, A, /[ ,x]+/) != 4 || split(crop, B, /[ ,x]+/) != 4) exit 2
        exit (A[3] == B[3]) ? 0 : 1
    }'
}

# A client of the *nested* session by its title, for a control experiment that has
# to prove something moved rather than trust that `ok` means it moved. Measured
# 2026-11-27: `hl.dsp.exec_cmd("xterm …")` printed `ok` and created no client at
# all, so a control whose state side is not read is not a control.
nested_client_of_title() {
    local o
    while IFS= read -r o; do
        [ -n "$o" ] || continue
        [ "$(printf '%s' "$o" | grep -oP '"title":"\K[^"]*' | head -1)" = "${2:-}" ] || continue
        printf '%s' "$o"
        return 0
    done < <(nested_client_objects "${1:-}")
    return 1
}

# The verdict of the exec-door probe. The only witness is a file the
# dispatched command created on disk: the dispatcher's own `ok` and hyprctl's exit
# status are deliberately NOT inputs, because nested_client_of_title above is a
# comment about exactly that failure — `hl.dsp.exec_cmd("xterm …")` printed `ok` and
# created nothing. A command that ran leaves its mark; one that did not, does
# not. Input is the existence the caller read back (`yes`/`no`); output is live/inert.
nested_exec_verdict_of() {
    if [ "${1:-no}" = "yes" ]; then printf 'live'; else printf 'inert'; fi
}

# The clipboard van decision. `nested.sh` must know, before it trusts
# a clipboard frame, whether the daemon was told to own the clipboard at all — and it
# reads the same variable the daemon reads (`CATTINUM_CLIPBOARD=="1"`, main.rs), never a
# second source. Off is "no-watch": a plain run never spawns `wl-paste --watch`, so a
# scene that expects content but did not turn the van on is a harness bug, not the
# subject's. The classifier is pure so `nested-test.sh` can grade both branches with no
# daemon; input is the variable's raw value, output is watch/no-watch.
nested_clip_watched_of() {
    if [ "${1:-0}" = "1" ]; then printf 'watch'; else printf 'no-watch'; fi
}

# Reduce a daemon clipboard `list` reply to a structural summary, for the evidence
# `.txt`. This is the L7 instrument on the harness side: it counts `"id"` fields and
# `"pinned":true` flags and deliberately never reads `"text"`, so a benign summary is
# what reaches the evidence file no matter what the clipboard held. A reply that is not
# a clipboard view (no `"items"`) is `rows=0 pinned=0`, never a guess and never an
# error — an absent or malformed feed is a state, matching the UI's own honesty rule.
nested_clip_summary_of() {
    local json="${1:-}" rows pinned
    case "$json" in
        *'"items"'*) : ;;
        *) printf 'rows=0 pinned=0'; return 0 ;;
    esac
    rows="$(printf '%s' "$json" | grep -o '"id":' | wc -l | tr -d ' ')"
    pinned="$(printf '%s' "$json" | grep -o '"pinned":true' | wc -l | tr -d ' ')"
    printf 'rows=%s pinned=%s' "$rows" "$pinned"
}

# Classify the `qs ipc call cattinum launcher <query>` seam reply. The panel owns the
# search decision, so it answers either "searched …" (the seam reached the open panel) or a
# refusal string ("no launcher panel registered" / "launcher refused"). Mirrors
# nested_clip_watched_of: a structured yes/no the run asserts on, never the exit code alone.
nested_launcher_reply_of() {
    case "${1:-}" in
        searched*) printf 'ok' ;;
        *) printf 'refused' ;;
    esac
}

# Reduce a daemon launcher `search` reply to a row count for the evidence `.txt`. This is
# the L6/L7 instrument on the harness side, exactly as nested_clip_summary_of is for the
# clipboard: it counts `"path":` fields and deliberately never prints a path, so the scanned
# filesystem — even the user's own tree, if a scene ever pointed at it — stays out of the
# evidence file. A reply that is not a search view (no `"files"`) is `files=0`, never a guess.
nested_launcher_summary_of() {
    local json="${1:-}" files
    case "$json" in
        *'"files"'*) : ;;
        *) printf 'files=0'; return 0 ;;
    esac
    files="$(printf '%s' "$json" | grep -o '"path":' | wc -l | tr -d ' ')"
    printf 'files=%s' "$files"
}

# Classify the `qs ipc call cattinum calendar <delta>` seam reply. The panel
# owns the navigation decision, so it answers either "shifted ±N" (the seam moved the open
# month) or a refusal ("no calendar panel registered" / "calendar refused" for a non-integer
# delta). Like nested_launcher_reply_of this is a structured yes/no the run asserts on, never
# the exit code alone — and unlike the launcher there is no daemon view to reduce, because the
# calendar is pure date arithmetic, so the only harness-side claim is that the seam moved it.
nested_calendar_reply_of() {
    case "${1:-}" in
        shifted*) printf 'ok' ;;
        *) printf 'refused' ;;
    esac
}

# Classify the `ags request -i cattinum runner <command…>` seam reply. The
# runner answers "dispatched" when the allowlist accepted the argv[0] and the door took the request
# (never "the process ran"), "blocked" when the pure resolver refused it, and the harness drives a
# command outside the allowlist, so a `blocked` here is the positive witness that the allowlist —
# not a crash — is what stopped it. Any other string ("no runner panel registered", "usage: …")
# means the seam never reached a panel, so the scene asserts on this word rather than on the
# request's exit code.
nested_runner_reply_of() {
    case "${1:-}" in
        blocked) printf 'blocked' ;;
        dispatched) printf 'dispatched' ;;
        *) printf 'refused' ;;
    esac
}

# Classify the `qs ipc call cattinum trayMenu <id>` seam reply. The tray-menu door
# answers "tray menu <n>" when the item advertised a populated dbusmenu the importer turned into a
# model with n rows, "tray empty" when the item exists but has no menu, "tray refused" for a blank id,
# and "no tray mounted" when no Tray widget installed the hook. The scene drives a stub that DOES
# export com.canonical.dbusmenu, so a `menu` here — with n ≥ 1 — is the positive witness the
# appmenu importer reached the stub over the private bus, not that a fake was drawn. Any other word
# means the menu never populated (the spec §9 risk), so the scene asserts on this word rather than the
# request's exit code.
nested_tray_reply_of() {
    case "${1:-}" in
        "tray menu "*) printf 'menu' ;;
        "tray empty"*) printf 'empty' ;;
        "tray refused"*) printf 'refused' ;;
        "no tray mounted"*) printf 'unmounted' ;;
        *) printf 'unknown' ;;
    esac
}

# The descendant pid tree of <pid>, one pid per line — used to attribute a D-Bus name to the
# process this capture actually started, by parent pid and never by a name match (L1).
nested_pid_tree() {
    local p="$1" c
    printf '%s\n' "$p"
    for c in $(ps -o pid= --ppid "$p" 2>/dev/null); do
        nested_pid_tree "$c"
    done
}

# The unix pid owning org.kde.StatusNotifierWatcher on the session bus at <bus>, or empty when no
# one hosts it. Two busctl calls: name → :owner, owner → pid. The tray-menu scene asserts the host is
# a pid inside this run's tree before crediting a frame to AstalTray rather than a foreign tray host.
nested_sni_watcher_owner_pid() {
    local bus="$1" owner
    owner="$(DBUS_SESSION_BUS_ADDRESS="$bus" busctl --user call org.freedesktop.DBus \
        /org/freedesktop/DBus org.freedesktop.DBus GetNameOwner s org.kde.StatusNotifierWatcher 2>/dev/null \
        | sed -n 's/.*"\(:[^"]*\)".*/\1/p')"
    [ -n "$owner" ] || { printf ''; return 0; }
    DBUS_SESSION_BUS_ADDRESS="$bus" busctl --user call org.freedesktop.DBus \
        /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s "$owner" 2>/dev/null \
        | grep -oE '[0-9]+' | head -1
}

# How many times the bar reported that its model reached workspace <target>. The
# process witness of a real interaction: the UI's own words, not a guess from a
# frame that cannot change here. Counts transitions, so a session that was
# already showing the target contributes nothing it did not actually witness.
nested_bar_witness_count() {
    printf '%s' "${1:-}" | grep -c "cattinum bar: workspace [0-9][0-9]* -> ${2:-}\$" 2>/dev/null || true
}

# Does the control have to look at the client's workspace before it can move it?
# `hl.dsp.window.move` acts on the focused window, and a click onto an empty
# workspace leaves none — measured 2026-11-27: the control printed `ok`, moved
# nothing, and the run could only report `ungraded`. Echoes yes or no.
nested_control_needs_focus_of() {
    local view="${1:-}" client="${2:-}"
    [ -n "$client" ] || { printf no; return 0; }
    if [ "$view" = "$client" ]; then printf no
    else printf yes
    fi
}

# Whether the capture path is able to see a change at all. The caller has to bring
# a witnessed state side (`ok` when the nested compositor itself confirms the
# subject moved); without it the instrument is `ungraded`, which forfeits the pixel
# layer the same way `inert` does but must not be reported as a blind capture.
# Claiming `inert` without a witness, or "the bar did not repaint" without a live
# instrument, is the over-claim that made the old harness accuse a working UI.
nested_capture_verdict_of() {
    local state="${1:-}" a="${2:-}" b="${3:-}"
    [ "$state" = ok ] || { printf 'ungraded %s' "${state#err }"; return 0; }
    { [ -n "$a" ] && [ -n "$b" ]; } || { printf 'ungraded no-frames'; return 0; }
    if [ "$a" != "$b" ]; then printf live
    else printf inert
    fi
}

# ---------------------------------------------------------------- W1/W2/W3
# The bar-frame contract. Pixels are not the witness on this machine: the
# screencopy of the nested window is stale on its own account (SAFETY 5b), so a
# repaint is graded on three layers one process's own stream can carry — W1 the
# model logged its transition, W2 a widget's property read back from inside the
# process, W3 the client handed a buffer to the compositor afterwards.
#
# What the first real run (2026-11-28, 00:45) measured about the files, so the
# parsers match the instrument and not a remembered shape:
#   - WAYLAND_DEBUG goes to stderr, so the transcript and the bar's own log lines
#     interleave in ONE file (ui.log): a marker line's POSITION in that stream
#     orders it against the commits around it, across both clock formats.
#   - line format: objects are `name#id`, outgoing requests carry `->`, and the
#     commit line ends without parentheses:
#     [17:45:16.976968] {mesa vk display queue}  -> wl_surface#119.commit()
#   - the same object appears from both directions, so only `->` lines are the
#     client submitting a frame; and a surface is named by the layer-shell call
#     that configures it — `set_exclusive_zone(<barHeight>)` is the bar reserving
#     its own height, the only such call in the process (measured).
#   - the bar surface also repaints on its own (a tray cell damaged at 60 Hz was
#     measured), so a commit AFTER the event proves nothing by itself. What
#     proves it is a commit that damages a region the spontaneous frames of the
#     same run never damaged: the event's own pixels.
# An empty file is zero, never an error: a check that fails on absence is a check
# that passes on a truncated file.
nested_ui_commits() {
    printf '%s' "${1:-}" |
        grep -cE -- '-> +(wl|wp|zwp|zwlr|xdg)[a-z_]*#[0-9]+\.commit' 2>/dev/null || true
}

nested_ui_surface_commits() {
    printf '%s' "${1:-}" |
        grep -cE -- '-> +wl_surface#[0-9]+\.commit' 2>/dev/null || true
}

# Outgoing commits of one surface after the LAST line carrying the marker —
# counted by position in the interleaved stream, so no clock conversion is
# needed between the log format and the transcript format. -1 when the marker
# is absent: "after" is undefined, not zero, and the caller must not grade.
nested_ui_surface_commits_after() {
    local text="${1:-}" surface="${2:-}" marker="${3:-}" seen=0 i=0 line
    [ -n "$surface" ] || { printf -- '-1'; return 0; }
    while IFS= read -r line; do
        i=$(( i + 1 ))
        case "$line" in *"$marker"*) seen=$i ;; esac
    done <<<"$text"
    [ "$seen" -gt 0 ] || { printf -- '-1'; return 0; }
    local n=0 k=0
    while IFS= read -r line; do
        k=$(( k + 1 ))
        [ "$k" -gt "$seen" ] || continue
        case "$line" in *"-> "*) ;; *) continue ;; esac
        printf '%s' "$line" | grep -qE -- " -> +wl_surface#${surface}\.commit" && n=$(( n + 1 ))
    done <<<"$text"
    printf '%s' "$n"
}

# Commits of one named surface in a whole text — for a window already sliced by
# the caller, where "after" would be meaningless.
nested_ui_surface_commits_of() {
    local text="${1:-}" surface="${2:-}"
    [ -n "$surface" ] || { printf 0; return 0; }
    printf '%s' "$text" | grep -cE -- " -> +wl_surface#${surface}\.commit" 2>/dev/null || true
}

# The bar's own surface: the newest layer-surface configuration with an
# exclusive zone equal to the height the token sheet gives the bar, resolved
# through the layer call that names its wl_surface. Empty when no surface
# reserves anything — the bar is not in the compositor's layers.
nested_ui_bar_surface() {
    local text="${1:-}" zone="${2:-}" layer line
    zone="${zone:-28}"
    layer="$(printf '%s' "$text" | grep -aE -- "zwlr_layer_surface_v1#[0-9]+\.set_exclusive_zone\($zone\)" |
        tail -1 | sed -nE 's/.*(zwlr_layer_surface_v1#[0-9]+)\..*/\1/p')"
    [ -n "$layer" ] || return 0
    printf '%s' "$text" | grep -aF -- "$layer," | tail -1 |
        sed -nE 's/.*wl_surface#([0-9]+).*/\1/p'
}

# The damage rectangles attached to the newest commit of a surface. A frame is
# the window from one commit backwards to its predecessor, because GTK attaches
# the buffer, damages it, then commits — measured in the run's own transcript.
nested_ui_frame_damages() {
    local text="${1:-}" surface="${2:-}"
    [ -n "$surface" ] || return 0
    printf '%s' "$text" | awk -v s="$surface" '
        $0 ~ ("-> +wl_surface#" s "\\.commit") {
            if (frame > 0) { for (i = 1; i <= nf; i++) print out[i] }
            frame++; nf = 0
        }
        $0 ~ ("-> +wl_surface#" s "\\.damage_buffer\\(([0-9, ]+)\\)") {
            if (match($0, /\(([0-9, ]+)\)/)) { nf++; out[nf] = substr($0, RSTART + 1, RLENGTH - 2) }
        }
        END { if (frame > 0) for (i = 1; i <= nf; i++) print out[i] }
    ' | tail -8
}

# How many layer surfaces the nested compositor attributes to our namespace. Used
# only as corroboration by the panel mode: a panel mapping adds one cattinum
# surface, so the number moves across the open. It counts a token, not a geometry —
# the surface↔entry association in `layers -j` is not something this harness has a
# fixture for, so it deliberately does not try to read it. Empty/absent input is 0.
nested_cattinum_surface_count() {
    printf '%s' "${1:-}" | tr -d ' \n' | grep -o '"namespace":"cattinum"' | wc -l | tr -d ' '
}

# The panel roster, read from the running UI through `qs ipc call cattinum panels`
# Declared grammar, refused otherwise: one or more tokens of
# [a-z][a-z0-9]* joined by single commas, printed one per line. A `usage:` reply
# (the verb is not mounted) or an empty one exits 1 naming what came back, so a
# scene that was supposed to materialise every hidden panel cannot quietly cycle
# zero of them and still print an RSS number that reads like it measured them.
nested_panel_names_of() {
    local reply="$1"
    if [[ ! "$reply" =~ ^[a-z][a-z0-9]*(,[a-z][a-z0-9]*)*$ ]]; then
        printf 'nested_panel_names_of: not a panel roster: %s\n' "${reply:-<empty>}" >&2
        return 1
    fi
    printf '%s\n' "$reply" | tr ',' '\n'
}

# Capture one frame, tolerating the nested compositor's intermittent screencopy
# miss on a fully static output. With the bar clock frozen and the only client an
# idle `xterm -e sleep`, nothing damages between commits, and Hyprland 0.57.2
# sometimes does not deliver a frame event for such an idle output — measured
# 2026-11-29: `grim` returns "failed to screenshoot all sources" seconds after it
# grabbed the same scene successfully, in the notification, dock and tray modes
# alike. This retries the INSTRUMENT only; the byte-exact assertions on the file
# are unchanged, so a real defect still fails the run — only a transient
# compositor miss is absorbed. The tray item's own registration damages the bar,
# so it is the static control/revert grabs that need this the most.
nested_grim() {
    local path="$1" tries="${2:-8}" i err
    for ((i = 1; i <= tries; i++)); do
        if err="$(grim "$path" 2>&1)"; then
            return 0
        fi
        sleep 0.25
    done
    printf 'nested_grim: grim failed after %s tries: %s\n' "$tries" "$err" >&2
    return 1
}

# The rect the screenshot scene selects, in the units `grim -g` reads. Measured
# 2026-11-27: `monitors -j` reports the nested output's PHYSICAL pixels (950x1148) while a
# layer surface spans 475 of them at scale 2 — grim's geometry is the logical space, so the
# rect is physical/scale, never the printed numbers (a raw rect sits off the output and grim
# silently clips it). A quarter inset on each axis keeps the band away from every edge.
# Prints "x y w h", or nothing when the geometry cannot be read: one output, integer size, a
# positive scale, and a rect with positive area. The scene fails closed on empty.
nested_shot_rect_of() {
    local json="${1:-}" size scale w h calc lx ly lw lh
    size="$(nested_output_size_of "$json")" || return 0
    scale="$(nested_scale_of "$json")" || return 0
    { [ -n "$size" ] && [ -n "$scale" ]; } || return 0
    printf '%s' "$scale" | grep -qE '^[0-9]+(\.[0-9]+)?$' || return 0
    awk -v s="$scale" 'BEGIN { exit !(s + 0 > 0) }' || return 0
    w="${size%x*}"
    h="${size#*x}"
    calc="$(awk -v w="$w" -v h="$h" -v s="$scale" 'BEGIN {
        W = int(w / s); H = int(h / s)
        printf "%d %d %d %d", int(W * 0.25), int(H * 0.25), int(W * 0.5), int(H * 0.5)
    }')"
    read -r lx ly lw lh <<<"$calc"
    [[ "$lx" =~ ^[0-9]+$ && "$ly" =~ ^[0-9]+$ && "$lw" =~ ^[1-9][0-9]*$ && "$lh" =~ ^[1-9][0-9]*$ ]] || return 0
    printf '%s %s %s %s' "$lx" "$ly" "$lw" "$lh"
}

# Classify one `qs ipc call cattinum screenshot <verb>` seam reply. The panel answers the
# rect with `selected …` and the release with `captured`; anything else — including the `capture
# refused` prefix that a naive glob would match — is a refusal the scene fails closed on. Same
# shape as nested_launcher_reply_of: a structured yes/no, never the exit code.
nested_shot_step_of() {
    case "${1:-}" in
        "selected "* | captured) printf 'ok' ;;
        *) printf 'refused' ;;
    esac
}

# The frame name the UI itself witnessed (`cattinum shot: captured cattinum-<stamp>.png`) from ui.log.
# Only the basename crosses into the evidence file — the directory it lives in stays out (L6) —
# and the scene then proves that name exists on disk, so the claim rests on the file rather than
# on the seam's `captured` reply. Empty input yields nothing.
nested_shot_name_of() {
    printf '%s' "${1:-}" \
        | grep -o 'cattinum shot: captured cattinum-[0-9]\{8\}-[0-9]\{6\}\.png' \
        | tail -1 | sed 's/.*captured //'
}

# "WxH" from a PNG's own IHDR, or nothing when the file is not a PNG. Bytes 0-7 are the
# signature and 16-23 the width/height as big-endian integers (ISO/IEC 15948), so this reads
# what a tool actually wrote rather than trusting a filename — the screenshot scene uses it to prove
# `grim -g` honoured the geometry argument instead of grabbing the output.
nested_png_size_of() {
    local f="${1:-}" bytes
    [ -r "$f" ] || return 0
    [ "$(od -An -tx1 -N8 "$f" 2>/dev/null | tr -d ' \n')" = "89504e470d0a1a0a" ] || return 0
    bytes="$(od -An -tu1 -j16 -N8 "$f" 2>/dev/null | tr -s ' \n' '\n' | grep -E '^[0-9]+$')"
    [ "$(printf '%s\n' "$bytes" | grep -c '^[0-9]\+$')" = 8 ] || return 0
    printf '%s\n' "$bytes" | awk 'NR <= 4 { w = w * 256 + $1 } NR > 4 { h = h * 256 + $1 } END { printf "%dx%d", w, h }'
}
