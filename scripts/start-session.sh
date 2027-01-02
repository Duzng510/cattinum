#!/usr/bin/env bash
# cattinum · session launcher: prepares the session environment, keeps one daemon alive,
# owns the runtime signature, and hands off to Hyprland.
set -u -o pipefail

REPO="${BASH_SOURCE[0]%/*}"
REPO="$(cd -- "$REPO/.." && pwd)"
SYSFS_BACKLIGHT=/sys/class/backlight
STAMP=0

usage() {
  printf 'usage: bash scripts/start-session.sh [--stamp] [--backlight-sysfs DIR]\n'
}

die() {
  printf 'start-session: %s\n' "$1" >&2
  exit 1
}

warn() {
  printf 'start-session: %s\n' "$1" >&2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --stamp)
      STAMP=1
      shift
      ;;
    --backlight-sysfs)
      [ $# -ge 2 ] || die '--backlight-sysfs needs a directory'
      [ -d "$2" ] || die "--backlight-sysfs: not a directory: $2"
      SYSFS_BACKLIGHT="${2%/}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "unknown argument: $1"
      ;;
  esac
done

# A `die` inside a command substitution only ends that subshell, so the resolve is guarded twice: the
# caller refuses its exit status, and every writer below refuses an empty path anyway. Without both, a
# refusal turns `rm -f -- "$SESSION_DIR/hypr.sig"` into an unlink at the filesystem root.
session_dir_set() {
  [ -n "${SESSION_DIR:-}" ]
}

# The daemon refuses to guess this path (core/src/env.rs), so the launcher must not either.
session_dir() {
  local root="${XDG_RUNTIME_DIR:-}"
  [ -n "$root" ] || die 'XDG_RUNTIME_DIR is unset or empty'
  printf '%s/cattinum' "$root"
}

# A leftover directory nobody owns is not ours to tighten: chmod on another user's path would be
# the blind write docs/SPEC.md §5 forbids.
writable_by_group_or_other() { # $1 = octal permission string
  local perm="$1" digits
  case "$perm" in
    ???) digits="${perm:1}" ;;
    ???*) digits="${perm: -2}" ;;
    *) return 0 ;;
  esac
  case "$digits" in
    *[2367]*) return 0 ;;
  esac
  return 1
}

ensure_session_dir() {
  local dir perm
  dir="$(session_dir)" || return 1
  if [ -L "$dir" ]; then
    die "$dir is a symlink"
  fi
  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    die "$dir exists and is not a directory"
  fi
  if [ -d "$dir" ]; then
    [ "$(stat -c %u "$dir")" = "$EUID" ] || die "$dir belongs to another user"
    perm="$(stat -c %a "$dir")"
    writable_by_group_or_other "$perm" && die "$dir is group- or other-writable ($perm)"
  else
    mkdir -p -- "$dir" || die "cannot create $dir"
  fi
  chmod 700 -- "$dir" || die "cannot set 0700 on $dir"
  [ "$(stat -c %a "$dir")" = "700" ] || die "$dir is not 0700 after chmod"
  printf '%s' "$dir"
}

write_atomic() { # $1 = directory, $2 = file name, $3 = content
  local tmp
  [ -n "$1" ] || return 1
  umask 077
  tmp="$(mktemp "$1/.${2}.XXXXXX")" || return 1
  if printf '%s\n' "$3" >"$tmp"; then
    mv -f -- "$tmp" "$1/$2" || {
      rm -f -- "$tmp"
      return 1
    }
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

# docs/SPEC.md §0 note 3, branch by branch. Nothing here is fatal: a missing device name costs the
# brightness OSD, not the session.
backlight_name_usable() { # $1 = basename
  local dev="$SYSFS_BACKLIGHT/$1" max actual
  [ -d "$dev" ] || return 1
  actual="$(cat "$dev/actual_brightness" 2>/dev/null)" || return 1
  max="$(cat "$dev/max_brightness" 2>/dev/null)" || return 1
  [ -n "$actual" ] || return 1
  case "$max" in '' | *[!0-9]*) return 1 ;; esac
  [ "$max" -gt 0 ]
}

