#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# tools/nested-test.sh — the offline half of the visual evidence loop.
#
# Every decision tools/nested.sh makes about JSON, geometry, workspace state and
# window visibility is checked here without a window, without a compositor and
# without a click: the decisions live in tools/nested-lib.sh as pure functions,
# and the fixtures below are transcripts recorded from Hyprland 0.57.2 on
# 2026-11-27 (the occluded run, the tiled run, the nested session's own layers),
# not shapes recalled from memory.
#
# This is the part of the review that could be settled by machine. Since
# the pixel half is additionally conditioned on the L-C control: a frame can only
# accuse a subject once the same instrument has proved it sees a confirmed change.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
. "$REPO/tools/nested-lib.sh"

pass=0
fail=0
check() { # <name> <expected> <actual>
    if [ "$2" = "$3" ]; then
        pass=$(( pass + 1 ))
    else
        fail=$(( fail + 1 ))
        printf 'FAIL %s\n     expected [%s]\n     actual   [%s]\n' "$1" "$2" "$3"
    fi
}
check_rc() { # <name> <expected rc> <actual rc>
    check "$1" "$2" "$3"
}

# ------------------------------------------------------------------ fixtures
# The parent session's client list, as measured: our nested window tiled next to
# a firefox, and a fullscreen window that had our window mapped but NOT visible.
# The nested `"workspace":{…}` sits between `size` and `class`, which is what a
# `},{"` split used to glue to the wrong rectangle.
CLIENTS='[
{"address":"0x55ba1f76fff0","mapped":true,"hidden":false,"visible":true,"acceptsInput":true,
 "at":[6,46],"size":[950,1148],"workspace":{"address":"1","id":1,"type":"normal","name":"1"},
 "floating":false,"monitor":0,"class":"aquamarine","title":"aquamarine-WAYLAND-1","pid":102424},
{"address":"0x55ba1f358560","mapped":true,"hidden":false,"visible":true,"acceptsInput":true,
 "at":[964,46],"size":[950,1148],"workspace":{"address":"1","id":1,"type":"normal","name":"1"},
 "floating":false,"monitor":0,"class":"firefox","title":"So do hoa","pid":1883},
{"address":"0x55ba1f638d80","mapped":true,"hidden":false,"visible":false,"acceptsInput":false,
 "at":[6,46],"size":[1908,1148],"workspace":{"address":"2","id":2,"type":"normal","name":"2"},
 "floating":true,"monitor":0,"class":"aquamarine","title":"aquamarine-WAYLAND-1","pid":99584}
]'
AQUA="$(nested_client_objects "$CLIENTS" | grep -m1 '"class":"aquamarine"')"
HIDDEN_AQUA="$(nested_client_objects "$CLIENTS" | grep -m1 '"visible":false')"
FIREFOX="$(nested_client_objects "$CLIENTS" | grep -m1 '"class":"firefox"')"

# The nested session reporting its own layers: the bar at the top, the wallpaper
# pushed down by the bar's own strut. Both share one namespace, so the band is
# picked by geometry, not by name.
LAYERS='{
"WAYLAND-1": {
    "levels": {
        "0": [],
        "2": [
            {"address":"0x55938115adc0","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"gtk4-layer-shell","pid":102516},
            {"address":"0x559381187090","x":0,"y":28,"w":475,"h":546,"alpha":1,"namespace":"gtk4-layer-shell","pid":102516}
        ],
        "3": []
    }
}}'
LAYERS_AMBIGUOUS='{"OUT":{"levels":{"2":[{"address":"0x1","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"a","pid":1},{"address":"0x2","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"b","pid":1}]}}}'
LAYERS_NO_TOP='{"OUT":{"levels":{"2":[{"address":"0x2","x":0,"y":28,"w":475,"h":546,"alpha":1,"namespace":"a","pid":1}]}}}'
# The failure this rule exists for: if the bar ever stops painting, the wallpaper
# takes the top-left corner and the "band" becomes the whole output — which would
# put the accent gradient inside it and quietly revert the pill check to the
# whole-window diff it replaced.
LAYERS_NO_BAR='{"OUT":{"levels":{"0":[{"address":"0x9","x":0,"y":0,"w":475,"h":574,"alpha":1,"namespace":"gtk4-layer-shell","pid":1}]}}}'
MONITORS_TWO='[{"id":0,"name":"WAYLAND-1","width":950,"height":1148,"scale":2},{"id":1,"name":"WAYLAND-2","width":800,"height":600,"scale":1}]'

# The nested output, measured: 950x1148 physical, scale 2, one monitor named
# WAYLAND-1 — which is why an id has to come from "id" and not from a line match.
MONITORS='[{ "id": 0, "name": "WAYLAND-1", "width": 950, "height": 1148, "x": 0, "y": 0,
   "activeWorkspace": { "address": "1", "id": 1, "type": "normal", "name": "1" },
   "reserved": [0, 56, 0, 0], "scale": 2, "transform": 0, "focused": true }]'
ACTIVE_WS='{"address":"2","id":2,"type":"normal","name":"2","monitor":"eDP-1","monitorID":0,"windows":2}'

# ------------------------------------------------------------------- the parser
check "client list splits into three objects" 3 "$(nested_client_objects "$CLIENTS" | wc -l | tr -d ' ')"
check "aquamarine object is the first one" \
    '{"address":"0x55ba1f76fff0","mapped":true,"hidden":false,"visible":true,"acceptsInput":true,"at":[6,46],"size":[950,1148],"workspace":{"address":"1","id":1,"type":"normal","name":"1"},"floating":false,"monitor":0,"class":"aquamarine","title":"aquamarine-WAYLAND-1","pid":102424}' \
    "$AQUA"
check "crop is OUR window, not the firefox next to it" "6,46 950x1148" "$(nested_crop_of "$AQUA")"
check "the firefox decoy has its own crop" "964,46 950x1148" "$(nested_crop_of "$FIREFOX")"
check "workspace id comes from the nested object" 1 "$(nested_workspace_id_of "$AQUA")"
check "visible flag" true "$(nested_flag_of "$AQUA" visible)"
check "mapped flag" true "$(nested_flag_of "$AQUA" mapped)"
check "hidden flag" false "$(nested_flag_of "$AQUA" hidden)"
check "visible flag of the occluded window" false "$(nested_flag_of "$HIDDEN_AQUA" visible)"
check "pid of our window" 102424 "$(nested_pid_of "$AQUA")"
check "class of our window" aquamarine "$(nested_class_of "$AQUA")"
# The stale-instance case: two aquamarine clients, and only the one we started
# may be cropped.
STALE='[{"address":"0x1","mapped":true,"hidden":false,"visible":true,"at":[6,46],"size":[950,1148],"workspace":{"id":1},"class":"aquamarine","pid":99584},
{"address":"0x2","mapped":true,"hidden":false,"visible":true,"at":[964,46],"size":[950,1148],"workspace":{"id":1},"class":"aquamarine","pid":102424}]'
check "the window is picked by OUR pid, not by class alone" "964,46 950x1148" \
    "$(nested_crop_of "$(nested_pick_window "$STALE" 102424)")"
check "a pid that is not on screen picks nothing" "" "$(nested_pick_window "$STALE" 424242)"
check "a non-aquamarine client is never picked" "" \
    "$(nested_pick_window '{"address":"0x3","mapped":true,"visible":true,"hidden":false,"at":[0,0],"size":[1,1],"workspace":{"id":1},"class":"firefox","pid":102424}' 102424)"
check "an object without geometry yields no crop" "" "$(nested_crop_of '{"class":"aquamarine"}')"
check "active workspace id survives the monitor keys" 2 "$(nested_active_id_of "$ACTIVE_WS")"
check "empty client list yields nothing" "" "$(nested_client_objects '' | head -1)"

# ------------------------------------------------------------------- visibility
check "a mapped, visible window on the shown workspace" ok "$(nested_window_verdict "$AQUA" 1)"
check "the same window while another workspace is on screen" "err other-workspace" \
    "$(nested_window_verdict "$AQUA" 2)"
check "the occluded window is refused" "err not-visible" "$(nested_window_verdict "$HIDDEN_AQUA" 2)"
check "no window at all is refused" "err no-window" "$(nested_window_verdict "" 1)"
check "an unreadable parent workspace is refused" "err no-parent-workspace" \
    "$(nested_window_verdict "$AQUA" "")"
check "an unmapped window is refused" "err unmapped" \
    "$(nested_window_verdict '{"mapped":false,"visible":false,"hidden":false,"at":[0,0],"size":[10,10],"workspace":{"id":1},"class":"aquamarine"}' 1)"

# -------------------------------------------------------------------- geometry
check "the bar band is the top-left, widest surface" "ok 0 0 475 28" "$(nested_bar_band_of "$LAYERS")"
check "two top-left surfaces of equal width are ambiguous, not guessed" \
    "err ambiguous:2" "$(nested_bar_band_of "$LAYERS_AMBIGUOUS")"
check "no surface at the top-left is refused" "err none" "$(nested_bar_band_of "$LAYERS_NO_TOP")"
check "a band nothing reserves below it is the whole output, not a bar" \
    "err no-strut-witness" "$(nested_bar_band_of "$LAYERS_NO_BAR")"
check "an empty document is refused" "err none" "$(nested_bar_band_of "")"
# Panel corroboration: count the surfaces the compositor attributes to our
# namespace. A panel mapping raises it; the count is a token tally, not geometry.
LAYERS_CATTINUM_CLOSED='{"WAYLAND-1":{"levels":{"2":[{"x":0,"y":0,"w":475,"h":28,"namespace":"cattinum"},{"x":0,"y":28,"w":475,"h":546,"namespace":"cattinum"}]}}}'
LAYERS_CATTINUM_OPEN='{"WAYLAND-1":{"levels":{"2":[{"x":0,"y":0,"w":475,"h":28,"namespace":"cattinum"},{"x":0,"y":28,"w":475,"h":546,"namespace":"cattinum"},{"x":400,"y":28,"w":120,"h":180,"namespace":"cattinum"}]}}}'
check "closed counts the two surfaces of the namespace" 2 "$(nested_cattinum_surface_count "$LAYERS_CATTINUM_CLOSED")"
check "an open panel adds one cattinum surface" 3 "$(nested_cattinum_surface_count "$LAYERS_CATTINUM_OPEN")"
check "the count ignores other namespaces" 0 "$(nested_cattinum_surface_count "$LAYERS")"
check "an empty document counts zero" 0 "$(nested_cattinum_surface_count "")"
# Wallpaper layer law: each surface resolves to the level key that holds it.
# The regression this serves: a `visible` applied before `layer` maps the surface
# on the default TOP level and the protocol refuses to demote it — every app then
# hides behind the wallpaper (measured 2026-12-02, hyprctl layers level 2).
LAYERS_WALL_OK='{"WAYLAND-1":{"levels":{"0":[{"w":475,"h":285,"namespace":"cattinum-wallpaper"}],"2":[{"w":475,"h":28,"namespace":"cattinum"}]}}}'
LAYERS_WALL_TOP='{"WAYLAND-1":{"levels":{"2":[{"w":475,"h":28,"namespace":"cattinum"},{"w":475,"h":285,"namespace":"cattinum-wallpaper"}]}}}'
LAYERS_WALL_TWO='{"A":{"levels":{"0":[{"namespace":"cattinum-wallpaper"}]}},"B":{"levels":{"2":[{"namespace":"cattinum-wallpaper"}]}}}'
check "the wallpaper resolves to the level key that holds it" "0" "$(nested_layer_levels_of "$LAYERS_WALL_OK" cattinum-wallpaper)"
check "a top-mapped wallpaper is reported as such, not hidden" "2" "$(nested_layer_levels_of "$LAYERS_WALL_TOP" cattinum-wallpaper)"
check "the level walk is per namespace" "2" "$(nested_layer_levels_of "$LAYERS_WALL_OK" cattinum)"
check "every monitor contributes its own level" "0 2" "$(nested_layer_levels_of "$LAYERS_WALL_TWO" cattinum-wallpaper | tr '\n' ' ' | sed 's/ $//')"
check "a surface outside any levels object fails closed" "none" "$(nested_layer_levels_of '{"junk":[{"namespace":"cattinum-wallpaper"}]}' cattinum-wallpaper)"
check "an absent namespace prints nothing" "" "$(nested_layer_levels_of "$LAYERS_WALL_OK" nope)"
check "an empty document prints nothing" "" "$(nested_layer_levels_of "" cattinum-wallpaper)"
# Scene integrity: the panel roster a measurement cycles through is the one
# the running UI reports, so the grammar has to refuse every shape that is not
# that list — including the reply an older UI gives when the verb is not mounted.
check "the roster becomes one name per line, in registration order" \
    "syspanel quickactions media network" \
    "$(nested_panel_names_of 'syspanel,quickactions,media,network' | tr '\n' ' ' | sed 's/ $//')"
