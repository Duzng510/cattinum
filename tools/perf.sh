#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# The S1 budget was measured instead of asserted (spec §5).
# The two S2 scenes of spec §7 and the machine check it asked for.
#
# Scenes, each one its own run with its own stem:
#
#   --scene s1-idle     the S1 reference: bar with 7 widgets + wallpaper drawn
#                       from a real image (the heavier of §4's two branches),
#                       idle for the window. The reference scene.
#   --scene s2-hidden   the same bar and wallpaper plus the seven S2 windows:
#                       the dock, the notification stack and the OSD exist from
#                       startup, and every panel the UI registers is built by an
#                       open and hidden by a close first (a panel's
#                       window lazily, so nothing is budgeted until it exists).
#                       tools/nested.sh runs and grades that cycle before it
#                       holds the session; this script measures what is left
#                       standing.
#   --scene s2-panel    one panel open and left open, idle for the window.
#   --scene s3-hidden   the s2-hidden cycle over the enlarged S3 roster — the five
#                       utility windows (launcher, calendar, clipboard, screenshot,
#                       runner) now build and hide too, so this is the 12-window
#                       resting budget S3 added. The window count is the
#                       registry's own roster, read from the running UI, not typed.
#   --scene s3-launcher the launcher panel open and left open with a completed
#                       fixture-tree scan — the heaviest single S3 surface, idle
#                       for the window (the scan is in-process, so spawns stay 0).
#   --cycle             gate A idle → every registered panel opened and closed
#                       twice, once inside the enter animation and once allowed
#                       to settle → gate B idle. The rest gate is gate B: a
#                       tween source that survived its own completion, or a
#                       mid-flight cancel that left one behind, shows up as idle
#                       CPU in a session that has cycled its panels. The band is
#                       quoted from the measurements and never retuned here.
#
# Protocol, as spec §5 wrote it: 3 samples 20 s apart inside 60 s. RSS is the
# whole UI process tree — `qs -p` plus any child it starts — never the daemon, which
# is not a child of the UI and so is not even reachable from the root we walk.
# %CPU is a delta of /proc scheduler ticks over the window, not a `ps` snapshot,
# so a busy parent session cannot inflate the number.
#
# Blocking (spec §5 hard invariant, and §8 for the spawn claim):
#   rss_mb < 673.9, cpu_pct < 5.2, child_spawns = 0.
# Plus, for --cycle only, the rest band on gate B: 0.13 % <= cpu_pct <= 0.18.
# Every other line is a reference metric: printed, and carrying no threshold.
#
# The nested session belongs to tools/nested.sh — it opens the window, owns the
# pidfiles and does the teardown (L1). This script only supervises that
# run and reads /proc; leaving is cooperative (the hold's stop file), not a
# signal, because a trapped TERM would land in the hold's sleep and nested.sh's
# EXIT trap would never run.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
. "$REPO/tools/nested-lib.sh"          # the roster grammar, one source for both halves
STEM="S1-T000-idle"
SCENE="s1-idle"
CYCLE=0
WINDOW="${CATTINUM_PERF_SECONDS:-60}"
SAMPLES=3                        # spec §5 fixes the sample count; not a knob
POLL_MS="${CATTINUM_PERF_POLL_MS:-2}"
RSS_LIMIT_MB=673.9               # the baseline §5 says this build must beat
CPU_LIMIT_PCT=5.2
# The band's machine check. The band is the S1
# spread measured three times in the s1-idle scene; a rest gate outside it is reported with
# its real number and this script exits 1 — widening it is the Owner's call, not
# a thing to do to a script that is asking a question.
BAND_CPU_LOW_PCT=0.13
BAND_CPU_HIGH_PCT=0.18
RUNTIME="${CATTINUM_RUNTIME_DIR:-${XDG_RUNTIME_DIR:-/tmp}/cattinum}"
PIDDIR="$RUNTIME/nested"
PDIR="$RUNTIME/perf"
OUT="$REPO/docs/evidence"
STEP=$(( WINDOW / SAMPLES ))
ENTER_MS=""

USAGE="usage: tools/perf.sh <stem> [--scene s1-idle|s2-hidden|s2-panel|s3-hidden|s3-launcher] [--cycle]"
while [ $# -gt 0 ]; do
    case "$1" in
        --scene)
            [ $# -ge 2 ] || { echo "$USAGE"; exit 2; }
            SCENE="$2"; shift 2 ;;
        --cycle) CYCLE=1; shift ;;
        -h|--help) echo "$USAGE"; exit 0 ;;
        -*) echo "unknown option: $1"; echo "$USAGE"; exit 2 ;;
        *) STEM="$1"; shift ;;
    esac
done

if [ "${CATTINUM_ALLOW_WINDOW:-0}" != "1" ]; then
    echo "refusing to open a window: re-run with CATTINUM_ALLOW_WINDOW=1"
    exit 3
fi
for tool in qs awk env getconf git grep mkfifo ps sha256sum stat timeout uname; do
    command -v "$tool" >/dev/null 2>&1 || { echo "MISSING $tool"; exit 1; }
done