list_backlight_devices() {
  local entry
  for entry in "$SYSFS_BACKLIGHT"/*; do
    [ -d "$entry" ] || continue
    printf '%s\n' "${entry##*/}"
  done
}

backlight_rank() { # $1 = name -> 0 raw, 1 platform, 2 firmware, 3 anything else
  local type
  type="$(cat "$SYSFS_BACKLIGHT/$1/type" 2>/dev/null)"
  case "$type" in
    raw) printf '0' ;;
    platform) printf '1' ;;
    firmware) printf '2' ;;
    *) printf '3' ;;
  esac
}

resolve_backlight() {
  local want candidates chosen=() tied=() rank best name entry
  want="${CATTINUM_BACKLIGHT:-}"
  if [ -n "$want" ]; then
    case "$want" in
      */* | . | .. | .*)
        unset CATTINUM_BACKLIGHT
        warn "CATTINUM_BACKLIGHT=$want is not a usable device name; unset"
        return 0
        ;;
    esac
    if backlight_name_usable "$want"; then
      export CATTINUM_BACKLIGHT="$want"
      return 0
    fi
    unset CATTINUM_BACKLIGHT
    warn "CATTINUM_BACKLIGHT=$want is absent or unreadable; unset"
    return 0
  fi

  candidates="$(list_backlight_devices)"
  case "$candidates" in
    '')
      unset CATTINUM_BACKLIGHT
      return 0
      ;;
  esac
  if [ "$(printf '%s\n' "$candidates" | wc -l)" -eq 1 ]; then
    name="$candidates"
    if backlight_name_usable "$name"; then
      export CATTINUM_BACKLIGHT="$name"
    else
      unset CATTINUM_BACKLIGHT
    fi
    return 0
  fi

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    backlight_name_usable "$name" || continue
    rank="$(backlight_rank "$name")"
    chosen+=("$rank $name")
  done <<<"$candidates"

  if [ ${#chosen[@]} -eq 0 ]; then
    unset CATTINUM_BACKLIGHT
    return 0
  fi
  best="$(printf '%s\n' "${chosen[@]}" | sort -n | head -1)"
  best="${best%% *}"
  tied=()
  for entry in "${chosen[@]}"; do
    [ "${entry%% *}" = "$best" ] && tied+=("${entry#* }")
  done
  if [ ${#tied[@]} -gt 1 ]; then
    unset CATTINUM_BACKLIGHT
    warn "several backlight devices share the best type, pin one with CATTINUM_BACKLIGHT: ${tied[*]}"
    return 0
  fi
  export CATTINUM_BACKLIGHT="${tied[0]}"
}

# Resolved by name first, then by the closed candidate list (docs/adr/0006): a path fallback may
# never outrank what the caller put on PATH.
daemon_binary() {
  local found candidate
  found="$(command -v cattinum-core 2>/dev/null)"
  if [ -n "$found" ]; then
    printf '%s' "$found"
    return 0
  fi
  for candidate in "$REPO/core/target/release/cattinum-core" "$REPO/core/target/debug/cattinum-core"; do
    if [ -x "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

# A recycled PID passes `kill -0`, so the pidfile is trusted only by the argv the kernel recorded.
pid_is_our_daemon() { # $1 = pid
  local pid="$1" cmdline argv0 want="${DAEMON_BIN##*/}"
  case "$pid" in '' | *[!0-9]*) return 1 ;; esac
  # bash drops NUL bytes from command substitution, so the separator has to become a newline first.
  cmdline="$(tr '\0' '\n' <"/proc/$pid/cmdline" 2>/dev/null)" || return 1
  argv0="${cmdline%%$'\n'*}"
  [ -n "$argv0" ] || return 1
  [ "${argv0##*/}" = "$want" ]
}