check "a single panel is a complete roster" "syspanel" "$(nested_panel_names_of 'syspanel')"
nested_panel_names_of 'syspanel, quickactions' >/dev/null 2>&1; check_rc "a space after a comma is refused" 1 $?
nested_panel_names_of 'Syspanel' >/dev/null 2>&1; check_rc "a name outside the declared class is refused" 1 $?
nested_panel_names_of 'syspanel,' >/dev/null 2>&1; check_rc "a trailing comma is refused, not an empty token" 1 $?
nested_panel_names_of '' >/dev/null 2>&1; check_rc "an empty reply is refused" 1 $?
nested_panel_names_of 'usage: toggle <name>' >/dev/null 2>&1; check_rc "the usage reply is refused, so a scene cannot cycle zero panels" 1 $?
check "the nested output size" 950x1148 "$(nested_output_size_of "$MONITORS")"
check "the nested output scale" 2 "$(nested_scale_of "$MONITORS")"
check "two outputs give no size, so no crop is claimed" "" "$(nested_output_size_of "$MONITORS_TWO")"
check "two outputs give no scale, so no band is computed" "" "$(nested_scale_of "$MONITORS_TWO")"
nested_crop_matches_output "6,46 950x1148" "950x1148"; check_rc "a crop the size of the output is accepted" 0 $?
nested_crop_matches_output "6,46 1908x1148" "950x1148"; check_rc "a crop that is not is refused" 1 $?
check "logical 475 at scale 2 is 950 physical" 950 "$(nested_scale_up 475 2)"
check "logical 28 at scale 2 is 56 physical" 56 "$(nested_scale_up 28 2)"
check "a fractional scale rounds, it does not truncate" 713 "$(nested_scale_up 475 1.5)"
check "the band spans the window it is painted in" 0 "$(nested_band_matches_crop "0,0 950x56" "6,46 950x1148" >/dev/null; echo $?)"
nested_band_matches_crop "0,0 475x28" "6,46 950x1148" 2>/dev/null
check_rc "a band left in logical pixels is refused" 1 $?

# ------------------------------------------------------------------ the pill
check "1 -> 2 travels right" right "$(nested_expected_direction 1 2)"
check "2 -> 1 travels left" left "$(nested_expected_direction 2 1)"
check "2 -> 2 travels nowhere" same "$(nested_expected_direction 2 2)"
check "a pill that moved right, as asked" "ok moved-right" "$(nested_pill_move_of "98,10 58x36" "172,10 58x36" right)"
check "a pill that moved left, as asked" "ok moved-left" "$(nested_pill_move_of "172,10 58x36" "98,10 58x36" left)"
check "a pill that moved the wrong way" "err still-there" "$(nested_pill_move_of "98,10 58x36" "172,10 58x36" left)"
check "a pill that barely shifted is not a pill that moved" "err overlap" \
    "$(nested_pill_move_of "98,10 58x36" "100,10 58x36" right)"
check "boxes that share a column are the same place" "err overlap" \
    "$(nested_pill_move_of "98,10 58x36" "150,10 58x36" right)"
check "a pill that vanished before" "err no-pill-before" "$(nested_pill_move_of none "172,10 58x36" right)"
check "a pill that vanished after" "err no-pill-after" "$(nested_pill_move_of "98,10 58x36" none right)"
check "boxes that only touch at the edge count as moved" "ok moved-right" \
    "$(nested_pill_move_of "98,10 58x36" "156,10 58x36" right)"

# ------------------------------------------------ what the harness reads itself
check "the accent colour comes from the design's own file" ff9f0a \
    "$(nested_accent_hex "$REPO/shell/Theme.qml")"
check "a file without the token yields nothing, not a guess" "" "$(nested_accent_hex /dev/null)"
nested_point_in_rect "473,312" "0,0 954 28"; check_rc "a cursor below the band is outside" 1 $?
nested_point_in_rect "120,18" "0,0 954 28"; check_rc "a cursor over the pills is inside" 0 $?
nested_point_in_rect "954,10" "0,0 954 28"; check_rc "the right edge belongs to the next pixel" 1 $?
nested_point_in_rect "nonsense" "0,0 954 28"; check_rc "an unreadable position is an error, not a no" 2 $?

# ------------------------------------------------- the accent scan, on real frames
if command -v gjs >/dev/null 2>&1; then
    SCAN="$REPO/tools/pill-scan.gjs"
    # The two boot frames kept as test fixtures: the bar exists in one of them,
    # and the accent pill is the difference the scanner is supposed to find.
    check "the pill is found in the with-bar frame" \
        "98,10 58x36" "$(gjs "$SCAN" "$REPO/tests/fixtures/boot-bar.png" 8be9d0 0 0 950 56 2>/dev/null | sed 's/.*bbox=//')"
    check "no pill is found in the without-bar frame" \
        none "$(gjs "$SCAN" "$REPO/tests/fixtures/boot-no-bar.png" 8be9d0 0 0 950 56 2>/dev/null | sed 's/.*bbox=//')"
    # The wallpaper gradient is painted from the same accent token, so an
    # unbounded scan finds far more than the pill: the band is what keeps the
    # rest of the frame out of the verdict.
    FULL="$(gjs "$SCAN" "$REPO/tests/fixtures/boot-bar.png" 8be9d0 2>/dev/null | sed 's/.*bbox=//')"
    check "the band is what keeps the wallpaper gradient out" yes \
        "$([ "$FULL" != "98,10 58x36" ] && echo yes || echo NO)"
    gjs "$SCAN" /no/such/frame.png 8be9d0 >/dev/null 2>&1
    check_rc "an unreadable frame exits 2, not 0" 2 $?
    gjs "$SCAN" "$REPO/tests/fixtures/boot-bar.png" zzzzzz >/dev/null 2>&1
    check_rc "a colour that is not six hex digits exits 2" 2 $?
    # The live capture scans with whatever `nested_accent_hex` reads, so a palette
    # change follows through automatically (the default teal -> orange
    # and every click run kept working). Two things are pinned here on purpose: the
    # reader finds the token, and the token still carries the value the harness and
    # the tests were retargeted with — a third party changing it without saying so
    # reddens this file instead of silently turning every click run into a no-pill run.
    # The fixture scans above keep `8be9d0` as a literal: those frames are historical
    # evidence, captured while teal was the default, and evidence is never re-rendered.
    check "the accent token is what the scan looks for" ff9f0a \
        "$(grep -oP 'accent: *"#\K[0-9a-fA-F]{6}' "$REPO/shell/Theme.qml" | head -1)"
else
    printf 'MISSING gjs — the accent scan cannot be checked\n'
    fail=$(( fail + 1 ))
fi

# ------------------------------------------------------ nested.sh refuses early
# Each of these must cost a second and no window: the checks run before the
# nested compositor exists, which is why they can be tested here at all.
run_rc() { # <expected rc> <name> <env…> -- <args…>
    local want="$1" name="$2"
    shift 2
    "$@" >/dev/null 2>&1
    check_rc "$name" "$want" "$?"
}
run_rc 2 "a stem that is not <stage>-T<nnn>-<slug> is refused" \
    env -u CATTINUM_ALLOW_WINDOW "$REPO/tools/nested.sh" T000-no-stage
run_rc 2 "a stem with a bad task id is refused" \
    env -u CATTINUM_ALLOW_WINDOW "$REPO/tools/nested.sh" S1-TT10-nope
run_rc 3 "no window without CATTINUM_ALLOW_WINDOW=1" \
    env -u CATTINUM_ALLOW_WINDOW "$REPO/tools/nested.sh" S1-T000-offline-check
run_rc 2 "a non-numeric click wait is refused before anything opens" \
    env CATTINUM_ALLOW_WINDOW=1 CATTINUM_NESTED_CLICK_WAIT=6s "$REPO/tools/nested.sh" S1-T000-offline-check
run_rc 2 "a non-numeric click target is refused before anything opens" \
    env CATTINUM_ALLOW_WINDOW=1 CATTINUM_NESTED_CLICK_WAIT=5 CATTINUM_NESTED_CLICK_TARGET=x "$REPO/tools/nested.sh" S1-T000-offline-check