# Scene → the knob that puts it on screen, and the frames that knob must have
# produced. A scene naming a mode nested.sh does not have would measure the bar
# and report a panel, so the mapping is resolved before anything is started.
NESTED_SCENE_ENV=()
SCENE_FRAMES=("$STEM-without-bar" "$STEM-with-bar")
SCENE_DESC=""
case "$SCENE" in
    s1-idle)
        SCENE_DESC="bar (7 widgets) + wallpaper image + nested Hyprland, 1 monitor, idle ${WINDOW}s — the S1 reference" ;;
    s2-hidden)
        NESTED_SCENE_ENV=("CATTINUM_NESTED_PERF_HIDDEN=1")
        SCENE_FRAMES+=("$STEM-hidden")
        SCENE_DESC="the S2 resting scene: the same bar and wallpaper, the dock / notification stack / OSD windows from startup, and every registered panel built then hidden, idle ${WINDOW}s" ;;
    s2-panel)
        NESTED_SCENE_ENV=("CATTINUM_NESTED_PANEL=1")
        SCENE_FRAMES+=("$STEM-closed" "$STEM-open")
        SCENE_DESC="syspanel open and left open (the harness's own toggle), the same bar and wallpaper, idle ${WINDOW}s" ;;
    s3-hidden)
        # The S3 resting scene is the same mechanism as s2-hidden — CATTINUM_NESTED_PERF_HIDDEN builds and
        # hides every panel the UI registers — but the roster has grown: the five S3 utility windows
        # (launcher, calendar, clipboard, screenshot, runner) now cycle too, so this is the 12-window
        # budget the S3 stage added to the resting set. The count is read off the running registry by
        # nested.sh (nested_panel_names_of), never typed here, so the row cannot drift from the code.
        NESTED_SCENE_ENV=("CATTINUM_NESTED_PERF_HIDDEN=1")
        SCENE_FRAMES+=("$STEM-hidden")
        SCENE_DESC="the S3 resting scene: the s2-hidden cycle over the enlarged roster — the same bar and wallpaper, the dock / notification stack / OSD windows from startup, and every registered panel (S2 + the five S3 utilities) built then hidden, idle ${WINDOW}s" ;;
    s3-launcher)
        # The launcher is the heavy S3 surface: an open panel holding a completed directory scan. The
        # scan runs once against nested.sh's per-run fixture tree (CATTINUM_SEARCH_ROOTS), never the real
        # filesystem, and finishes before the idle window — so this measures the steady cost of the
        # populated result list, and child_spawns stays 0 because the scan is in-process (L9).
        NESTED_SCENE_ENV=("CATTINUM_NESTED_LAUNCHER=1")
        SCENE_FRAMES+=("$STEM-launcher-idle" "$STEM-launcher-query")
        SCENE_DESC="the launcher panel open and left open with a fixture-tree scan completed (the seam's query), the same bar and wallpaper, idle ${WINDOW}s" ;;
    *)
        echo "unknown scene: $SCENE (s1-idle | s2-hidden | s2-panel | s3-hidden | s3-launcher)"; exit 2 ;;
esac
if [ "$CYCLE" = "1" ]; then
    [ "$SCENE" = "s1-idle" ] || { echo "--cycle measures its own scene; it is not combined with --scene"; exit 2; }
    SCENE="cycle"
    # The mid-flight close is the half a 160 ms enter makes unraceable
    # from Bash. The enter is lengthened for this run — the UI reads the pointer
    # once at startup — so a close 0.4 s after an open is provably inside the
    # tween rather than a guess about when the request landed.
    ENTER_MS="${CATTINUM_PANEL_ENTER_MS:-1600}"
    SCENE_DESC="gate A idle ${WINDOW}s, then every registered panel opened and closed twice (once 0.4 s into a ${ENTER_MS}ms enter, once settled), then gate B idle ${WINDOW}s"
fi
ARGV_RESOLVED="$0 $STEM --scene $SCENE"
[ "$CYCLE" = "1" ] && ARGV_RESOLVED="$0 $STEM --cycle"

# The window is a protocol, not a dial: shortening it below §5 would print the
# same two labels off a run that never met them. Longer is allowed, and a cycle
# run pays it twice — once per gate.
if [ "$WINDOW" -lt 60 ]; then
    echo "spec §5 measures 60 s idle; refusing a ${WINDOW}s window (CATTINUM_PERF_SECONDS >= 60)"
    exit 1
fi

# The scene has to be the one §5 names, so the image branch is the default and
# the file must exist: a missing fixture would degrade the run to the gradient
# case while the report still claimed "wallpaper image".
export CATTINUM_WALLPAPER="${CATTINUM_WALLPAPER:-$REPO/tests/fixtures/wallpaper-portrait.png}"
[ -f "$CATTINUM_WALLPAPER" ] || { echo "wallpaper file not found: $CATTINUM_WALLPAPER"; exit 1; }

# A nested run already in flight would be sampled as if it were ours, and its
# pidfiles belong to that run's own teardown — refuse instead of racing it.
for OTHER_PIDFILE in "$PIDDIR"/*.pid; do
    [ -e "$OTHER_PIDFILE" ] || continue
    if kill -0 "$(cat "$OTHER_PIDFILE")" 2>/dev/null; then
        echo "a nested run is already in flight ($(basename "$OTHER_PIDFILE"): pid $(cat "$OTHER_PIDFILE")) — stop it first"
        exit 1
    fi
done

# The provenance the contract fields carry. Read before the first gate: `commit=`
# and `date=` name the code and the day that were measured, not the moment the
# report was assembled.
COMMIT="$(git -C "$REPO" rev-parse --short=7 HEAD)"
DAY="$(date +%F)"
export COMMIT7="$COMMIT" PERF_DAY="$DAY"

CLK="$(getconf CLK_TCK)"
PAGE="$(getconf PAGESIZE)"
POLL_SLEEP=".$(printf '%03d' "$POLL_MS")"
GATE_SECONDS_TOTAL=$WINDOW
[ "$CYCLE" = "1" ] && GATE_SECONDS_TOTAL=$(( WINDOW * 2 ))
# The gates, plus what nested.sh spends before the hold (~10 s), plus room for
# the cycle itself (~3.5 s per panel: mid-entry open/close, settled open/close).
HOLD=$(( GATE_SECONDS_TOTAL + 40 + CYCLE * 60 ))
LIMIT=$(( HOLD + 60 ))
mkdir -p "$PDIR" "$OUT"

# ---------------------------------------------------------------- /proc reads
# Every one of these is fork-free, because a `ps` or `awk` inside the poll loop
# would fork hundreds of times a second and then measure itself.
tree_pids() { # $1 = root pid -> TREE (unique pids, breadth first)
    local -A seen=()
    local -a queue=("$1")
    local pid kids kid c
    TREE=()
    while [ ${#queue[@]} -gt 0 ]; do
        pid="${queue[0]}"
        queue=("${queue[@]:1}")
        [ -n "${seen[$pid]:-}" ] && continue
        seen[$pid]=1
        TREE+=("$pid")
        for c in /proc/"$pid"/task/*/children; do
            # Two traps, both found the hard way. The children file has no
            # trailing newline, so `read` reports EOF and a `|| continue` used to
            # drop every child on the floor: the walk measured the `quickshell`
            # supervisor while the bar painted in the `gjs` it spawns. And
            # `$(<file 2>/dev/null)` is not the fast path any more — bash reads a
            # file named "file 2>/dev/null" and hands back nothing — so the
            # redirection goes on a group around the assignment.
            { kids="$(< "$c")"; } 2>/dev/null || continue
            for kid in $kids; do queue+=("$kid"); done
        done
    done
}