recorded_daemon_pid() {
  local pid
  session_dir_set || return 1
  [ -f "$SESSION_DIR/core.pid" ] || return 1
  pid="$(cat "$SESSION_DIR/core.pid" 2>/dev/null)" || return 1
  pid="${pid%$'\n'*}"
  pid_is_our_daemon "$pid" || return 1
  printf '%s' "$pid"
}

DAEMON_PID=""

ensure_daemon() {
  if DAEMON_PID="$(recorded_daemon_pid)"; then
    return 0
  fi
  DAEMON_PID=""
  session_dir_set || die 'refusing to start a daemon whose pidfile has nowhere to live'
  [ -e "$SESSION_DIR/core.pid" ] && rm -f -- "$SESSION_DIR/core.pid"
  "$DAEMON_BIN" daemon >/dev/null 2>&1 &
  DAEMON_PID=$!
  # core.pid names the process this launcher started; it is not a claim that the bus is up. The
  # socket is that claim, and bind_fresh (core/src/server.rs) is what arbitrates it.
  write_atomic "$SESSION_DIR" core.pid "$DAEMON_PID" || warn "could not record $SESSION_DIR/core.pid"
}

stop_daemon() {
  [ -n "$DAEMON_PID" ] || return 0
  kill -0 "$DAEMON_PID" 2>/dev/null || return 0
  kill -TERM "$DAEMON_PID" 2>/dev/null || return 0
  local i
  for ((i = 0; i < 40; i++)); do
    kill -0 "$DAEMON_PID" 2>/dev/null || break
    sleep 0.1
  done
  kill -0 "$DAEMON_PID" 2>/dev/null && kill -KILL "$DAEMON_PID" 2>/dev/null
  wait "$DAEMON_PID" 2>/dev/null
  DAEMON_PID=""
}

teardown() {
  stop_daemon
  # Only the files this script creates go: core.sock belongs to the daemon, and a blind rm -rf
  # would delete whatever a later row put next to them.
  session_dir_set || return 0
  rm -f -- "$SESSION_DIR/core.pid" "$SESSION_DIR/hypr.sig"
  rmdir -- "$SESSION_DIR" 2>/dev/null
}

stamp_session() {
  local sig
  session_dir_set || die 'refusing to stamp into an unclaimed session directory'
  sig="${HYPRLAND_INSTANCE_SIGNATURE:-}"
  case "$sig" in
    '') die "HYPRLAND_INSTANCE_SIGNATURE is empty: refusing to write an unsafe signature" ;;
    *[[:space:]]*) die 'HYPRLAND_INSTANCE_SIGNATURE contains whitespace: refusing to stamp it' ;;
  esac
  write_atomic "$SESSION_DIR" hypr.sig "$sig" || die "cannot write $SESSION_DIR/hypr.sig"
}

SESSION_DIR="$(ensure_session_dir)" || exit 1
[ -n "$SESSION_DIR" ] || die 'the session directory came back empty'

if [ "$STAMP" -eq 1 ]; then
  stamp_session
  exit 0
fi

DAEMON_BIN="$(daemon_binary)" ||
  die "no cattinum-core binary found (looked for the name on PATH, then $REPO/core/target/{release,debug}/cattinum-core)"

resolve_backlight
ensure_daemon

# A signature left by a crashed session must not survive into a new one: it would let a reload be
# aimed at an instance that is already gone.
session_dir_set && rm -f -- "$SESSION_DIR/hypr.sig"

LAUNCH_BIN="$(command -v start-hyprland 2>/dev/null)" ||
  die 'start-hyprland is not on PATH'

trap 'teardown; exit 130' INT
trap 'teardown; exit 143' TERM

"$LAUNCH_BIN" -- --config "$REPO/hypr/hyprland.lua" &
HYPRLAND_PID=$!
wait "$HYPRLAND_PID"
HYPRLAND_RC=$?
teardown
exit "$HYPRLAND_RC"