# ------------------------------------------------------- the staging invariant
# The rule the P1 review asked for is only a rule if something checks it: no
# capture may write into docs/evidence directly, because a run that fails half
# way would leave a frame that reads like its own result.
OUT_PATHS="$(grep -c '"\$OUT/' "$REPO/tools/nested.sh" || true)"
check "docs/evidence is named exactly once in nested.sh" 1 "$OUT_PATHS"
grep -q 'mv -f "$f" "$OUT/' "$REPO/tools/nested.sh"
check_rc "and that one place is the publish step, at the end" 0 $?
STAGED="$(grep -c '"\$WORK/' "$REPO/tools/nested.sh" || true)"
if [ "$STAGED" -ge 8 ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL every frame and log should be staged in $WORK, found %s paths\n' "$STAGED"
fi
KEEP_GUARD="$(grep -n 'KEEP_WORK:-}" != 1' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
KEEP_RM="$(grep -n 'rm -rf "$WORK"' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$KEEP_GUARD" ] && [ -n "$KEEP_RM" ] && [ "$KEEP_GUARD" -lt "$KEEP_RM" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the staging area must be deleted only when the run did not ask to keep it (guard %s, delete %s)\n' \
        "${KEEP_GUARD:-missing}" "${KEEP_RM:-missing}"
fi

# Tier 5 must never be able to paint a window. The offline runs above rely on the
# input guards firing first, so the order itself is checked rather than trusted.
LAUNCH_LINE="$(grep -n 'timeout "\$LIMIT" Hyprland' "$REPO/tools/nested.sh" | cut -d: -f1)"
for guard in 'refusing to open a window' 'CATTINUM_NESTED_CLICK_WAIT must be a number' \
    'CATTINUM_NESTED_CLICK_TARGET must be a numeric'; do
    line="$(grep -n "$guard" "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
    if [ -n "$line" ] && [ "$line" -lt "$LAUNCH_LINE" ]; then
        pass=$(( pass + 1 ))
    else
        fail=$(( fail + 1 ))
        printf 'FAIL the guard "%s" must refuse before any compositor starts (guard line %s, launch line %s)\n' \
            "$guard" "${line:-missing}" "$LAUNCH_LINE"
    fi
done

# ------------------------------------------------- the three evidence layers
# L-B reads the bar's own transitions out of ui.log. The transcript below keeps the
# AGS-era `cattinum-Message:` prefix (the QML bar logs the same body under qs's
# `DEBUG qml:` prefix — the parser matches the body only); the body is the string
# shell/Bar.qml writes, so a rename there must fail these checks.
BARLOG='cattinum-Message: 10:54:35.700: cattinum bar: workspace 1 -> 2
cattinum-Message: 10:54:35.701: cattinum bar: title "cattinum-evidence" -> ""
cattinum-Message: 10:54:40.676: cattinum bar: workspace 2 -> 1
cattinum-Message: 10:54:41.000: cattinum bar: workspace 1 -> 2
cattinum-Message: 10:54:42.000: cattinum wallpaper: gradient'
check 'L-B counts every transition to the target' '2' "$(nested_bar_witness_count "$BARLOG" 2)"
check 'L-B counts a target the bar never reached' '0' "$(nested_bar_witness_count "$BARLOG" 3)"
check 'L-B does not mistake "-> 12" for "-> 1"' '0' \
    "$(nested_bar_witness_count 'cattinum bar: workspace 1 -> 12' 1)"
check 'L-B ignores the title line of the same event' '0' \
    "$(nested_bar_witness_count 'cattinum bar: title "x" -> "y"' 1)"
check 'L-B on an empty log is zero, not an error' '0' "$(nested_bar_witness_count '' 2)"

# The control has to name the client it moved, out of a list where the titles of
# several decoys are one character apart.
CTL_CLIENTS='[
  {"address":"0xa1","at":[10,10],"size":[800,600],"workspace":{"id":1,"name":"1"},"class":"XTerm","title":"cattinum-other"},
  {"address":"0xa2","at":[20,20],"size":[800,600],"workspace":{"id":1,"name":"1"},"class":"XTerm","title":"cattinum-evidence"},
  {"address":"0xa3","at":[30,30],"size":[800,600],"workspace":{"id":2,"name":"2"},"class":"firefox","title":"cattinum-evidence-not"}
]'
check 'L-C finds the control client by exact title' '0xa2' \
    "$(nested_client_of_title "$CTL_CLIENTS" cattinum-evidence | grep -oP '"address":"\K[^"]+' | head -1)"
check 'L-C reads that client off the workspace the view is on' '1' \
    "$(nested_workspace_id_of "$(nested_client_of_title "$CTL_CLIENTS" cattinum-evidence)")"
nested_client_of_title "$CTL_CLIENTS" absent-title >/dev/null 2>&1
check_rc 'L-C refuses a control client that does not exist' 1 "$?"

check 'L-C a confirmed change the crop saw is live' 'live' \
    "$(nested_capture_verdict_of ok aaa bbb)"
check 'L-C a confirmed change the crop missed is inert' 'inert' \
    "$(nested_capture_verdict_of ok aaa aaa)"
check 'L-C without frames is ungraded, not inert' 'ungraded no-frames' \
    "$(nested_capture_verdict_of ok '' '')"
check 'L-C without a state witness carries the reason' 'ungraded client-on-1-view-on-1' \
    "$(nested_capture_verdict_of 'err client-on-1-view-on-1' aaa bbb)"
check 'L-C an ungraded control never becomes live' 'ungraded no-client-to-move' \
    "$(nested_capture_verdict_of 'err no-client-to-move' aaa bbb)"

# The control has to look at the client before it can move it: measured 2026-11-27,
# a click onto an empty workspace left nothing focused, `window.move` printed `ok`,
# and the layer could only be graded `ungraded`.
check 'L-C a view elsewhere needs a focus step first' 'yes' "$(nested_control_needs_focus_of 2 1)"
check 'L-C a view already on the client needs nothing' 'no' "$(nested_control_needs_focus_of 1 1)"
check 'L-C no client means no focus plan' 'no' "$(nested_control_needs_focus_of 2 '')"
check 'L-C an unread view still targets the client' 'yes' "$(nested_control_needs_focus_of '' 1)"

# And the prose must match the evidence: only a control whose state side was
# witnessed may call the crop blind, and an ungraded one must say "not comparable".
if grep -q 'not comparable — the control never witnessed a change' "$REPO/tools/nested.sh"; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL an ungraded control must not describe the crop as blind or as live, only as not comparable\n'
fi
if grep -q 'byte-identical, so this crop cannot witness' "$REPO/tools/nested.sh"; then
    fail=$(( fail + 1 ))
    printf 'FAIL the unconditional "cannot witness a repaint" sentence is back — it belongs to the inert case only\n'
else
    pass=$(( pass + 1 ))
fi
FOCUS_LINE="$(grep -n 'nested_control_needs_focus_of' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
GRABA_LINE="$(grep -n 'STEM-control-a.png' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$FOCUS_LINE" ] && [ -n "$GRABA_LINE" ] && [ "$FOCUS_LINE" -lt "$GRABA_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the control must focus the client workspace (line %s) before its first grab (line %s), or it moves nothing\n' \
        "${FOCUS_LINE:-missing}" "${GRABA_LINE:-missing}"
fi

# Static law of the harness: an instrument that was never calibrated must not
# accuse the subject, and must not publish pixels it cannot stand behind.
if grep -q 'did not repaint' "$REPO/tools/nested.sh"; then
    fail=$(( fail + 1 ))
    printf 'FAIL the harness may not conclude "the bar did not repaint" from frames any more: the L-C control has to grade the instrument first\n'
else
    pass=$(( pass + 1 ))
fi
for need in 'L-A' 'L-B' 'L-C capture-path' 'nested_capture_verdict_of' 'nested_bar_witness_count' 'ungraded'; do
    if grep -q "$need" "$REPO/tools/nested.sh"; then
        pass=$(( pass + 1 ))
    else
        fail=$(( fail + 1 ))
        printf 'FAIL the click mode must mention %s, or a reader cannot tell which layer was graded\n' "$need"
    fi
done

# With `inert`, every frame the run photographed stays unpublished: a pair of
# identical PNGs is what L-E1 forbids, so the withholding list must be complete —
# and the digests of those frames must not be quoted either, because a full sha256
# of a file nobody can open would both trip L-E1 and claim an artifact that does
# not exist.
RM_BLOCK="$(sed -n "/frames are never evidence/,/^    CTL_OUTCOME=/p" "$REPO/tools/nested.sh")"
# A herestring, not `printf | grep -q`: this file runs under `set -o pipefail`, and
# `grep -q` closes the pipe as soon as it matches, so the upstream `printf` can die
# with SIGPIPE (141) and flip the whole pipeline to non-zero even on a real match —
# which only bites when the variable exceeds the pipe buffer, i.e. intermittently.
for frame in click-before click-after click-band-before click-band-after control-a control-b; do
    if grep -q -- "\$STEM-$frame.png" <<<"$RM_BLOCK"; then
        pass=$(( pass + 1 ))
    else
        fail=$(( fail + 1 ))
        printf 'FAIL the withheld-frame list is missing %s, so a blind capture would still publish it\n' "$frame"
    fi
done
SHA_LINE="$(grep -n "'sha256 click-before:'" "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
GUARD_LINE="$(grep -n 'if \[ "\$FRAMES" = yes \]; then' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
WITHHELD_LINE="$(grep -n 'digests withheld:' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$SHA_LINE" ] && [ -n "$GUARD_LINE" ] && [ "$GUARD_LINE" -lt "$SHA_LINE" ] &&
    [ -n "$WITHHELD_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL full sha256 lines must sit behind the FRAMES=yes guard (%s) with a withheld-frames note (%s), or an inert run publishes four identical digests and trips L-E1\n' \
        "${GUARD_LINE:-missing}" "${WITHHELD_LINE:-missing}"
fi

# L-B is checked before the control runs, and the layers are named before any of
# them can be skipped: the witness is the decisive half, so a run must not be able
# to reach the pixel branch on a model the bar never reported.
WIT_LINE="$(grep -n 'WITNESS_AFTER=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
VERD_LINE="$(grep -n 'nested_capture_verdict_of' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$WIT_LINE" ] && [ -n "$VERD_LINE" ] && [ "$WIT_LINE" -lt "$VERD_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL L-B (witness, line %s) must be graded before L-C (capture verdict, line %s)\n' \
        "${WIT_LINE:-missing}" "${VERD_LINE:-missing}"
fi

# set -u safety: the published-file list the final echo prints has to exist even on
# a run that never entered the click mode.
DEF_LINE="$(grep -n '^CLICK_FILES=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
BLK_LINE="$(grep -n '^if \[ "\$CLICK_WAIT" -gt 0 \]; then' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$DEF_LINE" ] && [ -n "$BLK_LINE" ] && [ "$DEF_LINE" -lt "$BLK_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL CLICK_FILES must default before the click block opens (default %s, block %s)\n' \
        "${DEF_LINE:-missing}" "${BLK_LINE:-missing}"
fi

# The baseline and the frame guard: measured 2026-11-27, sampling the witness count
# after the pre-click grab lost the race against a click that landed during the
# capture, and a real click was reported as a bar that never reacted.
BASE_LINE="$(grep -n 'WITNESS_BEFORE=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
GRAB_LINE="$(grep -n 'STEM-click-before.png' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
GUARD2_LINE="$(grep -n 'WS_AT_BEFORE=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
PROMPT_LINE="$(grep -n '>>> click pill' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$BASE_LINE" ] && [ -n "$GRAB_LINE" ] && [ "$BASE_LINE" -lt "$GRAB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the L-B baseline (line %s) must precede the pre-click frame (line %s), or a click during the capture is invisible to it\n' \
        "${BASE_LINE:-missing}" "${GRAB_LINE:-missing}"
fi
if [ -n "$GUARD2_LINE" ] && [ -n "$PROMPT_LINE" ] && [ "$GUARD2_LINE" -lt "$PROMPT_LINE" ] &&
    [ "$GUARD2_LINE" -gt "$GRAB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the run must re-read the workspace after the pre-click frames (%s) and before asking for the click (%s): a pair taken across the transition cannot show it\n' \
        "${GUARD2_LINE:-missing}" "${PROMPT_LINE:-missing}"
fi

# ------------------------------------------------- the W3 transcript parser
# Every line below is verbatim from a run's own ui.log (2026-11-28, 00:54, the
# first green repaint run) — the same discipline as the recorded JSON above: a
# parser written against remembered wire syntax is a parser that grades nothing.
T_RAW='[17:54:00.408016] {Default Queue}  -> wl_compositor#5.create_surface(new id wl_surface#119)
[17:54:00.384216] {Default Queue}  -> zwlr_layer_shell_v1#45.get_layer_surface(new id zwlr_layer_surface_v1#77, wl_surface#44, nil, 2, "gtk4-layer-shell")
[17:54:00.384232] {Default Queue}  -> zwlr_layer_surface_v1#77.set_exclusive_zone(0)
[17:54:00.387188] {Default Queue}  -> zwlr_layer_shell_v1#45.get_layer_surface(new id zwlr_layer_surface_v1#89, wl_surface#78, wl_output#30, 2, "gtk4-layer-shell")
[17:54:00.387198] {Default Queue}  -> zwlr_layer_surface_v1#89.set_exclusive_zone(0)
[17:54:00.410913] {Default Queue}  -> zwlr_layer_shell_v1#45.get_layer_surface(new id zwlr_layer_surface_v1#130, wl_surface#119, wl_output#30, 2, "gtk4-layer-shell")
[17:54:00.410923] {Default Queue}  -> zwlr_layer_surface_v1#130.set_exclusive_zone(0)
[17:54:00.469653] {Default Queue}  -> zwlr_layer_surface_v1#130.set_exclusive_zone(28)
[17:54:08.464533] {mesa vk display queue}  -> wl_surface#119.commit()
cattinum-Message: 00:54:08.465: cattinum bar: workspace 1 -> 2
cattinum-Message: 00:54:08.469: cattinum bar-widget: pill-2 active=true occupied=false label="2" clock="00:54"
[17:54:08.471749]  -> wl_surface#119.frame(new id wl_callback#151)
[17:54:08.471785]  -> wl_surface#119.offset(0, 0)
[17:54:08.471833] {mesa vk display queue}  -> wl_surface#119.attach(wl_buffer#145, 0, 0)
[17:54:08.471843] {mesa vk display queue}  -> wl_surface#119.damage_buffer(0, 0, 1908, 56)
[17:54:08.471851] {mesa vk display queue}  -> wl_surface#119.commit()
[17:54:08.481318] {Default Queue}  -> wp_presentation_feedback#150.presented(0, 8537, 189660084, 0, 0, 0, 1)'

check 'W3 names the bar by the zone it reserves' '119' "$(nested_ui_bar_surface "$T_RAW" 28)"
check 'W3 finds no bar when nothing reserves the token height' '' "$(nested_ui_bar_surface "$T_RAW" 40)"
check 'W3 counts outgoing commits only' '2' "$(nested_ui_surface_commits_of "$T_RAW" 119)"
check 'W3 counts a window with no traffic as zero' '0' \
    "$(nested_ui_surface_commits_of 'cattinum-Message: 00:54:08.465: cattinum bar: workspace 1 -> 2' 119)"
check 'W3 orders commits after the model line' '1' \
    "$(nested_ui_surface_commits_after "$T_RAW" 119 'cattinum bar: workspace 1 -> 2')"
check 'W3 answers -1 when the marker never appears' '-1' \
    "$(nested_ui_surface_commits_after "$T_RAW" 119 'cattinum bar: workspace 1 -> 7')"
check 'W3 answers -1 without a surface' '-1' "$(nested_ui_surface_commits_after "$T_RAW" '' 'pill-2')"
check 'W3 reads the damage of the newest frame' '0, 0, 1908, 56' \
    "$(nested_ui_frame_damages "$T_RAW" 119 | tail -1)"
check 'W3 reports no commits for an unknown surface' '0' "$(nested_ui_surface_commits_of "$T_RAW" 999)"

# The handoff shape itself: the frozen bar of 2026-11-27 logged its model and
# committed nothing. If the parser cannot fail that transcript, it cannot pass
# this one either, and the layer would be self-declared.
T_FROZEN='[10:54:31.540001] {Default Queue}  -> wl_surface#119.attach(wl_buffer#12, 0, 0)
[10:54:31.540009] {Default Queue}  -> wl_surface#119.damage_buffer(0, 0, 954, 28)
[10:54:31.540014] {Default Queue}  -> wl_surface#119.commit()
cattinum-Message: 16:01:28.232: cattinum bar: workspace 3 -> 2
cattinum-Message: 16:01:28.235: cattinum bar-widget: pill-2 active=true occupied=false label="2" clock="16:01"'
check 'W3 fails a client that logged but never committed' '0' \
    "$(nested_ui_surface_commits_after "$T_FROZEN" 119 'cattinum bar: workspace 3 -> 2')"

# The mode's own ordering, not just its parsers: the idle window has to be taken
# BEFORE the dispatch (a window taken after it would contain the event's frame
# and the check would grade its own subject), and W3 must be asserted after W1/W2
# so a missing commit is reported as the client's, never as the harness's.
IDLE_LINE="$(grep -n 'idle_window=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
DISPATCH_LINE="$(grep -n 'dispatch .hl.dsp.focus({ workspace = \$REPAINT_TARGET' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
W3_LINE="$(grep -n 'rep_after=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$IDLE_LINE" ] && [ -n "$DISPATCH_LINE" ] && [ -n "$W3_LINE" ] &&
    [ "$IDLE_LINE" -lt "$DISPATCH_LINE" ] && [ "$DISPATCH_LINE" -lt "$W3_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL repaint order must be idle window (%s) → dispatch (%s) → commit grading (%s)\n' \
        "${IDLE_LINE:-missing}" "${DISPATCH_LINE:-missing}" "${W3_LINE:-missing}"
fi
TICK_LINE="$(grep -n 'CATTINUM_UI_TICK_MS=' "$REPO/tools/nested.sh" | head -1 | cut -d: -f1)"
if [ -n "$TICK_LINE" ] && [ -n "$DISPATCH_LINE" ] && [ "$TICK_LINE" -lt "$DISPATCH_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the tick must be frozen (%s) before the graded dispatch (%s), or a spontaneous repaint passes W3\n' \
        "${TICK_LINE:-missing}" "${DISPATCH_LINE:-missing}"
fi

# ------------------------------------------------- private session bus
# The capture must not speak the desktop's real bus, and the tier-5 layer must not
# be able to start one before its own window gate. These are source-order checks
# on nested.sh: the live bus isolation is graded by the run itself (the real-bus
# sha printed in the evidence .txt), not here.
NS="$REPO/tools/nested.sh"
NEED_TOOL="$(grep -c 'for tool in Hyprland grim qs dbus-daemon busctl' "$NS" || true)"
check "nested.sh requires dbus-daemon and busctl before anything starts" 1 "$NEED_TOOL"
# The socket is named from the enforced XDG_RUNTIME_DIR (SOCKDIR), never the
# /tmp fallback RUNTIME — a dbus-run-session default in /tmp would fail the per-run rule.
# It also carries this run's pid ($$) so a foreign process cannot inject its
# notifications into this capture's frame (the cross-talk that L6 forbids).
grep -Fq 'BUS_SOCKET="$SOCKDIR/cattinum/bus.$$"' "$NS"
check_rc "the private bus socket is per-run, under \$XDG_RUNTIME_DIR/cattinum, not /tmp" 0 "$?"
grep -Fq 'BUS_SOCKET="$SOCKDIR/cattinum/bus"' "$NS"
check_rc "the socket is NOT the shared fixed path that let two runs cross-talk" 1 "$?"
grep -Fq 'dbus-daemon --config-file="$BUS_CONF" --print-pid --fork' "$NS"
check_rc "a private bus is started from the generated hermetic config" 0 "$?"
grep -Fq 'sed "s|@BUS_SOCKET@|$BUS_SOCKET|" "$REPO/tools/nested-bus.conf"' "$NS"
check_rc "the hermetic config's socket placeholder is materialised for this run" 0 "$?"
# GTK must not reach for dconf (un-activatable on the hermetic bus): the UI runs on
# the memory settings backend so no ServiceUnknown line can trip the error check.
grep -Fq 'GSETTINGS_BACKEND=memory' "$NS"
check_rc "the nested UI is pinned to the memory GSettings backend" 0 "$?"
# The hermetic config is the whole point of the isolation: it must NOT carry
# <standard_session_servicedirs/>, or the bus auto-activates the user's installed
# services (portals, swaync, ski), which inherit the address and notify-send the
# desktop's live content into the capture (the L6 leak this config closes).
grep -Fq '<standard_session_servicedirs' "$REPO/tools/nested-bus.conf"
check_rc "the hermetic bus config does not enable service activation" 1 "$?"
grep -Fq '<allow own="*"/>' "$REPO/tools/nested-bus.conf"
check_rc "the hermetic bus config still lets our own clients own names" 0 "$?"
# The UI must be pointed at the private bus and only build a notification daemon
# behind the van. Every private-bus client this run starts carries the address inline:
# the nested Hyprland, both qs -p branches, the panel's `togglePanel` call, the
# four notification-mode calls (owner lookup ×2 + `gdbus Notify` + `gdbus
# CloseNotification`), the two OSD request lines (hide + the preview loop), and the
# six tray-mode calls (watcher-owner lookup ×2, the `gjs` tray-stub launch, the two
# `RegisteredStatusNotifierItems` reads, and the `UnregisterStatusNotifierItem` that
# closes the item), the three hidden-scene calls (the `panels` roster
# read plus one `toggle` to build and one to hide each window), and the one clipboard-
# scene `toggle clipboard` — and the two launcher-scene calls (the
# `toggle launcher` open and the seam `launcher <query>` request), the two calendar-scene
# calls (the `toggle calendar` open and the seam `calendar <delta>` request), the
# three screenshot-scene calls (the `toggle screenshot` open and the two seam verbs,
# `screenshot rect …` and `screenshot capture`), and the three runner-scene calls (the
# `toggle runner` open and the two seam `runner <command>` requests, the half-typed stem and the
# non-allowlisted verb) — plus the four tray-menu-scene calls
# (the menu-stub launch, the seam `tray menu <id>` request, the `toggle syspanel` dismiss, and
# the watcher `UnregisterStatusNotifierItem`) — plus the two quickactions-scene calls (the
# `toggle quickactions` open and the `toggle quickactions` close) — plus the two media-scene calls
# (the `toggle media` open and the `toggle media` close) — plus the two network-scene calls
# (the `toggle network` open and the `toggle network` close, plus the one
# `osd hide` quiesce line the network grabs call before each frame) — those groups are
# why neither a toast, a capture request, a tray item, nor a panel can reach the
# desktop's real session.
# and the two exit-ramp calls: the osd mode previews a channel a third time to photograph
# the fade, and the notif mode quiesces the OSD before each grab, so the count moved 41 → 43.
# and the four clients of the reduced-motion mode (one `osd hide` quiesce, the two `toggle
# calendar` frames, one `osd preview volume`), so the count moved 43 → 47.
# and the two toggles of the overview mode (the `toggle overview` open and the `toggle overview`
# close — the scene's workspace focus and layer reads go through hyprctl/hl.dsp, not the bus),
# so the count moved 47 → 49.
# and the overview scene's four toggles now share one `nested_ipc` helper, so the literal appears
# once instead of twice: the count moved 49 → 48. The helper addresses the UI by the pid this run
# recorded, because `qs ipc --any-display` cannot resolve a config that is not under an XDG config
# directory — measured 2026-12-05, it answers `Could not find "default" config directory or
# shell.qml in any valid config path.` and still exits 0, so a scene using it fails on a missing
# log line rather than on the door.
check "the private bus address is exported to every client this run starts" 48 \
    "$(grep -Fc 'DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR"' "$NS")"

# The media panel mode. Static-source guards (the same instrument shape used for
# quickactions): the mode must key on the registered name `media`, must freeze the bar clock so
# closed==restored is byte-comparable, must refuse a run whose open frame did not differ from
# closed and whose restored frame did not return to it, and must credit the refresh scope to
# the shell panel lifecycle log lines rather than to a pixel frame. A mode that drops one of
# these assertions would let a leaked timer or a half-hidden panel pass.
check "the media mode targets the registered media panel by name" 0 \
    "$(grep -Fc 'MEDIA_NAME="media"' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the media mode freezes the bar clock so closed==restored is byte-comparable" 0 \
    "$(grep -Fq 'CATTINUM_UI_TICK_MS:=600000' "$NS"; echo $?)"
check "the media mode fails closed when open equals closed" 0 \
    "$(grep -Fc 'media mode: the open frame equals the closed frame' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the media mode fails when restored differs from closed" 0 \
    "$(grep -Fc 'media mode: the restored frame differs from closed' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the media mode credits the refresh scope to the panel lifecycle log, not a frame" 0 \
    "$(grep -Fc 'shell panel lifecycle log lines above' "$NS" | awk '{print ($1>=1)?0:1}')"

# The network panel mode. The same static-source guard shape used for the
# other panels: the mode keys on the registered name `network`, freezes the bar clock so
# closed==restored is byte-comparable, refuses a run whose open frame did not differ from
# closed or whose restored frame did not return to it, and credits the refresh scope to the
# shell panel lifecycle log lines rather than to a pixel frame. It also records that
# the AP list was never invented — the honest empty reading, not a fabricated scan,
# is what the frame is allowed to prove. A mode that drops one of these would let a leaked
# timer, a half-hidden panel, or a fake AP list pass.
check "the network mode targets the registered network panel by name" 0 \
    "$(grep -Fc 'NET_NAME="network"' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the network mode fails closed when open equals closed" 0 \
    "$(grep -Fc 'network mode: the open frame equals the closed frame' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the network mode fails when restored differs from closed" 0 \
    "$(grep -Fc 'network mode: the restored frame differs from closed' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the network mode credits the refresh scope to the panel lifecycle log, not a frame" 0 \
    "$(grep -Fc 'shell panel lifecycle log lines above' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the network mode states no AP was invented for the capture" 0 \
    "$(grep -Fc 'no AP was invented for this capture' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the network mode quiesces the OSD pill before its byte comparisons" 0 \
    "$(grep -Fc 'net_osd_quiesce' "$NS" | awk '{print ($1>=4)?0:1}')"

# The workspace overview mode. The same static-source guard shape: the mode keys on the
# registered name `overview`, needs the compositor for its fixture and its level witness, and
# refuses to publish unless the sheet painted (open ≠ closed), the desktop came back
# (restored == closed), a re-open of the same desktop reproduced it (reopen == open), the surface
# sat on the overlay level while open and on no level while closed or after either close, and the
# model published exactly once per open of an unchanged desktop. That last one is the only machine
# witness AC-10 (the signature gate) can have: a mode that dropped it would let a rebuilding grid
# pass on frames that look identical.
check "the overview mode targets the registered overview panel by name" 0 \
    "$(grep -Fc 'OV_NAME="overview"' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode is armed twice: preamble gate and the scene itself" 0 \
    "$(grep -Fc 'CATTINUM_NESTED_OVERVIEW:-0' "$NS" | awk '{print ($1==2)?0:1}')"
check "the overview mode requires hyprctl for its fixture and level witness" 0 \
    "$(grep -Fc 'MISSING hyprctl (the workspace fixture' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode refuses to publish when a frame shows no sheet" 0 \
    "$(grep -Fc 'overview mode: the open frame equals the closed frame' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode fails when restored differs from closed" 0 \
    "$(grep -Fc 'overview mode: the restored frame differs from closed' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode reads the overlay level back from the compositor" 0 \
    "$(grep -Fc 'expected 3 (overlay)' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode fails on a surface mapped behind a closed desktop" 0 \
    "$(grep -Fc 'already reports the surface on level' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode needs the empty workspace its card shows" 0 \
    "$(grep -Fc 'the compositor lists' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode pins one publish per unchanged desktop (AC-10)" 0 \
    "$(grep -Fc 'the signature gate is not holding' "$NS" | awk '{print ($1>=1)?0:1}')"
# The other side of the same gate, and the fixture it depends on: a real compositor change has to
# repaint, and the two workspaces the frame shows must come from a dispatcher the nested config
# actually answers to (a Lua dispatcher that silently did nothing was the first measured failure).
check "the overview mode fails when a real change never repaints" 0 \
    "$(grep -Fc 'the focus frame equals the re-opened frame' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode counts rebuilds across the real change" 0 \
    "$(grep -Fc 'rebuilds went' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode moves the window through the Lua dispatcher the control scene proved" 0 \
    "$(grep -Fc 'window.move({ workspace = $OV_OTHER })' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode refuses a fixture that moved no window" 0 \
    "$(grep -Fc 'the fixture moved no window' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode refuses a fixture whose view never came back" 0 \
    "$(grep -Fc 'the view sits on' "$NS" | awk '{print ($1>=1)?0:1}')"
# The three claims the byte pairs carry, each with the assertion that makes it mean something:
# the close must leave no surface in the layer dump (twice — once on the unchanged desktop, once
# after a live rebuild, which is where an orphan hides), the re-open of an unchanged desktop must
# reproduce the first open, and the five states have to be photographed, not three.
check "the overview mode fails when the close leaves the sheet mapped" 0 \
    "$(grep -Fc 'the close left the surface on level' "$NS" | awk '{print ($1==2)?0:1}')"
check "the overview mode fails when a re-open differs from the first open" 0 \
    "$(grep -Fc 'the re-opened frame differs from the first open' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode publishes one publish per open of an unchanged desktop" 0 \
    "$(grep -Fc 'expected 2 —' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode photographs five states" 0 \
    "$(grep -Fc 'for state in closed open restored reopen focus' "$NS" | awk '{print ($1==1)?0:1}')"
# The door. `--any-display` was measured answering a config error with exit 0, so a scene can only
# prove the toggle by the shell's own log line; the call itself must name the instance this run
# started, both so it works and so it cannot reach another session (L1).
check "the overview mode addresses the ipc door by the pid it recorded" 0 \
    "$(grep -Fc 'qs ipc --pid "$(cat "$PIDDIR/ui.pid"' "$NS" | awk '{print ($1>=1)?0:1}')"
check "the overview mode reports a process that died on the toggle" 0 \
    "$(grep -Fc 'a process of this run died on the toggle' "$NS" | awk '{print ($1>=1)?0:1}')"

# A positioned container with forbidden child anchors logs a scene WARN that the error classifier
# does not match, and the layout it breaks is invisible in the source. The gate is guarded both
# ways: the harness must grep for the phrase, and the phrase must be the one QML really prints —
# the line below is copied from a live nested ui.log of 2026-12-05, not written to match the grep.
check "the base run fails on a container QML says cannot lay out" 0 \
    "$(grep -Fc 'will not function' "$NS" | awk '{print ($1>=2)?0:1}')"
CL_ROW="$(printf '\033[33m  WARN\033[97m scene\033[0m: QML Row at @WorkspaceOverview.qml[146:13]: Cannot specify left, right, horizontalCenter, fill or centerIn anchors for items inside Row. Row will not function.')"
check "the layout gate trips on the line QML really prints" 0 \
    "$(printf '%s\n' "$CL_ROW" | grep -aqi 'will not function'; echo $?)"

# The error classifier itself, measured rather than asserted. Every live scene dies here first:
# the private bus has no org.bluez and no portal host, so two toolkit categories log a line
# containing `QDBusError`, and OUR_PATTERN counts that as one of ours (measured 2026-12-05, both
# with and without a mode armed). The exemption is therefore guarded on both sides at once — the
# two lines must stop counting, and a line the UI logs under its own `qt.qml` category must keep
# counting. The patterns are read out of the harness rather than repeated here, so this row judges
# the classifier the scenes actually run with; an extraction that fails leaves an empty pattern,
# which excludes every line and reddens the second row instead of passing vacuously.
# The bluez sample keeps the message, severity and colour prefix as the live ui.log prints them and
# shortens only the log namespace that carries them: the exemption keys on the message, and L1
# reads the toolkit's own name in a code line as a service this session does not own. The full
# line, namespace included, is quoted in tools/nested.sh's comment directly above LIB_PATTERN.
LIB_RE="$(grep -m1 -E '^LIB_PATTERN=' "$NS" | sed -E "s/^LIB_PATTERN='//; s/'$//")"
OUR_RE="$(grep -m1 -E '^OUR_PATTERN=' "$NS" | sed -E "s/^OUR_PATTERN='//; s/'$//")"
CL_BLUEZ="$(printf '\033[33m  WARN\033[97m qs.dbus.objectmanager\033[0m: Failed to create DBusObjectManagerInterface for "org.bluez" "/" : QDBusError("", "")')"
CL_PORTAL="$(printf '\033[33m  WARN\033[97m qt.qpa.services\033[0m: Failed to register with host portal QDBusError("org.freedesktop.DBus.Error.ServiceUnknown", "The name org.freedesktop.portal.Desktop was not provided by any .service files")')"
CL_OWN="$(printf '\033[31m ERROR\033[97m qt.qml:42: cattinum overview: TypeError: Cannot read property "length" of null')"
errs_of() { printf '%s\n' "$@" | grep -aiE "$OUR_RE" | grep -avE "$LIB_RE" | wc -l | tr -d ' '; }
check "the two toolkit boot lines no longer count as UI errors of ours" 0 "$(errs_of "$CL_BLUEZ" "$CL_PORTAL")"
check "an error the UI logs under its own qt.qml category still counts" 1 "$(errs_of "$CL_OWN")"
check "the classifier names its exemptions instead of freeing a Qt family" 0 \
    "$(printf '%s' "$LIB_RE" | grep -oF 'qt\.' | wc -l | tr -d ' ' | awk '{print ($1==1)?0:1}')"
# The exemption is keyed on a message, so a *different* object-manager failure must still count:
# only the service this private bus genuinely lacks is let through, not the whole probe.
CL_OTHER_MGR="$(printf '\033[33m  WARN\033[97m qs.dbus.objectmanager\033[0m: Failed to create DBusObjectManagerInterface for "org.a11y.Bus" "/" : QDBusError("", "")')"
check "the bluez exemption does not free every object-manager failure" 1 "$(errs_of "$CL_OTHER_MGR")"
VAN_LINE="$(grep -n 'CATTINUM_NOTIFD=1' "$NS" | head -1 | cut -d: -f1)"
AGS_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$VAN_LINE" ] && [ -n "$AGS_LINE" ] && [ "$VAN_LINE" -lt "$AGS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL CATTINUM_NOTIFD=1 (line %s) must precede the first qs -p (line %s), or the UI starts without the van\n' \
        "${VAN_LINE:-missing}" "${AGS_LINE:-missing}"
fi

# The OSD seam is armed before the UI is launched (the same property as the
# notifd van), so the request handler inside the process sees CATTINUM_OSD_PREVIEW=1 and a
# plain run never does. The block is inert unless CATTINUM_NESTED_OSD=1, but the export is
# what gates the door, so the order matters regardless of which mode the run enters.
OSD_ARM_LINE="$(grep -n 'export CATTINUM_OSD_PREVIEW=1' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$OSD_ARM_LINE" ] && [ -n "$AGS_LINE" ] && [ "$OSD_ARM_LINE" -lt "$AGS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_OSD_PREVIEW=1 (line %s) must precede the first qs -p (line %s), or the request door never opens\n' \
        "${OSD_ARM_LINE:-missing}" "${AGS_LINE:-missing}"
fi
# The OSD capture must credit a frame to the log, not to the pixels: a shown frame means
# something only if the bridge logged its own transition, exactly as the panel does.
if grep -q 'cattinum osd: show volume' "$NS" && grep -q 'cattinum osd: show brightness' "$NS"; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the osd mode must grep ui.log for both "cattinum osd: show volume" and "…brightness" before publishing\n'
fi
# …and it must refuse a run whose two channels are not three distinct frames, the same
# L-E1 guard the panel contract relies on (an identical digest is no subject).
OSD_SHA_LINE="$(grep -n 'osd mode: the three OSD states are not three distinct frames' "$NS" | head -1 | cut -d: -f1)"
OSD_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$OSD_SHA_LINE" ] && [ -n "$OSD_PUB_LINE" ] && [ "$OSD_SHA_LINE" -lt "$OSD_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the OSD distinct-frame guard (%s) must run before publish (%s), or identical frames would be staged\n' \
        "${OSD_SHA_LINE:-missing}" "${OSD_PUB_LINE:-missing}"
fi

# An exit ramp is only evidence if the run refuses the two ways it can lie —
# a frame that is not actually mid-fade (the ramp moved nothing) and a plate still mounted
# after it (the ghost). Both guards must therefore run before anything is staged, the same
# L-E1 ordering the enter contract uses.
OSD_EXIT_LINE="$(grep -n 'osd mode: the post-ramp frame is NOT the hidden frame' "$NS" | head -1 | cut -d: -f1)"
OSD_FADE_LINE="$(grep -n 'osd mode: the mid-fade frame is not its own state' "$NS" | head -1 | cut -d: -f1)"
TOAST_FADE_LINE="$(grep -n 'notif mode: the mid-fade frame is not its own state' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$OSD_EXIT_LINE" ] && [ -n "$OSD_FADE_LINE" ] && [ -n "$TOAST_FADE_LINE" ] &&
    [ "$OSD_FADE_LINE" -lt "$OSD_PUB_LINE" ] && [ "$OSD_EXIT_LINE" -lt "$OSD_PUB_LINE" ] &&
    [ "$TOAST_FADE_LINE" -lt "$OSD_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the exit-ramp guards (osd mid=%s osd gone=%s toast mid=%s) must all run before publish (%s)\n' \
        "${OSD_FADE_LINE:-missing}" "${OSD_EXIT_LINE:-missing}" "${TOAST_FADE_LINE:-missing}" "${OSD_PUB_LINE:-missing}"
fi
# The notif mode now runs with a lengthened exit ramp, which also lengthens any OSD plate
# the nested UI pops from the host's real speaker — so every grab must quiesce it first,
# exactly as the network mode does, or a stray plate authors the after-close diff.
check "the notif mode quiesces the OSD before every grab" 0 \
    "$(grep -Fc 'notif_osd_quiesce' "$NS" | awk '{print ($1>=5)?0:1}')"

# A ramp shorter than the capture windows cannot be photographed: the modes validate the
# knob they depend on, rather than grading a frame that happened to miss the fade.
check "the notif and osd modes require a capturable CATTINUM_EXIT_MS" 0 \
    "$(grep -Fc 'must be a number of milliseconds >= 2000 to be capturable' "$NS" | awk '{print ($1>=2)?0:1}')"

# The reduced-motion preference is read **once**, at the UI's composition root,
# so an export written in the capture block near the end of the script is invisible to the
# process being photographed — the mode would then grade motion that was never switched off.
# (Measured 2026-12-04: with the exports in the late block the OSD seam stayed dead and
# `osd == base`, which is a vacuous witness rather than an error.) The same applies to the
# seam arming: `osd preview` and `osd hide` answer rc 0 while the seam is off.
RM_ARM_LINE="$(grep -n 'export CATTINUM_REDUCED_MOTION=1' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$RM_ARM_LINE" ] && [ -n "$AGS_LINE" ] && [ "$RM_ARM_LINE" -lt "$AGS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_REDUCED_MOTION=1 (line %s) must precede the first qs -p (line %s), or the UI runs with motion still on\n' \
        "${RM_ARM_LINE:-missing}" "${AGS_LINE:-missing}"
fi
RM_SEAM_LINE="$(grep -n 'export CATTINUM_OSD_PREVIEW=1' "$NS" | tail -1 | cut -d: -f1)"
if [ -n "$RM_SEAM_LINE" ] && [ -n "$AGS_LINE" ] && [ "$RM_SEAM_LINE" -lt "$AGS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the last export CATTINUM_OSD_PREVIEW=1 (line %s) sits after the first qs -p (line %s) — an export the UI cannot have read\n' \
        "${RM_SEAM_LINE:-missing}" "${AGS_LINE:-missing}"
fi

# The real-bus guard: before/after digests of a STABLE projection, compared with a
# fail-closed equality. The full busctl list is deliberately not hashed (it churns).
grep -q 'GetNameOwner' "$NS"
check_rc "the guard keys on well-known name owners, not a volatile connection list" 0 "$?"
grep -q 'busctl --user list --no-legend | sort' "$NS"
check_rc "and it does NOT hash the churning full list" 1 "$?"
BEFORE_LINE="$(grep -n 'REAL_SHA_BEFORE=' "$NS" | head -1 | cut -d: -f1)"
HYPR_LINE="$(grep -n 'timeout "\$LIMIT" Hyprland' "$NS" | cut -d: -f1)"
AFTER_LINE="$(grep -n 'REAL_SHA_AFTER=' "$NS" | head -1 | cut -d: -f1)"
PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$BEFORE_LINE" ] && [ -n "$HYPR_LINE" ] && [ -n "$AFTER_LINE" ] && [ -n "$PUB_LINE" ] &&
    [ "$BEFORE_LINE" -lt "$HYPR_LINE" ] && [ "$AFTER_LINE" -gt "$HYPR_LINE" ] && [ "$AFTER_LINE" -lt "$PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the real bus must be digested before the compositor starts (%s<%s) and after the run, before publish (%s<%s)\n' \
        "${BEFORE_LINE:-missing}" "${HYPR_LINE:-missing}" "${AFTER_LINE:-missing}" "${PUB_LINE:-missing}"
fi
# The window gate still fires before a private bus could be created: no daemon for
# a run that was refused for lack of CATTINUM_ALLOW_WINDOW.
ALLOW_LINE="$(grep -n 'refusing to open a window' "$NS" | head -1 | cut -d: -f1)"
DBUS_LINE="$(grep -n 'dbus-daemon --config-file' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$ALLOW_LINE" ] && [ -n "$DBUS_LINE" ] && [ "$ALLOW_LINE" -lt "$DBUS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the CATTINUM_ALLOW_WINDOW gate (%s) must precede any dbus-daemon start (%s)\n' \
        "${ALLOW_LINE:-missing}" "${DBUS_LINE:-missing}"
fi
# A leak must fail closed: the equality branch has to exit non-zero, not warn.
GUARD_BLOCK="$(sed -n '/if \[ "\$REAL_SHA_AFTER" != "\$REAL_SHA_BEFORE" \]/,/fi/p' "$NS")"
if grep -q 'exit 1' <<<"$GUARD_BLOCK"; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL a changed real-bus digest must exit 1, not just report — a leak publishes no evidence\n'
fi
# The teardown owns the socket it created: cleanup removes it, and the daemon is
# stopped by its recorded pidfile, never by a name match (L1).
CLEAN_RM="$(grep -n 'rm -f "\$BUS_SOCKET"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$CLEAN_RM" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL cleanup must remove the private bus socket, or the next run cannot bind the address\n'
fi
grep -Fq 'echo "$BUS_PID" > "$PIDDIR/dbus.pid"' "$NS"
check_rc "the private bus daemon is recorded in a pidfile for pid-scoped teardown" 0 "$?"

# ------------------------------------- notification capture
# The notification mode's honesty rests on one construction: a frozen bar clock makes
# the control frame (`before`) and the after-close frame byte-comparable, so a diff
# can only be the toast. These are source-order checks on nested.sh — the live claim
# is graded by the run (owner pid + three shas in the evidence .txt).
check "the notification mode is gated behind CATTINUM_NESTED_NOTIF (parse + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_NOTIF:-0}" = "1"' "$NS")"
check "and it claims ownership of org.freedesktop.Notifications on the private bus" 1 \
    "$(grep -Fc 'GetNameOwner s org.freedesktop.Notifications' "$NS")"
# The clock freeze (CATTINUM_UI_TICK_MS) must be in the UI's environment, i.e. exported
# before the first qs -p, or the after-close frame drifts and the diff is a lie.
NOTIF_TICK_LINE="$(grep -n 'CATTINUM_UI_TICK_MS:=600000' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$NOTIF_TICK_LINE" ] && [ -n "$AGS_LINE" ] && [ "$NOTIF_TICK_LINE" -lt "$AGS_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the notif-mode clock freeze CATTINUM_UI_TICK_MS (%s) must precede the first qs -p (%s)\n' \
        "${NOTIF_TICK_LINE:-missing}" "${AGS_LINE:-missing}"
fi
# gdbus Notify is fired on the private bus (its DBUS_SESSION_BUS_ADDRESS is $BUS_ADDR,
# counted among the eight clients above), and the owner check is pid-scoped to this
# capture, not a name match (L1).
grep -Fq 'gdbus call --session' "$NS"
check_rc "the toast is fired with gdbus Notify on the session bus" 0 "$?"
grep -Fq 'PPid:' "$NS"
check_rc "the owner is matched against this capture's pid subtree (PPid walk), not a name" 0 "$?"
# Removal is driven by the daemon's CloseNotification on the recorded Notify id, not
# by racing its expire timer: the hermetic bus cannot assume a finite default_timeout,
# so a timer-based vanish would only pass on a host whose ambient setting matched.
grep -Fq 'org.freedesktop.Notifications.CloseNotification "$NOTIF_ID"' "$NS"
check_rc "the toast is removed by CloseNotification of the captured id, not by a timer" 0 "$?"
# The id must be read from gdbus's `(uint32 N,)` reply by anchoring on the literal
# `uint32 `, never a bare `[0-9]+`: that matched the "32" of the type name first and
# closed a nonexistent id, leaving the toast on screen (measured 2026-11-28).
grep -Fq 's/.*uint32' "$NS"
check_rc "the Notify id is parsed from the uint32 reply, before it is closed" 0 "$?"
if grep -Fq 'NOTIF_ID="$(grep -oE' "$NS"; then
    fail=$(( fail + 1 ))
    printf 'FAIL the Notify id is parsed with a bare [0-9]+ again — it grabs "32" from "uint32"\n'
else
    pass=$(( pass + 1 ))
fi
# Both confound guards must fail closed (exit 1), never warn: a toast that did not
# appear, and an after-close frame that drifted from the control, each publish no
# evidence.
NOTIF_BLOCK="$(sed -n '/CATTINUM_NESTED_NOTIF:-0}" = "1"/,/^fi$/p' "$NS")"
if grep -q 'if \[ "\$H_STK" = "\$H_BEF" \]' <<<"$NOTIF_BLOCK" &&
    grep -q 'if \[ "\$H_AFT" != "\$H_BEF" \]' <<<"$NOTIF_BLOCK"; then
    exit_ones="$(grep -c 'exit 1' <<<"$NOTIF_BLOCK")"
    if [ "$exit_ones" -ge 2 ]; then
        pass=$(( pass + 1 ))
    else
        fail=$(( fail + 1 ))
        printf 'FAIL both the appeared and the vanished guards must exit 1 (found %s fail-closed branches)\n' "$exit_ones"
    fi
else
    fail=$(( fail + 1 ))
    printf 'FAIL the notif block must assert stack != before AND after-close == before, both fail-closed\n'
fi
# The after-close frame is byte-clean only because the nested compositor does not
# fade the toast's unmap. With animations on, the closed toast lingers as a
# low-opacity ghost for a wall-clock fade the frozen UI clock cannot stop, so the
# vanish would be a race, not a proof (measured 2026-11-28).
grep -Fq 'animations = {' "$REPO/hypr/hyprland-nested.conf" &&
    grep -A2 'animations = {' "$REPO/hypr/hyprland-nested.conf" | grep -Fq 'enabled = false'
check_rc "the nested compositor disables animations so a closed toast clears in one frame" 0 "$?"

# ------------------------------------- the dock band + no-reflow geometry
# The dock is identified the same way the bar is — by geometry in the compositor's
# own layer list, not by namespace (every Astal window shares "gtk4-layer-shell",
# measured 2026-11-28). In this fixture space width is 475 logical, the wallpaper
# reaches the output bottom at y+h=574, and the dock is the one x>0 surface that
# also touches 574: centred (x=200) and content-sized (w=33), never flush-left.
LAYERS_DOCK='{"WAYLAND-1":{"levels":{"2":[
 {"address":"0xb1","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"gtk4-layer-shell","pid":1},
 {"address":"0xb2","x":0,"y":28,"w":475,"h":546,"alpha":1,"namespace":"gtk4-layer-shell","pid":1},
 {"address":"0xb3","x":200,"y":548,"w":33,"h":26,"alpha":1,"namespace":"gtk4-layer-shell","pid":1}]}}}'
LAYERS_NO_DOCK='{"WAYLAND-1":{"levels":{"2":[
 {"address":"0xb1","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"gtk4-layer-shell","pid":1},
 {"address":"0xb2","x":0,"y":28,"w":475,"h":546,"alpha":1,"namespace":"gtk4-layer-shell","pid":1}]}}}'