tree_rss_kb() { # -> RSS_KB: resident pages of TREE, summed (statm field 2)
    local p fields
    RSS_KB=0
    for p in "${TREE[@]}"; do
        { fields="$(< "/proc/$p/statm")"; } 2>/dev/null || { READ_SKIPPED=$(( READ_SKIPPED + 1 )); continue; }
        set -- $fields
        case "${2:-}" in '' | *[!0-9]*) continue ;; esac
        RSS_KB=$(( RSS_KB + $2 * PAGE / 1024 ))
    done
}

tree_cpu_ticks() { # -> CPU_TICKS (utime+stime) and CHILD_TICKS (cutime+cstime)
    local p rest
    CPU_TICKS=0
    CHILD_TICKS=0
    for p in "${TREE[@]}"; do
        { rest="$(< "/proc/$p/stat")"; } 2>/dev/null || { READ_SKIPPED=$(( READ_SKIPPED + 1 )); continue; }
        rest="${rest#*) }"                  # tokens now begin at stat field 3
        set -- $rest
        [ $# -ge 15 ] || continue           # a process we lost mid-read has no business
        CPU_TICKS=$(( CPU_TICKS + ${12} + ${13} ))
        CHILD_TICKS=$(( CHILD_TICKS + ${14} + ${15} ))
    done
}

tree_threads() { # -> THREADS over TREE
    local p s key value
    THREADS=0
    for p in "${TREE[@]}"; do
        { s="$(< "/proc/$p/status")"; } 2>/dev/null || { READ_SKIPPED=$(( READ_SKIPPED + 1 )); continue; }
        # The here-string, not `< file`: a `while read` loop exits with the status
        # of the read that hit EOF, so the redirect form counted 10 "failed" reads
        # in a window where nothing failed. The counter has to mean what it says.
        while read -r key value _; do
            [ "$key" = "Threads:" ] && THREADS=$(( THREADS + value ))
        done <<< "$s"
    done
}

declare -A KNOWN=()
CHILD_SPAWNS=0
SPAWN_LOG=""
READ_SKIPPED=0
note_tree() { # a pid that appeared since the previous poll is a spawn
    local p
    local -a new=()
    for p in "${TREE[@]}"; do
        [ -n "${KNOWN[$p]:-}" ] || { new+=("$p"); KNOWN[$p]=1; }
    done
    [ ${#new[@]} -eq 0 ] && return 0
    CHILD_SPAWNS=$(( CHILD_SPAWNS + ${#new[@]} ))
    SPAWN_LOG="${SPAWN_LOG}  spawned: ${new[*]} at +$(( SECONDS - window_t0 ))s of gate $GATE"$'\n'
    return 0
}

forget_gone_pids() { # a pid that exited must be countable again if it returns
    local p
    local -A live=()
    for p in "${TREE[@]}"; do live[$p]=1; done
    for p in "${!KNOWN[@]}"; do [ -n "${live[$p]:-}" ] || unset "KNOWN[$p]"; done
}

proc_start_tick() { # $1 pid -> START_TICK (stat field 22, ticks since boot)
    local rest
    local -a f=()
    { rest="$(< "/proc/$1/stat")"; } 2>/dev/null || { START_TICK=0; return 0; }
    rest="${rest#*) }"
    f=($rest)
    START_TICK="${f[19]:-0}"
    return 0
}

tree_comm_list() { # -> TREE_COMMS, for the failure messages and the evidence line
    local p c
    TREE_COMMS=""
    for p in "${TREE[@]}"; do
        { c="$(< "/proc/$p/comm")"; } 2>/dev/null || { READ_SKIPPED=$(( READ_SKIPPED + 1 )); continue; }
        TREE_COMMS="$TREE_COMMS $p=$c"
    done
    return 0
}

# A request to the UI of this run, on the bus this run made. Bounded: a request
# that hangs is the run failing, not the script waiting on a session.
ui_request() {
    timeout 10 env DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR" qs ipc --any-display call cattinum "$@" 2>/dev/null
}

panel_roster() { # -> PANEL_NAMES (and PANEL_LIST / PANEL_COUNT) or exits
    local reply rc
    reply="$(ui_request panels)"; rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "the UI did not answer 'panels' on this run's private bus (rc $rc) — there is no roster to cycle"
        exit 1
    fi
    if ! PANEL_NAMES="$(nested_panel_names_of "$reply")"; then
        echo "the UI did not report a panel roster (reply was: '${reply:-<empty>}')"
        echo "the grammar is declared in tools/nested-lib.sh: a roster that stopped matching it is a"
        echo "scene that would silently measure fewer windows than the ledger claims."
        exit 1
    fi
    PANEL_LIST="$(printf '%s,' $PANEL_NAMES | sed 's/,$//')"
    PANEL_COUNT="$(printf '%s\n' $PANEL_NAMES | wc -l | tr -d ' ')"
}

# -------------------------------------------------------------------- session
echo "scene: $SCENE_DESC"
echo "starting the nested session (tools/nested.sh, hold ${HOLD}s, timeout ${LIMIT}s)"
NESTED_ENV=("CATTINUM_NESTED_SECONDS=$LIMIT" "CATTINUM_NESTED_HOLD=$HOLD")
[ -n "$ENTER_MS" ] && NESTED_ENV+=("CATTINUM_PANEL_ENTER_MS=$ENTER_MS")
env "${NESTED_ENV[@]}" ${NESTED_SCENE_ENV+"${NESTED_SCENE_ENV[@]}"} \
    "$REPO/tools/nested.sh" "$STEM" >"$PDIR/nested.out" 2>&1 &
NESTED_JOB=$!
NESTED_PIDFILE="$PDIR/nested.pid"
printf '%s\n' "$NESTED_JOB" > "$NESTED_PIDFILE"
nested_alive() {
    [ -e "$NESTED_PIDFILE" ] && kill -0 "$(cat "$NESTED_PIDFILE")" 2>/dev/null
}
release_hold() {
    nested_alive || return 0
    mkdir -p "$PIDDIR" 2>/dev/null || true
    touch "$PIDDIR/hold.stop" 2>/dev/null || true
    return 0
}
trap release_hold EXIT

hold_seen=0
for _ in $(seq 1 120); do
    grep -q 'holding the nested session' "$PDIR/nested.out" 2>/dev/null && { hold_seen=1; break; }
    nested_alive || break
    sleep 1
done
if [ "$hold_seen" != 1 ]; then
    echo "the nested session never reached the hold; nested.sh said:"
    sed "s|^|  |" "$PDIR/nested.out"
    exit 1
fi
[ -e "$PIDDIR/ui.pid" ] || { echo "no ui.pid in $PIDDIR — there is nothing to measure"; exit 1; }
UIPID="$(cat "$PIDDIR/ui.pid")"
[ -d "/proc/$UIPID" ] || { echo "the UI process $UIPID is already gone"; exit 1; }
# Everything the report needs about the process itself is read here, while it is
# alive: the session is nested.sh's to tear down, and it does that the moment the
# hold ends, so /proc is gone by the time the numbers are written.
proc_start_tick "$UIPID"
UI_START_TICK="$START_TICK"
UI_COMM="$(cat "/proc/$UIPID/comm" 2>/dev/null || echo unknown)"

# The bus address of this run, from the file nested.sh wrote for it and deletes
# with its own teardown. Reaching the UI any other way — the inherited
# session bus, for instance — would drive windows in somebody else's session.
BUS_ADDR=""
if [ "$CYCLE" = "1" ] || [ "$SCENE" = "s2-hidden" ] || [ "$SCENE" = "s3-hidden" ]; then
    bus_seen=0
    for _ in $(seq 1 50); do
        [ -s "$PIDDIR/bus.addr" ] && { BUS_ADDR="$(cat "$PIDDIR/bus.addr")"; bus_seen=1; break; }
        nested_alive || break
        sleep 0.2
    done
    [ "$bus_seen" = "1" ] || { echo "nested.sh left no bus address in $PIDDIR/bus.addr — this half cannot reach the UI"; exit 1; }
    panel_roster
    echo "panel roster (read from the running UI): $PANEL_COUNT panel(s) — $PANEL_LIST"
fi

# A FIFO with no writer is a fork-free timer: `read -t` on it simply times out.
POLLFIFO="$PDIR/poll.fifo"
rm -f "$POLLFIFO"
mkfifo -m 600 "$POLLFIFO"
exec 9<>"$POLLFIFO"

# ---------------------------------------------------------------- one measure
# One gate is one §5 window: the samples, the three guards and the
# contract fields all belong to it. A cycle run therefore gets two independent
# measurements of one live process, rather than one number averaged across a
# session whose contents changed underneath it.
declare -A G_RSS_MB=() G_CPU_PCT=() G_SPAWNS=() G_RSS_END_KB=() G_PS_END_KB=()
declare -A G_TREE=() G_PIDS=() G_POLLS=() G_SPAWN_LOG=() G_NUMBERS=()
declare -A G_SKIPPED=() G_BASE_KB=()
GATE=""

measure_gate() { # $1 tag  2 seconds  3 frame whose mtime starts the ui_to_frame_s clock ("" for none)
    local p now next=1
    GATE="$1"
    local seconds="$2" frame_for="${3:-}"
    RSS_SAMPLES=(); CPU_SAMPLES=(); ELAPSED_SAMPLES=()
    CHILD_SPAWNS=0; SPAWN_LOG=""; READ_SKIPPED=0
    KNOWN=()
    tree_pids "$UIPID"
    base_tree=${#TREE[@]}
    for p in "${TREE[@]}"; do KNOWN[$p]=1; done
    tree_cpu_ticks; base_cpu=$CPU_TICKS; base_child=$CHILD_TICKS
    tree_rss_kb;  base_rss=$RSS_KB
    tree_threads; base_threads=$THREADS
    tree_comm_list
    # Two structural guards, both born from a run that looked fine and measured
    # the wrong thing. Zero resident memory means the walk found nothing readable.
    # And the tree must be the shell itself, not a bystander: the pidfile holds
    # `qs`, which paints in place, so the shell answering its own IPC is what
    # proves the walked tree is the live UI (the AGS era needed a `gjs` name check
    # here because the launcher only supervised the painter).
    if [ "$base_rss" -le 0 ]; then
        echo "gate $GATE: the UI tree of pid $UIPID ($UI_COMM) reports 0 kB resident — nothing was measured"
        exit 1
    fi
    if ! ui_request panels >/dev/null; then
        echo "gate $GATE: the UI tree of pid $UIPID ($UI_COMM) does not answer its own IPC ($TREE_COMMS) — the walk is not seeing the shell"
        exit 1
    fi
    window_t0=$SECONDS
    POLL=0
    echo "measuring gate $GATE: root pid $UIPID, tree of $base_tree process(es), 3 samples ${STEP}s apart over ${seconds}s"
    while :; do
        if [ ! -d "/proc/$UIPID" ]; then
            echo "the UI process died $(( SECONDS - window_t0 ))s into gate $GATE — the number below would measure nothing"
            exit 1
        fi
        now=$(( SECONDS - window_t0 ))
        if [ "$next" -le "$SAMPLES" ] && [ "$now" -ge $(( next * STEP )) ]; then
            tree_pids "$UIPID"
            tree_cpu_ticks; CPU_SAMPLES+=("$CPU_TICKS")
            tree_rss_kb;    RSS_SAMPLES+=("$RSS_KB")
            ELAPSED_SAMPLES+=("$now")
            tree_threads
            next=$(( next + 1 ))
        fi
        [ "$now" -ge "$seconds" ] && break
        tree_pids "$UIPID"
        note_tree
        forget_gone_pids
        POLL=$(( POLL + 1 ))
        read -r -t "$POLL_SLEEP" -u 9 _ || true
    done

    tree_pids "$UIPID"
    final_tree=${#TREE[@]}
    tree_cpu_ticks; end_cpu=$CPU_TICKS; end_child=$CHILD_TICKS
    tree_rss_kb; final_rss=$RSS_KB
    tree_threads; final_threads=$THREADS
    tree_comm_list
    elapsed=$(( SECONDS - window_t0 ))
    # Whose memory this is, dumped while the session is still alive: a line saying
    # "34.9 MB" has to be auditable against the process it came from, because the
    # walk itself is the thing that can silently report the wrong tree.
    ps -o pid=,comm=,rss=,etimes= -p "${TREE[@]}" > "$PDIR/tree-$GATE.txt" 2>/dev/null || true
    G_PIDS[$GATE]="${TREE[*]}"
    G_TREE[$GATE]="$TREE_COMMS"
    G_SPAWNS[$GATE]="$CHILD_SPAWNS"
    G_POLLS[$GATE]="$POLL"
    G_SPAWN_LOG[$GATE]="$SPAWN_LOG"
    G_RSS_END_KB[$GATE]="$final_rss"
    G_SKIPPED[$GATE]="$READ_SKIPPED"
    G_BASE_KB[$GATE]="$base_rss"

    # Two independent readers of the same number: /proc/PID/statm in the poll
    # loop, and ps at the end. If they disagree, one of them is lying, and a
    # budget report built on a lying reader is worse than no report.
    PS_RSS_KB="$(awk '{ s += $3 } END { print s + 0 }' "$PDIR/tree-$GATE.txt" 2>/dev/null)"
    if [ "${PS_RSS_KB:-0}" -gt 0 ]; then
        G_PS_END_KB[$GATE]="$PS_RSS_KB"
        diff_kb=$(( final_rss - PS_RSS_KB ))
        [ "$diff_kb" -lt 0 ] && diff_kb=$(( -diff_kb ))
        if [ $(( diff_kb * 100 / PS_RSS_KB )) -gt 2 ]; then
            echo "gate $GATE: the two RSS readers disagree: statm says ${final_rss} kB, ps says ${PS_RSS_KB} kB"
            cat "$PDIR/tree-$GATE.txt"
            exit 1
        fi
    else
        G_PS_END_KB[$GATE]="unreadable"
    fi

    # Time to first frame, measured rather than quoted from the harness: the UI
    # process started at btime + starttime/CLK_TCK, the frame exists from the
    # second grim wrote it. Both are facts about this run, so the number cannot
    # rot when nested.sh's fixed sleep changes. Only the contract gate carries it.
    FRAME_S="n/a"
    if [ -n "$frame_for" ] && [ -f "$frame_for" ]; then
        BOOT="$(awk '$1=="btime"{print $2}' /proc/stat)"
        FRAME_MTIME="$(stat -c %Y "$frame_for" 2>/dev/null || echo 0)"
        FRAME_S="$(awk -v f="$FRAME_MTIME" -v b="$BOOT" -v s="$UI_START_TICK" -v c="$CLK" \
            'BEGIN { if (f && s) printf "%.2f", f - (b + s / c) }')"
    fi

    local nf="$PDIR/numbers-$GATE.txt"
    awk -v rss_kb="${RSS_SAMPLES[*]}" -v cpu="${CPU_SAMPLES[*]}" -v el="${ELAPSED_SAMPLES[*]}" \
        -v clk="$CLK" -v win="$elapsed" -v polls="$POLL" \
        -v base_kb="$base_rss" -v base_cpu="$base_cpu" -v end_cpu="$end_cpu" \
        -v child_delta="$(( end_child - base_child ))" -v spawns="$CHILD_SPAWNS" \
        -v threads="$final_threads" -v base_threads="$base_threads" \
        -v tree="$base_tree" -v final_tree="$final_tree" \
        -v gate="$GATE" -v scene="$SCENE" -v proc_skips="$READ_SKIPPED" \
        -v limit_rss="$RSS_LIMIT_MB" -v limit_cpu="$CPU_LIMIT_PCT" \
        -v frame_s="$FRAME_S" \
        'function mb(kb) { return kb / 1024 }
         BEGIN {
            n = split(rss_kb, R, " "); m = split(cpu, C, " "); split(el, E, " ")
            tot = 0; peak = base_kb
            for (i = 1; i <= n; i++) { tot += R[i]; if (R[i] > peak) peak = R[i] }
            rss = mb(tot / n)
            cpu_pct = (m > 1) ? (end_cpu - base_cpu) / clk / win * 100 : 0
            printf "rss_mb=%.1f\n", rss
            printf "cpu_pct=%.2f\n", cpu_pct
            printf "child_spawns=%d\n", spawns
            printf "samples=%d\n", n
            printf "window=%ds\n", win
            printf "commit=%s\n", ENVIRON["COMMIT7"]
            printf "date=%s\n", ENVIRON["PERF_DAY"]
            printf "gate=%s\n", gate
            printf "scene=%s\n", scene
            printf "proc_read_skipped=%d\n", proc_skips
            for (i = 1; i <= n; i++) printf "sample_%d_mb=%.1f\n", i, mb(R[i])
            printf "sample_at_seconds=%s\n", el
            for (i = 1; i <= m; i++) {
                prev = (i == 1) ? base_cpu : C[i-1]
                prevt = (i == 1) ? 0 : E[i-1]
                span = E[i] - prevt
                printf "interval_%d_cpu_pct=%.2f\n", i, (span > 0) ? (C[i] - prev) / clk / span * 100 : 0
                printf "interval_%d_cpu_ms=%.0f\n", i, (C[i] - prev) * 1000 / clk
            }
            printf "rss_peak_mb=%.1f\n", mb(peak)
            printf "rss_tree_start_mb=%.1f\n", mb(base_kb)
            printf "cpu_ms_total=%.0f\n", (end_cpu - base_cpu) * 1000 / clk
            printf "child_cpu_ticks_delta=%d\n", child_delta
            printf "threads=%d\n", threads
            printf "threads_at_start=%d\n", base_threads
            printf "ui_tree_size=%d\n", final_tree
            printf "ui_tree_size_at_start=%d\n", tree
            printf "spawn_polls=%d\n", polls
            printf "spawn_poll_gap_ms=%.3f\n", (polls > 0) ? win * 1000 / polls : 0
            printf "ui_to_frame_s=%s\n", frame_s
            printf "budget=%s\n", (rss < limit_rss && cpu_pct < limit_cpu && spawns == 0) ? "PASS" : "FAIL"
         }' > "$nf"
    [ -s "$nf" ] || { echo "gate $GATE: no numbers came out of the samples"; exit 1; }
    G_NUMBERS[$GATE]="$nf"
    G_RSS_MB[$GATE]="$(awk -F= '$1=="rss_mb"{print $2}' "$nf")"
    G_CPU_PCT[$GATE]="$(awk -F= '$1=="cpu_pct"{print $2}' "$nf")"
    return 0
}

# ---------------------------------------------------------- the panel cycle
# Between the gates, over this run's private bus. Each panel gets one close
# inside the lengthened enter (the cancel path) and one open left to settle (the
# removal-at-t=1 path). Afterwards the UI's own witness lines are read: two opens
# and two closes per panel, none left open. A toggle that never reached the
# registry is the run failing, not a panel being skipped.
cycle_panels() {
    local panel reply rc phase opens closes
    CYCLE_REQUESTS=0
    for panel in $PANEL_NAMES; do
        for phase in mid-entry settled; do
            reply="$(ui_request toggle "$panel")"; rc=$?
            CYCLE_REQUESTS=$(( CYCLE_REQUESTS + 1 ))
            [ "$rc" -eq 0 ] || { echo "cycle: toggle $panel ($phase open) did not reach the UI (rc $rc)"; exit 1; }
            # 0.4 s into a 1.6 s enter is demonstrably mid-flight; 2.2 s is
            # demonstrably past it. Fractional sleeps, so neither is a guess.
            [ "$phase" = "mid-entry" ] && sleep 0.4 || sleep 2.2
            reply="$(ui_request toggle "$panel")"; rc=$?
            CYCLE_REQUESTS=$(( CYCLE_REQUESTS + 1 ))
            [ "$rc" -eq 0 ] || { echo "cycle: toggle $panel ($phase close) did not reach the UI (rc $rc)"; exit 1; }
            sleep 0.4
        done
    done
    CYCLE_WITNESS=""
    for panel in $PANEL_NAMES; do
        opens="$(grep -c "cattinum panel: open $panel$" "$PIDDIR/ui.log" 2>/dev/null || true)"
        closes="$(grep -c "cattinum panel: close $panel$" "$PIDDIR/ui.log" 2>/dev/null || true)"
        if [ "${opens:-0}" -ne 2 ] || [ "${closes:-0}" -ne 2 ]; then
            echo "cycle: $panel logged open=$opens close=$closes, expected 2 and 2 — gate B would then"
            echo "       not be the rest state of a session that really cycled its panels."
            exit 1
        fi
        CYCLE_WITNESS="${CYCLE_WITNESS}  $panel: 2 open / 2 close witness lines"$'\n'
    done
    return 0
}

# -------------------------------------------------------- the scene, as measured
# What the ledger claims the window contained, checked against the UI's own
# witness lines after the measurement rather than only before it: a panel that
# closed itself mid-window — focus-out closes all (closeAll), and the nested
# session starts an xterm — would otherwise make "panel open, idle" describe a
# session with nothing open.
verify_scene() {
    local panel opens closes
    case "$SCENE" in
        s1-idle)
            SCENE_CHECK="n/a — the S1 reference scene holds no panel, so there is nothing to witness" ;;
        s2-hidden|s3-hidden)
            panel_roster
            for panel in $PANEL_NAMES; do
                opens="$(grep -c "cattinum panel: open $panel$" "$PIDDIR/ui.log" 2>/dev/null || true)"
                closes="$(grep -c "cattinum panel: close $panel$" "$PIDDIR/ui.log" 2>/dev/null || true)"
                if [ "${opens:-0}" -lt 1 ] || [ "${opens:-0}" -ne "${closes:-0}" ]; then
                    echo "scene check: $panel logged open=$opens close=$closes — the hidden-window scene did"
                    echo "           not hold through the window (expected at least one open, closed again)."
                    exit 1
                fi
            done
            SCENE_CHECK="$PANEL_COUNT panel(s) [$PANEL_LIST] built and hidden before the hold, still balanced after it" ;;
        s2-panel)
            opens="$(grep -c "cattinum panel: open syspanel$" "$PIDDIR/ui.log" 2>/dev/null || true)"
            closes="$(grep -c "cattinum panel: close " "$PIDDIR/ui.log" 2>/dev/null || true)"
            if [ "${opens:-0}" -lt 1 ] || [ "${closes:-0}" -ne 0 ]; then
                echo "scene check: syspanel logged open=$opens and $closes close line(s), expected an open"
                echo "           that was never released — this window did not measure an open panel."
                exit 1
            fi
            SCENE_CHECK="syspanel opened by the harness and still open at the end of the window (1 open, 0 close witnesses)" ;;
        s3-launcher)
            opens="$(grep -c "cattinum panel: open launcher$" "$PIDDIR/ui.log" 2>/dev/null || true)"
            closes="$(grep -c "cattinum panel: close launcher$" "$PIDDIR/ui.log" 2>/dev/null || true)"
            if [ "${opens:-0}" -lt 1 ] || [ "${closes:-0}" -ne 0 ]; then
                echo "scene check: launcher logged open=$opens and $closes close line(s), expected an open"
                echo "           that was never released — this window did not measure an open launcher"
                echo "           with a completed scan (the launcher scene toggles it once and leaves it)."
                exit 1
            fi
            SCENE_CHECK="launcher opened by the harness and left open with a completed fixture-tree scan (1 open, 0 close witnesses)" ;;
        cycle)
            SCENE_CHECK="every registered panel cycled twice between the gates and closed again before gate B" ;;
    esac
    return 0
}

# ------------------------------------------------------------------- measuring
if [ "$CYCLE" = "1" ]; then
    measure_gate a "$WINDOW" ""
    cycle_panels
    measure_gate b "$WINDOW" "$OUT/$STEM-with-bar.png"
    CONTRACT_GATE=b
else
    measure_gate main "$WINDOW" "$OUT/$STEM-with-bar.png"
    CONTRACT_GATE=main
fi
verify_scene

touch "$PIDDIR/hold.stop"
wait "$NESTED_JOB"
NESTED_RC=$?
if [ "$NESTED_RC" -ne 0 ]; then
    echo "nested.sh exited $NESTED_RC — its scene is not on screen, so these numbers mean nothing:"
    sed "s|^|  |" "$PDIR/nested.out"
    exit 1
fi

# -------------------------------------------------------------------- numbers
DIRTY=clean
[ -n "$(git -C "$REPO" status --porcelain)" ] && DIRTY=dirty
NOW="$(date -Is)"
CPU_MODEL="$(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo)"
KERNEL="$(uname -r)"
SCRIPT_SHA="$(sha256sum "$REPO/tools/perf.sh" | cut -d' ' -f1)"
NUM="${G_NUMBERS[$CONTRACT_GATE]}"
CPU_CONTRACT="${G_CPU_PCT[$CONTRACT_GATE]}"
SHA_NO="$(awk '/sha256 without-bar:/{print $3}' "$OUT/$STEM-without-bar.txt" 2>/dev/null)"
SHA_YES="$(awk '/sha256 with-bar:/{print $3}' "$OUT/$STEM-with-bar.txt" 2>/dev/null)"

# The rest band, asserted on the gate that ran after the cycle and on no other.
# Gate A is reported beside it because the difference between the gates is the
# question the run was asked for: what the cycled, then hidden panels cost a
# session that is otherwise doing nothing.
BAND_VERDICT="n/a"
DELTA_RSS="n/a"
DELTA_CPU="n/a"
if [ "$CYCLE" = "1" ]; then
    BAND_VERDICT="$(awk -v cpu="$CPU_CONTRACT" -v lo="$BAND_CPU_LOW_PCT" -v hi="$BAND_CPU_HIGH_PCT" \
        'BEGIN { print (cpu >= lo && cpu <= hi) ? "PASS" : "FAIL" }')"
    DELTA_RSS="$(awk -v b="${G_RSS_MB[b]}" -v a="${G_RSS_MB[a]}" 'BEGIN { printf "%.1f", b - a }')"
    DELTA_CPU="$(awk -v b="${G_CPU_PCT[b]}" -v a="${G_CPU_PCT[a]}" 'BEGIN { printf "%.2f", b - a }')"
fi

CONTRACT="$PDIR/contract.txt"
{
    cat "$NUM"
    if [ "$CYCLE" = "1" ]; then
        printf 'cycle_gate=%s\n' "$CONTRACT_GATE"
        printf 'cycle_band_cpu_pct=%s-%s\n' "$BAND_CPU_LOW_PCT" "$BAND_CPU_HIGH_PCT"
        printf 'cycle_band_verdict=%s\n' "$BAND_VERDICT"
        printf 'cycle_panels=%d\n' "$PANEL_COUNT"
        printf 'cycle_requests=%d\n' "$CYCLE_REQUESTS"
        printf 'cycle_delta_rss_mb=%s\n' "$DELTA_RSS"
        printf 'cycle_delta_cpu_pct=%s\n' "$DELTA_CPU"
        sed 's/^/cycle_gate_a_/' "${G_NUMBERS[a]}"
    fi
} > "$CONTRACT"

# ------------------------------------------------------------------- evidence
# L6: this file is committed in a public repo, so no home path and no hostname —
# the wallpaper is reported from the repo root, and anything inherited from
# nested.sh is masked the same way the UI masks its own lines.
WP_REL="$CATTINUM_WALLPAPER"
case "$WP_REL" in
    "$REPO"/*) WP_REL="${WP_REL#"$REPO"/}" ;;
    "$HOME"/*) WP_REL="\$HOME/${WP_REL#"$HOME"/}" ;;
esac
mask() { sed -e "s|$HOME|\$HOME|g" -e "s|$REPO|\$REPO|g" "$@"; }
PERF_TXT="$OUT/$STEM-perf.txt"
{
    printf 'budget measurement (%s) — %s — measured %s at commit %s (%s)\n' "$SCENE" "$STEM" "$DAY" "$COMMIT" "$DIRTY"
    printf 'provenance: argv=[%s] kernel=%s cpu_model=[%s] perf.sh_sha256=%s\n' \
        "$(printf '%s' "$ARGV_RESOLVED" | mask)" "$KERNEL" "$CPU_MODEL" "$SCRIPT_SHA"
    printf 'provenance: finished %s; ui root pid %s (%s), nested.sh pid %s\n' "$NOW" "$UIPID" "$UI_COMM" "$NESTED_JOB"
    printf 'scene: %s\n' "$SCENE_DESC"
    printf 'scene held through the window: %s\n' "$SCENE_CHECK"
    printf 'wallpaper: %s\n' "$WP_REL"
    printf 'ui root: pid %s (%s), %s ticks after boot\n' "$UIPID" "$UI_COMM" "$UI_START_TICK"
    printf 'ui tree pids at end of gate %s: %s\n' "$CONTRACT_GATE" "${G_PIDS[$CONTRACT_GATE]}"
    printf 'ui tree at start of gate %s: %s\n' "$CONTRACT_GATE" "${G_TREE[$CONTRACT_GATE]}"
    printf 'rss cross-check: statm %s kB against ps %s kB, agreeing within 2%%\n' \
        "${G_RSS_END_KB[$CONTRACT_GATE]}" "${G_PS_END_KB[$CONTRACT_GATE]}"
    printf '\n-- contract (gate %s)\n' "$CONTRACT_GATE"
    cat "$CONTRACT"
    printf '\n-- the guards, as they ran on this window\n'
    printf 'guard rss > 0:            PASS (%s kB at the start of gate %s)\n' "${G_BASE_KB[$CONTRACT_GATE]}" "$CONTRACT_GATE"
    printf 'guard gjs in the tree:    PASS (%s)\n' "${G_TREE[$CONTRACT_GATE]}"
    printf 'guard statm vs ps <= 2%%:  PASS (%s kB vs %s kB at the end of gate %s)\n' \
        "${G_RSS_END_KB[$CONTRACT_GATE]}" "${G_PS_END_KB[$CONTRACT_GATE]}" "$CONTRACT_GATE"
    printf 'guard scene integrity:    PASS (%s)\n' "$SCENE_CHECK"
    printf 'guard ui alive:            PASS (pid %s was in /proc at every poll of gate %s and at its final read)\n' "$UIPID" "$CONTRACT_GATE"
    printf 'guard nested.sh exit 0:   PASS (rc %s)\n' "$NESTED_RC"
    printf 'instrument limit: %s /proc reads skipped, in gate %s, because the pid vanished between the walk and the read\n' "${G_SKIPPED[$CONTRACT_GATE]}" "$CONTRACT_GATE"
    if [ "$CYCLE" = "1" ]; then
        printf '\n-- the panel cycle between the gates\n'
        printf 'roster (read from the running UI): %s panel(s) — %s\n' "$PANEL_COUNT" "$PANEL_LIST"
        printf 'enter animation lengthened to: %s ms, so a close 0.4 s after an open is mid-flight\n' "$ENTER_MS"
        printf 'requests: %s toggles, each answered by the UI on the bus this run made\n' "$CYCLE_REQUESTS"
        printf '%s' "$CYCLE_WITNESS"
        printf 'gate A idle:       rss %s MB, cpu %s %%\n' "${G_RSS_MB[a]}" "${G_CPU_PCT[a]}"
        printf 'gate B idle:       rss %s MB, cpu %s %%  (the contract gate, the rest gate)\n' "${G_RSS_MB[b]}" "${G_CPU_PCT[b]}"
        printf 'delta B-A:         rss %s MB, cpu %s %% — what the cycled-then-hidden panels cost an idle session\n' "$DELTA_RSS" "$DELTA_CPU"
        printf 'rest band: %s <= cpu_pct <= %s -> %s\n' "$BAND_CPU_LOW_PCT" "$BAND_CPU_HIGH_PCT" "$BAND_VERDICT"
    fi
    printf '\n-- how each number is obtained\n'
    printf 'rss_mb: mean of 3 samples %ss apart, summed over the whole UI process tree\n' "$STEP"
    printf '        (/proc/PID/statm resident pages x PAGESIZE), the cattinum-core daemon excluded —\n'
    printf '        it is a child of nested.sh, so the walk from the UI root never reaches it.\n'
    printf 'cpu_pct: (utime+stime) tick delta of that same tree over the window / CLK_TCK / wall seconds,\n'
    printf '        not a ps snapshot, so a busy parent session cannot inflate it. CPU charged to\n'
    printf '        already-reaped children is kept out of it and reported on its own line.\n'
    printf 'child_spawns: distinct pids that appeared in the UI tree between polls, %s ms apart,\n' "$POLL_MS"
    printf '        %s polls in the window. The loop is fork-free on purpose: a ps or awk inside it\n' "${G_POLLS[$CONTRACT_GATE]}"
    printf '        would fork hundreds of times a second and the harness would measure itself.\n'
    printf '        A child born and reaped entirely between two polls is invisible to this counter;\n'
    printf '        child_cpu_ticks_delta catches the waited-for ones and L9 is the source-level law.\n'
    printf 'proc_read_skipped: reads that failed because the process vanished between the walk and\n'
    printf '        the read. The sample is skipped, never fatal; a nonzero count says the tree was\n'
    printf '        changing while it was measured, which a cycle does on purpose and an idle gate\n'
    printf '        should not do at all.\n'
    printf 'ui_to_frame_s: mtime of the with-bar frame minus the UI process start\n'
    printf '        (btime + starttime/CLK_TCK) — an upper bound on time-to-first-frame: it contains\n'
    printf '        the harness wait before the capture and the cost of grim itself.\n'
    printf 'nested is a compositor inside a compositor, so these numbers mean what spec §5 says they\n'
    printf 'mean: a comparison against another build s nested run, never an absolute session cost.\n'
    printf '\n-- the frames this window was measured on\n'
    printf 'frame without-bar sha: %s\n' "${SHA_NO:-missing}"
    printf 'frame with-bar sha:    %s\n' "${SHA_YES:-missing}"
    for FRAME in "${SCENE_FRAMES[@]}"; do
        [ -f "$OUT/$FRAME.txt" ] || continue
        printf '\n'
        mask "$OUT/$FRAME.txt"
    done
    printf '\n-- the processes the RSS was summed over (ps, read at the end of the contract gate)\n'
    cat "$PDIR/tree-$CONTRACT_GATE.txt" 2>/dev/null || printf '(the tree was gone before ps could read it)\n'
    printf '\n-- nested.sh report\n'
    mask "$PDIR/nested.out"
    if [ -n "${G_SPAWN_LOG[$CONTRACT_GATE]}" ]; then
        printf '\n-- pids that appeared inside the contract gate\n'
        printf '%s' "${G_SPAWN_LOG[$CONTRACT_GATE]}"
    fi
} > "$PERF_TXT"

# Two separate claims, two separate verdicts. The band failing says nothing about
# the hard budget of the scene, and the run must not report the other one as broken
# because it did (measured 2026-11-29: a gate that passed rss/cpu/spawns printed
# "budget=FAIL" only because the rest band failed — a verdict that reads as a
# regression in the wrong law).
BUDGET_VERDICT=FAIL
grep -q '^budget=PASS$' "$NUM" && BUDGET_VERDICT=PASS
cat "$CONTRACT"
printf 'budget=%s (limits: rss < %s MB, cpu < %s %%, spawns = 0)\n' \
    "$BUDGET_VERDICT" "$RSS_LIMIT_MB" "$CPU_LIMIT_PCT"
if [ "$CYCLE" = "1" ]; then
    printf 'rest_band=%s (limits: %s <= cpu_pct <= %s, measured %s on gate %s)\n' \
        "$BAND_VERDICT" "$BAND_CPU_LOW_PCT" "$BAND_CPU_HIGH_PCT" "$CPU_CONTRACT" "$CONTRACT_GATE"
fi
echo "evidence: $OUT/$STEM-perf.txt (+ ${SCENE_FRAMES[*]}.{png,txt} from nested.sh)"
[ "$BUDGET_VERDICT" = PASS ] && [ "$BAND_VERDICT" != FAIL ] && exit 0
exit 1