# A panel left open at the bottom is two x>0 surfaces touching the bottom, not one
# dock — the reader must refuse rather than pick one and grade the wrong surface.
LAYERS_DOCK_AMBIG='{"WAYLAND-1":{"levels":{"2":[
 {"address":"0xb1","x":0,"y":0,"w":475,"h":28,"alpha":1,"namespace":"gtk4-layer-shell","pid":1},
 {"address":"0xb3","x":200,"y":548,"w":33,"h":26,"alpha":1,"namespace":"gtk4-layer-shell","pid":1},
 {"address":"0xb4","x":10,"y":548,"w":120,"h":26,"alpha":1,"namespace":"gtk4-layer-shell","pid":1}]}}}'
check "the dock is the centred surface touching the output bottom" "ok 200 548 33 26" \
    "$(nested_dock_band_of "$LAYERS_DOCK")"
check "no x>0 bottom surface means the dock is hidden, not a wrong band" "err none" \
    "$(nested_dock_band_of "$LAYERS_NO_DOCK")"
check "two bottom surfaces are ambiguous, refused rather than guessed" "err ambiguous:2" \
    "$(nested_dock_band_of "$LAYERS_DOCK_AMBIG")"
check "an empty layer document yields none, not a crash" "err none" "$(nested_dock_band_of '')"
# The client's bottom edge (logical y + h) is what proves the tiled window is painted
# under the dock: a strut would have stopped it at the dock top. at.y 46 + size.h 528
# = 574 > dock y 548 → the dock floats over the window (no reflow).
check "client bottom is at.y plus size.h" 574 "$(nested_client_bottom_of '{"at":[6,46],"size":[460,528]}')"
check "a client with no geometry yields empty, so the caller refuses" "" \
    "$(nested_client_bottom_of '{"class":"XTerm"}')"
# Dock-mode source order on nested.sh: it must use the MEASURED close form, never the
# invented `hl.dsp.closewindow` (which the live probe showed is a nil dispatcher), and
# the empty-band fail-closed must precede publish.
check "the dock mode is gated behind CATTINUM_NESTED_DOCK (parse + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_DOCK:-0}" = "1"' "$NS")"
grep -q 'nested_dock_band_of' "$NS"
check_rc "the dock band is read through the pure, offline-tested helper" 0 "$?"
grep -Fq 'hl.dsp.window.close({ window = ' "$NS"
check_rc "the close uses the measured window.close-by-address form" 0 "$?"
grep -Fq 'hl.dsp.closewindow' "$NS"
check_rc "and never the invented hl.dsp.closewindow (nil dispatcher, measured)" 1 "$?"
DOCK_EMP_LINE="$(grep -n 'dock band .* survives with no window' "$NS" | head -1 | cut -d: -f1)"
DOCK_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$DOCK_EMP_LINE" ] && [ -n "$DOCK_PUB_LINE" ] && [ "$DOCK_EMP_LINE" -lt "$DOCK_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the dock empty-band guard (%s) must fail closed before publish (%s)\n' \
        "${DOCK_EMP_LINE:-missing}" "${DOCK_PUB_LINE:-missing}"
fi
# The dock's pins must not be able to leak the user's real app list into a frame:
# the run points the UI at an empty, per-run data dir (L6).
grep -Fq 'XDG_DATA_HOME="$NESTED_DATA"' "$NS"
check_rc "the nested UI runs against an isolated, empty XDG_DATA_HOME" 0 "$?"

# ------------------------------------- the tray SNI evidence
# The tray is only ever witnessed in the nested run: a real StatusNotifierItem
# registers on the private bus, paints a tile, and the frame must revert to empty when
# it is closed. These guards pin the mechanism that makes that attribution sound.
declare -F nested_grim >/dev/null
check_rc "nested_grim is defined (the retry that tolerates idle-output screencopy flake)" 0 "$?"
grep -Fq 'nested_grim "$PIDDIR/tray-revert.png"' "$NS"
check_rc "the revert frame is grabbed through nested_grim, not a bare grim" 0 "$?"
check "the tray mode is gated behind CATTINUM_NESTED_TRAY (valve + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_TRAY:-0}" = "1"' "$NS")"
grep -Fq 'RegisterStatusNotifierItem' "$REPO/tools/tray-stub.js"
check_rc "the stub is a real D-Bus registration, not a faked image" 0 "$?"
grep -Fq 'UnregisterStatusNotifierItem' "$NS"
check_rc "the close is an explicit UnregisterStatusNotifierItem (deterministic revert)" 0 "$?"
grep -Fq 'CATTINUM_UI_TICK_MS' "$NS"
check_rc "the bar clock is frozen so the empty↔items diff is the tray item alone" 0 "$?"
# The revert-to-empty fail-closed must precede publish: a frame that does not return
# to the control is a confound, and nothing may be published on it.
TRAY_REV_FAIL_LINE="$(grep -n 'after the item was removed the frame is NOT identical' "$NS" | head -1 | cut -d: -f1)"
TRAY_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$TRAY_REV_FAIL_LINE" ] && [ -n "$TRAY_PUB_LINE" ] && [ "$TRAY_REV_FAIL_LINE" -lt "$TRAY_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the tray revert guard (%s) must fail closed before publish (%s)\n' \
        "${TRAY_REV_FAIL_LINE:-missing}" "${TRAY_PUB_LINE:-missing}"
fi

# ------------------------------------- the exec door verdict
# Screenshot and Runner stand on compositor.exec → hl.dsp.exec_cmd. The
# door's live-ness is decided offline by a pure classifier keyed on a file the command
# left on disk, never on the dispatch's `ok` (the lesson, restated at
# nested_client_of_title). These guards pin that the witness, not the exit code, decides.
check "verdict is live only when the witness file exists" "live" "$(nested_exec_verdict_of yes)"
check "verdict is inert when the file is absent" "inert" "$(nested_exec_verdict_of no)"
check "verdict defaults to inert on empty input (no implicit trust)" "inert" "$(nested_exec_verdict_of '')"
grep -Fq 'nested_exec_verdict_of "$EXEC_FOUND"' "$NS"
check_rc "the probe decides live/inert through the pure classifier, not a raw test" 0 "$?"
grep -Fq 'hyprctl -i "$NESTED_IS" dispatch "hl.dsp.exec_cmd' "$NS"
check_rc "the probe dispatches the exec_cmd form the door builds" 0 "$?"
grep -Fq 'CATTINUM_NESTED_EXEC_PROBE:-0}" = "1"' "$NS"
check_rc "the probe is gated behind its own valve" 0 "$?"
# An inert door stops the stage: the EXEC_DOOR_INERT exit must fail closed before any
# publish, so a run that could not prove the door never leaves evidence behind.
EXEC_INERT_LINE="$(grep -n 'EXEC_DOOR_INERT' "$NS" | head -1 | cut -d: -f1)"
EXEC_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$EXEC_INERT_LINE" ] && [ -n "$EXEC_PUB_LINE" ] && [ "$EXEC_INERT_LINE" -lt "$EXEC_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the exec-door inert guard (%s) must fail closed before publish (%s)\n' \
        "${EXEC_INERT_LINE:-missing}" "${EXEC_PUB_LINE:-missing}"
fi

# ------------------------------------- the clipboard van + L7 evidence reduce
# The machine AC is a pure classifier (the daemon watches iff CATTINUM_CLIPBOARD=1) and a
# structural reducer (a clipboard reply becomes "rows=N pinned=M", text never read). The
# reducer is the harness half of L7: whatever the clipboard held, only a benign count
# reaches the evidence file. Both are graded offline, with no daemon and no compositor.
check "the van on means the daemon is expected to watch" "watch" "$(nested_clip_watched_of 1)"
check "no van means the daemon is expected not to watch" "no-watch" "$(nested_clip_watched_of 0)"
check "an unset variable defaults to no-watch (never an implicit trust)" "no-watch" "$(nested_clip_watched_of '')"
check "a value other than 1 is not the van" "no-watch" "$(nested_clip_watched_of yes)"
# The reducer reads structure only. A distinctive token stands in for clipboard content:
# if it ever appears in the summary output, L7 is broken on the harness side.
CLIP_EMPTY='{"ok":true,"data":{"items":[],"cap":50,"count":0}}'
CLIP_STACK='{"ok":true,"data":{"items":[{"id":2,"text":"SEKRET-top","pinned":false},{"id":1,"text":"SEKRET-old","pinned":true}],"cap":50,"count":2}}'
check "an empty history summarises to zero rows" "rows=0 pinned=0" "$(nested_clip_summary_of "$CLIP_EMPTY")"
check "a stack summarises by count and pin flag, both read off structure" "rows=2 pinned=1" "$(nested_clip_summary_of "$CLIP_STACK")"
check "a non-clipboard reply is rows=0 pinned=0, not a crash" "rows=0 pinned=0" "$(nested_clip_summary_of '{"ok":true,"data":{"pong":true}}')"
check "a missing reply is rows=0 pinned=0" "rows=0 pinned=0" "$(nested_clip_summary_of '')"
# L7: the reducer must never echo the clipboard text, whatever it held.
CLIP_SUMMARY="$(nested_clip_summary_of "$CLIP_STACK")"
if printf '%s' "$CLIP_SUMMARY" | grep -qF 'SEKRET'; then
    fail=$(( fail + 1 )); printf 'FAIL the clipboard summary leaked content text into evidence: %s\n' "$CLIP_SUMMARY"
else
    pass=$(( pass + 1 ))
fi
# The scene itself: gated behind its own valve, turns the van on, opens the panel
# through the registry, and writes evidence only through the reducer (never raw text).
grep -Fq 'CATTINUM_NESTED_CLIP:-0}" = "1"' "$NS"
check_rc "the clipboard scene is gated behind its own valve" 0 "$?"
grep -Fq 'CATTINUM_CLIPBOARD=1' "$NS"
check_rc "the clipboard scene turns the daemon van on" 0 "$?"
grep -Fq 'togglePanel clipboard' "$NS"
check_rc "the panel opens through the registry, not a stray visible=true" 0 "$?"
grep -Fq 'nested_clip_summary_of' "$NS"
check_rc "the evidence .txt is written through the structural reducer (L7)" 0 "$?"

# ------------------------------------- the launcher seam + no-path evidence reduce
# The machine AC is a pure seam classifier (the request drove the open panel iff its reply is
# "searched …") and a structural reducer (a daemon search reply becomes "files=N", paths never
# read). The reducer is the harness half of L6/L7: whatever tree the roots point at, only a
# benign count reaches the evidence file. Both are graded offline, with no daemon and no compositor.
check "a searched reply means the seam drove the panel" "ok" "$(nested_launcher_reply_of 'searched cattinum')"
check "the cleared-query reply is still an ok seam hit" "ok" "$(nested_launcher_reply_of 'searched (cleared)')"
check "no registered panel is a refusal" "refused" "$(nested_launcher_reply_of 'no launcher panel registered')"
check "a refused hook is a refusal" "refused" "$(nested_launcher_reply_of 'launcher refused')"
check "an empty reply is a refusal, not an implicit ok" "refused" "$(nested_launcher_reply_of '')"
# The reducer reads structure only. A distinctive path fragment stands in for a real filesystem:
# if it ever appears in the summary output, L6/L7 is broken on the harness side.
LAUNCH_EMPTY='{"ok":true,"data":{"query":"zzz","files":[]}}'
LAUNCH_HITS='{"ok":true,"data":{"query":"cattinum","files":[{"name":"a","path":"/tmp/homesec/cattinum-alpha.txt"},{"name":"b","path":"/tmp/homesec/notes/cattinum-gamma.txt"}]}}'
check "no hits summarises to zero rows" "files=0" "$(nested_launcher_summary_of "$LAUNCH_EMPTY")"
check "hits count by path field, read off structure" "files=2" "$(nested_launcher_summary_of "$LAUNCH_HITS")"
check "a non-search reply is files=0, not a crash" "files=0" "$(nested_launcher_summary_of '{"ok":true,"data":{"pong":true}}')"
check "a missing reply is files=0" "files=0" "$(nested_launcher_summary_of '')"
# L6/L7: the reducer must never echo a scanned path, whatever the roots held.
LAUNCH_SUMMARY="$(nested_launcher_summary_of "$LAUNCH_HITS")"
if printf '%s' "$LAUNCH_SUMMARY" | grep -qF 'homesec'; then
    fail=$(( fail + 1 )); printf 'FAIL the launcher summary leaked a filesystem path into evidence: %s\n' "$LAUNCH_SUMMARY"
else
    pass=$(( pass + 1 ))
fi
# The scene itself: gated behind its own valve, points the daemon at a benign fixture root, arms
# the seam, opens through the registry, and writes evidence only through the reducer (never a path).
check "the launcher scene is gated behind its own valve (setup + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_LAUNCHER:-0}" = "1"' "$NS")"
grep -Fq 'export CATTINUM_SEARCH_ROOTS="$LAUNCH_ROOTS"' "$NS"
check_rc "the daemon roots point at the per-run fixture, not the home tree" 0 "$?"
grep -Fq 'export CATTINUM_LAUNCHER_SEAM=1' "$NS"
check_rc "the request seam is armed by the scene" 0 "$?"
grep -Fq 'togglePanel launcher' "$NS"
check_rc "the panel opens through the registry, not a stray visible=true" 0 "$?"
grep -Fq 'nested_launcher_summary_of' "$NS"
check_rc "the evidence .txt is written through the structural reducer (L6/L7)" 0 "$?"
# Order: the roots/seam must be exported before the daemon and the UI start, or the search reads a
# stale root set and the request door never opens (the same property as the clip van / OSD arm).
LAUNCH_ROOTS_LINE="$(grep -n 'export CATTINUM_SEARCH_ROOTS=' "$NS" | head -1 | cut -d: -f1)"
CORE_START_LINE="$(grep -nF -- '"$CORE" start' "$NS" | head -1 | cut -d: -f1)"
AGS_RUN_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$LAUNCH_ROOTS_LINE" ] && [ -n "$CORE_START_LINE" ] && [ -n "$AGS_RUN_LINE" ] &&
    [ "$LAUNCH_ROOTS_LINE" -lt "$CORE_START_LINE" ] && [ "$LAUNCH_ROOTS_LINE" -lt "$AGS_RUN_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_SEARCH_ROOTS (%s) must precede the daemon start (%s) and the first qs -p (%s)\n' \
        "${LAUNCH_ROOTS_LINE:-missing}" "${CORE_START_LINE:-missing}" "${AGS_RUN_LINE:-missing}"
fi
# The distinctness / no-rows guards must fail closed before publish, or an inert capture publishes.
LAUNCH_ROWS_LINE="$(grep -n 'answered the query with no file rows' "$NS" | head -1 | cut -d: -f1)"
LAUNCH_DIST_LINE="$(grep -n 'idle and query frames are byte-identical' "$NS" | head -1 | cut -d: -f1)"
LAUNCH_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$LAUNCH_ROWS_LINE" ] && [ -n "$LAUNCH_DIST_LINE" ] && [ -n "$LAUNCH_PUB_LINE" ] &&
    [ "$LAUNCH_ROWS_LINE" -lt "$LAUNCH_PUB_LINE" ] && [ "$LAUNCH_DIST_LINE" -lt "$LAUNCH_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the launcher no-rows (%s) and distinct-frame (%s) guards must both run before publish (%s)\n' \
        "${LAUNCH_ROWS_LINE:-missing}" "${LAUNCH_DIST_LINE:-missing}" "${LAUNCH_PUB_LINE:-missing}"
fi

# ------------------------------------- the calendar seam
# The calendar is pure date arithmetic, so unlike the launcher there is no daemon view to reduce
# and no path to guard — the machine claim is only that the request seam moved the open panel.
# The classifier turns "shifted ±N" into ok and every refusal ("no calendar panel registered",
# "calendar refused" for a non-integer) into refused, never an implicit ok from a bare exit code.
check "a shifted reply means the seam moved the panel" "ok" "$(nested_calendar_reply_of 'shifted +2')"
check "a negative shift is still an ok seam hit" "ok" "$(nested_calendar_reply_of 'shifted -1')"
check "a zero shift is an ok seam hit" "ok" "$(nested_calendar_reply_of 'shifted 0')"
check "no registered panel is a refusal" "refused" "$(nested_calendar_reply_of 'no calendar panel registered')"
check "a refused hook is a refusal" "refused" "$(nested_calendar_reply_of 'calendar refused')"
check "an empty reply is a refusal, not an implicit ok" "refused" "$(nested_calendar_reply_of '')"
# The scene itself: gated behind its own valve (setup + capture), arms the seam, opens through the
# registry, and freezes the clock so the month↔next diff has the grid as its only author.
check "the calendar scene is gated behind its own valve (setup + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_CALENDAR:-0}" = "1"' "$NS")"
grep -Fq 'export CATTINUM_CALENDAR_SEAM=1' "$NS"
check_rc "the request seam is armed by the scene" 0 "$?"
grep -Fq 'togglePanel calendar' "$NS"
check_rc "the panel opens through the registry, not a stray visible=true" 0 "$?"
grep -Fq 'nested_calendar_reply_of' "$NS"
check_rc "the seam reply is classified by the harness helper, not an exit code" 0 "$?"
grep -Fq 'CATTINUM_UI_TICK_MS:=600000' "$NS"
check_rc "the clock is frozen so the grid alone moves a pixel" 0 "$?"
# Order: the seam must be exported before the UI starts, or the request door never opens (the same
# property as the clip van / OSD arm / launcher roots).
CAL_SEAM_LINE="$(grep -n 'export CATTINUM_CALENDAR_SEAM=1' "$NS" | head -1 | cut -d: -f1)"
CAL_AGS_RUN_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$CAL_SEAM_LINE" ] && [ -n "$CAL_AGS_RUN_LINE" ] && [ "$CAL_SEAM_LINE" -lt "$CAL_AGS_RUN_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_CALENDAR_SEAM (%s) must precede the first qs -p (%s)\n' \
        "${CAL_SEAM_LINE:-missing}" "${CAL_AGS_RUN_LINE:-missing}"
fi
# The distinct-frame guard must fail closed before publish, or an inert capture publishes.
CAL_DIST_LINE="$(grep -n 'month and next frames are byte-identical' "$NS" | head -1 | cut -d: -f1)"
CAL_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$CAL_DIST_LINE" ] && [ -n "$CAL_PUB_LINE" ] && [ "$CAL_DIST_LINE" -lt "$CAL_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the calendar distinct-frame guard (%s) must run before publish (%s)\n' \
        "${CAL_DIST_LINE:-missing}" "${CAL_PUB_LINE:-missing}"
fi

# ------------------------------------- the runner seam
# The runner's machine claim is that the allowlist — not a crash — stopped a command. The scene
# submits commands that are NOT on the allowlist, so the pure resolver refuses before the exec door
# and nothing spawns; the classifier turns the seam's "blocked" into the asserted word, "dispatched"
# into its own word for the door path (never "process ran"), and every non-verdict reply ("no runner
# panel registered", a usage string) into a refusal, never an implicit ok from a bare exit code
# The `dispatched` path's door call is graded in runner.test.ts, not here, because the door
# returns no stdout a frame could photograph.
check "a blocked reply is the verdict the scene asserts on" "blocked" "$(nested_runner_reply_of 'blocked')"
check "a dispatched reply is reported as dispatched, not run" "dispatched" "$(nested_runner_reply_of 'dispatched')"
check "the old run word is no longer a verdict (refused)" "refused" "$(nested_runner_reply_of 'run')"
check "no registered panel is a refusal" "refused" "$(nested_runner_reply_of 'no runner panel registered')"
check "a usage reply is a refusal" "refused" "$(nested_runner_reply_of 'usage: runner <command…>')"
check "an empty reply is a refusal, not an implicit ok" "refused" "$(nested_runner_reply_of '')"
# The scene itself: gated behind its own valve (setup + capture), arms the seam, opens through the
# registry, and freezes the clock so each idle↔prefix↔blocked diff has the verdict line and
# suggestion list as its only author.
check "the runner scene is gated behind its own valve (setup + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_RUNNER:-0}" = "1"' "$NS")"
grep -Fq 'export CATTINUM_RUNNER_SEAM=1' "$NS"
check_rc "the request seam is armed by the scene" 0 "$?"
grep -Fq 'togglePanel' "$NS"
check_rc "the panel opens through the registry, not a stray visible=true" 0 "$?"
grep -Fq 'nested_runner_reply_of' "$NS"
check_rc "the seam reply is classified by the harness helper, not an exit code" 0 "$?"
# The scene drives commands outside the allowlist so the door is never reached — the capture must
# not be the harness's word that nothing ran, so both submitted verbs are asserted in the scene text.
grep -Fq 'qs ipc --any-display call cattinum runner htop' "$NS"
check_rc "the scene submits a non-allowlisted command (no process spawns on a real session)" 0 "$?"
grep -Fq 'qs ipc --any-display call cattinum runner ki' "$NS"
check_rc "the scene submits a half-typed stem so the suggestion filter is exercised" 0 "$?"
# Order: the seam must be exported before the UI starts, or the request door never opens (the same
# property as the clip van / OSD arm / calendar seam).
RUN_SEAM_LINE="$(grep -n 'export CATTINUM_RUNNER_SEAM=1' "$NS" | head -1 | cut -d: -f1)"
RUN_AGS_RUN_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$RUN_SEAM_LINE" ] && [ -n "$RUN_AGS_RUN_LINE" ] && [ "$RUN_SEAM_LINE" -lt "$RUN_AGS_RUN_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_RUNNER_SEAM (%s) must precede the first qs -p (%s)\n' \
        "${RUN_SEAM_LINE:-missing}" "${RUN_AGS_RUN_LINE:-missing}"
fi
# The pairwise-distinct guard must fail closed before publish, or an inert verdict publishes.
RUN_DIST_LINE="$(grep -n 'idle/prefix/blocked frames are not pairwise distinct' "$NS" | head -1 | cut -d: -f1)"
RUN_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$RUN_DIST_LINE" ] && [ -n "$RUN_PUB_LINE" ] && [ "$RUN_DIST_LINE" -lt "$RUN_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the runner distinct-frame guard (%s) must run before publish (%s)\n' \
        "${RUN_DIST_LINE:-missing}" "${RUN_PUB_LINE:-missing}"
fi

# ------------------------------------- the tray-menu seam
# The tray-menu scene rests on a claim a frame cannot make alone: that the appmenu importer turned the
# stub's com.canonical.dbusmenu into a populated menu_model. The classifier turns the seam reply into
# the asserted word — only "tray menu n" is a menu, "tray empty"/"no tray mounted" are refusals — so a
# menu that never populated goes red on the scene's own assertion, not on a bare exit code (and
# the spec §9 population risk). The dismiss witness ("cattinum tray: dismissed") is graded here as text
# because the ≤1-open invariant extends to a surface the registry cannot close().
check "a populated menu reply is the verdict the scene asserts on" "menu" "$(nested_tray_reply_of 'tray menu 3')"
check "a zero-count reply is still a menu kind (the count is asserted separately)" "menu" "$(nested_tray_reply_of 'tray menu 0')"
check "an empty model is reported as empty, not a fake open" "empty" "$(nested_tray_reply_of 'tray empty')"
check "a blank id is refused before the widget" "refused" "$(nested_tray_reply_of 'tray refused')"
check "no mounted tray is unmounted, not an implicit ok" "unmounted" "$(nested_tray_reply_of 'no tray mounted')"
check "an unrecognised reply is unknown" "unknown" "$(nested_tray_reply_of 'usage: qs ipc …')"
check "an empty reply is unknown, never a silent pass" "unknown" "$(nested_tray_reply_of '')"

# The scene: gated behind its own valve (setup + capture), arms the seam, launches a menu stub, drives
# the popover through a registry request, and freezes the clock so the closed↔menu diff has the popover
# as its only author.
check "the tray-menu scene is gated behind its own valve (setup + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_TRAY_MENU:-0}" = "1"' "$NS")"
grep -Fq 'export CATTINUM_TRAY_MENU=1' "$NS"
check_rc "the popover seam is armed by the scene" 0 "$?"
grep -Fq 'SNI_MENU=1 gjs "$REPO/tools/tray-stub.js"' "$NS"
check_rc "the scene launches a menu-exporting StatusNotifier stub" 0 "$?"
grep -Fq 'qs ipc --any-display call cattinum trayMenu "$TRAY_SNI_ID"' "$NS"
check_rc "the menu is popped through the request seam, not a pointer" 0 "$?"
grep -Fq 'nested_tray_reply_of' "$NS"
check_rc "the seam reply is classified by the harness helper, not an exit code" 0 "$?"
grep -Fq 'reported 0 items' "$NS"
check_rc "a zero-item menu model fails the scene closed" 0 "$?"
grep -Fq 'cattinum tray: dismissed' "$NS"
check_rc "the dismiss witness is read from the UI log (the registry cannot close a popover)" 0 "$?"
# The seam valve must be exported before the UI starts, or the request door never mounts.
TM_SEAM_LINE="$(grep -n 'export CATTINUM_TRAY_MENU=1' "$NS" | head -1 | cut -d: -f1)"
TM_AGS_RUN_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$TM_SEAM_LINE" ] && [ -n "$TM_AGS_RUN_LINE" ] && [ "$TM_SEAM_LINE" -lt "$TM_AGS_RUN_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_TRAY_MENU (%s) must precede the first qs -p (%s)\n' \
        "${TM_SEAM_LINE:-missing}" "${TM_AGS_RUN_LINE:-missing}"
fi
# The byte-identical guard must fail closed before publish, or an unpainted popover publishes.
TM_DIST_LINE="$(grep -n 'menu frame is byte-identical to closed' "$NS" | head -1 | cut -d: -f1)"
TM_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$TM_DIST_LINE" ] && [ -n "$TM_PUB_LINE" ] && [ "$TM_DIST_LINE" -lt "$TM_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the tray-menu distinct-frame guard (%s) must run before publish (%s)\n' \
        "${TM_DIST_LINE:-missing}" "${TM_PUB_LINE:-missing}"
fi

# ------------------------------------- the screenshot scene
# The scene rests on two things a frame cannot show: the rect it selects and the file `grim`
# wrote. Both are decided in nested-lib.sh so they can be graded without a compositor — the rect
# comes off the monitor record the compositor itself reports (never typed), and the file is read
# off its own IHDR, so a zero-byte write, a non-PNG, or a whole-output grab goes red on the
# scene's own assertion instead of on the seam's reply.

# The rect, in the units grim -g reads: physical/scale, quarter-inset. 950x1148 at scale 2 is the
# nested output measured on 2026-11-27, whose logical space is 475x574.
check "the shot rect is the output's logical quarter, not its physical pixels" \
    "118 143 237 287" "$(nested_shot_rect_of "$MONITORS")"
check "scale 1 leaves the geometry alone" \
    "480 270 960 540" "$(nested_shot_rect_of '[{"width":1920,"height":1080,"scale":1}]')"
check "a fractional scale still yields integers" \
    "318 200 637 401" "$(nested_shot_rect_of '[{"width":1912,"height":1204,"scale":1.5}]')"
check "two outputs: no rect is guessed" "" "$(nested_shot_rect_of "$MONITORS_TWO")"
check "no scale in the record: no rect" "" "$(nested_shot_rect_of '[{"width":950,"height":1148}]')"
check "a scale of zero is refused, not divided by" "" "$(nested_shot_rect_of '[{"width":950,"height":1148,"scale":0}]')"
check "an output too small to quarter yields no rect" "" "$(nested_shot_rect_of '[{"width":3,"height":3,"scale":2}]')"
check "no monitors json at all yields no rect" "" "$(nested_shot_rect_of '')"

# The seam classifier. `capture refused` shares its first seven characters with the ok answer,
# so a prefix match would credit a refusal — this is the table that pins it.
check "a selected rect drove the band" "ok" "$(nested_shot_step_of 'selected 237x287+118+143')"
check "captured is the release reaching the door" "ok" "$(nested_shot_step_of 'captured')"
check "'capture refused' is a refusal, not an ok prefix" "refused" "$(nested_shot_step_of 'capture refused')"
check "no registered panel is a refusal" "refused" "$(nested_shot_step_of 'no screenshot panel registered')"
check "a malformed rect is a refusal" "refused" "$(nested_shot_step_of 'bad rect')"
check "an empty reply is a refusal, not an implicit ok" "refused" "$(nested_shot_step_of '')"
# The witness line names the file and nothing else: the directory it lives in must not cross.
check "the witness names only the file" "cattinum-20261130-091530.png" \
    "$(nested_shot_name_of $'cattinum shot: captured cattinum-20261130-091512.png\ncattinum shot: captured cattinum-20261130-091530.png')"
check "a log without the witness names nothing" "" "$(nested_shot_name_of 'cattinum panel: open screenshot')"
check "a malformed name is not a witness" "" "$(nested_shot_name_of 'cattinum shot: captured /home/x/.local/share/cattinum.png')"

# The IHDR reader, against a 24-byte prefix this file writes (signature + IHDR length/type +
# width + height) and against a real committed frame.
png_stub() { # <path> <w> <h>
    local fmt
    fmt="$(awk -v w="$2" -v h="$3" 'BEGIN {
        n = split("137 80 78 71 13 10 26 10 0 0 0 13 73 72 68 82", head, " ")
        for (i = 1; i <= n; i++) printf "\\%03o", head[i]
        v[1] = int(w / 16777216) % 256; v[2] = int(w / 65536) % 256; v[3] = int(w / 256) % 256; v[4] = w % 256
        v[5] = int(h / 16777216) % 256; v[6] = int(h / 65536) % 256; v[7] = int(h / 256) % 256; v[8] = h % 256
        for (i = 1; i <= 8; i++) printf "\\%03o", v[i]
    }')"
    printf "$fmt" > "$1"
}
PNG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cattinum-nested-png-XXXXXX")"
trap 'rm -rf "$PNG_DIR"' EXIT
mkdir -p "$PNG_DIR"
png_stub "$PNG_DIR/region.png" 474 574
png_stub "$PNG_DIR/full.png" 950 1148
printf 'text, not a png' > "$PNG_DIR/not-png.txt"
: > "$PNG_DIR/empty.png"
check "a stub IHDR reads back the size it declares" "474x574" "$(nested_png_size_of "$PNG_DIR/region.png")"
check "the reader is not fooled by a big stub" "950x1148" "$(nested_png_size_of "$PNG_DIR/full.png")"
check "a non-PNG is no size" "" "$(nested_png_size_of "$PNG_DIR/not-png.txt")"
check "a zero-byte file is no size" "" "$(nested_png_size_of "$PNG_DIR/empty.png")"
check "a missing file is no size" "" "$(nested_png_size_of "$PNG_DIR/nope.png")"
check "a committed frame is a png of the measured output size" "950x1148" \
    "$(nested_png_size_of "$REPO/tests/fixtures/frame-with-bar.png")"
# The assertion the scene makes with these two numbers: a region-sized file is not a full grab.
REGION_PX="$(nested_png_size_of "$PNG_DIR/region.png")"
if [ "${REGION_PX%x*}" -lt 950 ] && [ "${REGION_PX#*x}" -lt 1148 ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 )); printf 'FAIL a 474x574 region must read as strictly inside a 950x1148 output\n'
fi

# The publish step, extracted from nested.sh and run against a sandbox — a general law, found on
# staging holds both evidence and a scene's fixture trees, and moving every entry into
# docs/evidence committed a test artifact beside the frames (measured 2026-11-30: the screenshot
# scene's isolated XDG_DATA_HOME arrived as docs/evidence/xdg-data/… and the cross-device mv left
# the run red). Only a file named for the stem may cross; a directory stays; a misnamed file stops
# the whole publish; and staging with nothing of the stem's in it is not a success.
PUBLISH_SRC="$(sed -n '/^publish() {/,/^}/p' "$REPO/tools/nested.sh")"
check "the publish step is still one extractable function" 1 \
    "$(printf '%s\n' "$PUBLISH_SRC" | grep -c '^publish() {')"
PUB_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cattinum-publish-XXXXXX")"
trap 'rm -rf "$PNG_DIR" "$PUB_ROOT"' EXIT
run_publish() { # <case-name>
    (
        STEM="S9-T000-x"
        WORK="$PUB_ROOT/$1/work"
        OUT="$PUB_ROOT/$1/out"
        mkdir -p "$WORK" "$OUT"
        eval "$PUBLISH_SRC"
        publish
    )
}
# A: two stem-named frames plus a fixture tree with a file inside it.
mkdir -p "$PUB_ROOT/A/work/xdg-data/cattinum/screenshots"
printf frame > "$PUB_ROOT/A/work/S9-T000-x-select.png"
printf log > "$PUB_ROOT/A/work/S9-T000-x-select.txt"
printf capture > "$PUB_ROOT/A/work/xdg-data/cattinum/screenshots/cattinum-20261130-012802.png"
run_publish A >"$PUB_ROOT/A/rc.log" 2>&1
check_rc "a staged fixture tree publishes nothing of itself" 0 "$?"
check "the two frames crossed into the evidence dir" 2 "$(ls -1 "$PUB_ROOT/A/out" | grep -c 'S9-T000-x-')"
check "the fixture stayed out of the evidence dir" 0 "$(ls -1 "$PUB_ROOT/A/out" | grep -c xdg-data)"
check "the fixture is reported, not silently moved" 1 "$(grep -c 'staging fixture, not evidence: xdg-data' "$PUB_ROOT/A/rc.log")"
# B: a file that is not named for the stem is a misnamed frame, so nothing publishes.
mkdir -p "$PUB_ROOT/B/work" "$PUB_ROOT/B/out"
printf frame > "$PUB_ROOT/B/work/S9-T000-x-select.png"
printf stray > "$PUB_ROOT/B/work/somebody-elses-name.png"
run_publish B >/dev/null 2>&1
check_rc "a stray file stops the publish (fail closed)" 1 "$?"
check "and no frame is published beside it" 0 "$(ls -1 "$PUB_ROOT/B/out" 2>/dev/null | grep -c .)"
# C: staging that holds no evidence at all is not a green run.
mkdir -p "$PUB_ROOT/C/work/fixture-only" "$PUB_ROOT/C/out"
run_publish C >/dev/null 2>&1
check_rc "an empty staging dir is not a published run" 1 "$?"

# The scene itself: its own valve, the seam armed before the UI starts, the overlay opened through
# the registry, and every fail-closed guard ahead of the single publish step.
check "the screenshot scene is gated behind its own valve (setup + capture)" 2 \
    "$(grep -Fc 'CATTINUM_NESTED_SHOT:-0}" = "1"' "$NS")"
grep -Fq 'export CATTINUM_SCREENSHOT_SEAM=1' "$NS"
check_rc "the capture seam is armed by the scene" 0 "$?"
grep -Fq 'togglePanel screenshot' "$NS"
check_rc "the overlay opens through the registry, not a stray visible=true" 0 "$?"
grep -Fq 'nested_shot_rect_of "$MON_JSON"' "$NS"
check_rc "the selected rect is read off the compositor's own geometry" 0 "$?"
grep -Fq 'nested_png_size_of' "$NS"
check_rc "the captured file is checked by its own header, not by the seam's word" 0 "$?"
grep -Fq 'CATTINUM_UI_TICK_MS:=600000' "$NS"
check_rc "the shot scene freezes the bar clock so the band owns the diff" 0 "$?"
# Order: the seam van must be exported before the UI launches, or the request door never opens.
SHOT_ARM_LINE="$(grep -n 'export CATTINUM_SCREENSHOT_SEAM=1' "$NS" | head -1 | cut -d: -f1)"
SHOT_AGS_RUN_LINE="$(grep -nF -- 'qs -p "$CATTINUM_UI_DIR"' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$SHOT_ARM_LINE" ] && [ -n "$SHOT_AGS_RUN_LINE" ] && [ "$SHOT_ARM_LINE" -lt "$SHOT_AGS_RUN_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL export CATTINUM_SCREENSHOT_SEAM (line %s) must precede the first qs -p (line %s), or the capture door never opens\n' \
        "${SHOT_ARM_LINE:-missing}" "${SHOT_AGS_RUN_LINE:-missing}"
fi
# The file-must-exist and distinctness guards must run before publish, or an inert capture publishes.
SHOT_FILE_LINE="$(grep -n 'no non-empty screenshot file behind the release' "$NS" | head -1 | cut -d: -f1)"
SHOT_FULL_LINE="$(grep -n 'not smaller than the' "$NS" | head -1 | cut -d: -f1)"
SHOT_DIST_LINE="$(grep -n 'select and saved frames are byte-identical' "$NS" | head -1 | cut -d: -f1)"
SHOT_PUB_LINE="$(grep -n 'mv -f "\$f" "\$OUT/' "$NS" | head -1 | cut -d: -f1)"
if [ -n "$SHOT_FILE_LINE" ] && [ -n "$SHOT_FULL_LINE" ] && [ -n "$SHOT_DIST_LINE" ] &&
    [ -n "$SHOT_PUB_LINE" ] && [ "$SHOT_FILE_LINE" -lt "$SHOT_PUB_LINE" ] &&
    [ "$SHOT_FULL_LINE" -lt "$SHOT_PUB_LINE" ] && [ "$SHOT_DIST_LINE" -lt "$SHOT_PUB_LINE" ]; then
    pass=$(( pass + 1 ))
else
    fail=$(( fail + 1 ))
    printf 'FAIL the screenshot file-exists (%s), region-size (%s) and distinct-frame (%s) guards must all run before publish (%s)\n' \
        "${SHOT_FILE_LINE:-missing}" "${SHOT_FULL_LINE:-missing}" "${SHOT_DIST_LINE:-missing}" "${SHOT_PUB_LINE:-missing}"
fi

printf '\nnested-lib: %s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
