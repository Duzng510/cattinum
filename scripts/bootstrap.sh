#!/usr/bin/env bash
# cattinum · install plan: labels every destination before a single write, links the settled sources
# with --apply, and is the one writer of the manifest `scripts/rollback.sh` undoes.
set -u -o pipefail

REPO="${BASH_SOURCE[0]%/*}"
REPO="$(cd -- "$REPO/.." && pwd)"
BIN="$REPO/core/target/release/cattinum-core"
TAB=$'\t'

usage() {
  printf 'usage: bash scripts/bootstrap.sh [--apply | --status]\n'
  printf '  (no flag)  print the plan and label every destination, write nothing\n'
  printf '  --apply    link the plan and record it in the manifest (owner-run, docs/SPEC.md §7)\n'
  printf '  --status   compare the plan, the disk and the manifest, write nothing\n'
}

die() { # $1 = message, $2 = exit code
  printf 'bootstrap: %s\n' "$1" >&2
  exit "${2:-1}"
}

note() {
  printf 'bootstrap: %s\n' "$1"
}

MODE=plan
while [ $# -gt 0 ]; do
  case "$1" in
    --apply)
      MODE=apply
      shift
      ;;
    --status)
      MODE=status
      shift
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

# Resolving an XDG variable grants a path, never a guess: an empty or relative root would point the
# plan at a directory nobody claimed, and "$HOME/.config" with HOME unset is `.config` — a write beside
# whatever the working directory happens to be.
xdg_root() { # $1 = variable value, $2 = fallback below $HOME, $3 = variable name
  local value="$1" fallback="$2" name="$3" home
  if [ -z "$value" ]; then
    home="${HOME:-}"
    [ -n "$home" ] || {
      printf 'bootstrap: %s is unset and HOME is unavailable, so there is no root to resolve\n' "$name" >&2
      return 1
    }
    case "$home" in
      /*) ;;
      *)
        printf 'bootstrap: HOME is not an absolute path: %s\n' "$home" >&2
        return 1
        ;;
    esac
    value="$home/$fallback"
  fi
  case "$value" in
    /*) ;;
    *)
      printf 'bootstrap: %s is not an absolute path: %s\n' "$name" "$value" >&2
      return 1
      ;;
  esac
  printf '%s' "${value%/}"
}

# A `die` inside a command substitution only ends that subshell, so each resolve is guarded twice: the
# caller refuses the exit status and refuses an empty value besides.
CONFIG_HOME="$(xdg_root "${XDG_CONFIG_HOME:-}" ".config" XDG_CONFIG_HOME)" || exit 1
STATE_HOME="$(xdg_root "${XDG_STATE_HOME:-}" ".local/state" XDG_STATE_HOME)" || exit 1
[ -n "$CONFIG_HOME" ] && [ -n "$STATE_HOME" ] || exit 1
MANIFEST="$STATE_HOME/cattinum/bootstrap-manifest.tsv"
STATE_DIR="$STATE_HOME/cattinum"

# The plan is the settled half of the install table in docs/architecture.md §7, one pair per line: a
# destination joins only once the owner settles it. `theme/catppuccin-mocha.toml` and `docs/**` stay in
# the repo by that same table, and `quickshell/` plus the terminal trio have no destination yet — an
# entry here the table does not approve is a second plan nobody signed off.
PLAN=("hypr${TAB}$REPO/hypr${TAB}$CONFIG_HOME/hypr")

# ---- manifest ----

MANIFEST_ROWS=()

read_manifest() {
  local line
  MANIFEST_ROWS=()
  [ -f "$MANIFEST" ] || return 0
  [ -L "$MANIFEST" ] && die "$MANIFEST is a symlink"
  while IFS= read -r line; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    MANIFEST_ROWS+=("$line")
  done <"$MANIFEST"
}

manifest_state() { # $1 = destination -> prints the recorded state, non-zero when the pair is unrecorded
  local row state src dest
  for row in "${MANIFEST_ROWS[@]+"${MANIFEST_ROWS[@]}"}"; do
    IFS=$'\t' read -r state src dest <<<"$row"
    [ "${dest:-}" = "$1" ] || continue
    printf '%s' "$state"
    return 0
  done
  return 1
}

# Temp file plus rename, the same shape scripts/start-session.sh uses for the session state: a reader
# never sees a half-written manifest.
write_manifest() { # $1 = manifest rows, one per line
  local rows="$1" tmp
  if [ -L "$STATE_DIR" ]; then
    die "$STATE_DIR is a symlink"
  fi
  if [ -e "$STATE_DIR" ] && [ ! -d "$STATE_DIR" ]; then
    die "$STATE_DIR exists and is not a directory"
  fi
  [ -d "$STATE_DIR" ] || mkdir -p -- "$STATE_DIR" || die "cannot create $STATE_DIR"
  umask 077
  tmp="$(mktemp "$STATE_DIR/.bootstrap-manifest.tsv.XXXXXX")" || die "cannot write into $STATE_DIR"
  if printf '%s\n' \
    '# cattinum bootstrap manifest — one tab-separated state, source, destination per line' \
    "$rows" >"$tmp"; then
    mv -f -- "$tmp" "$MANIFEST" || {
      rm -f -- "$tmp"
      die "cannot replace $MANIFEST"
    }
    return 0
  fi
  rm -f -- "$tmp"
  die "cannot write $tmp"
}

# ---- preflight ----

# One label per destination and every conflict named: docs/SPEC.md §7 refuses the whole batch, so the
# owner reads the full list instead of hitting one obstacle per run.
STATES=()
REASONS=()

preflight() {
  local entry rel src dest reason target
  STATES=()
  REASONS=()
  for entry in "${PLAN[@]}"; do
    IFS=$'\t' read -r rel src dest <<<"$entry"
    reason=""
    target=""
    if [ ! -e "$src" ] && [ ! -L "$src" ]; then
      reason="the repo source $rel is missing"
    elif [ -L "$dest" ]; then
      target="$(realpath -- "$dest" 2>/dev/null)"
      if [ -z "$target" ]; then
        reason="a symlink that resolves to nothing"
      elif [ "$target" != "$(realpath -- "$src")" ]; then
        reason="a symlink to $target"
      fi
    elif [ -e "$dest" ]; then
      reason="a real file or directory already sits there"
    fi
    if [ -n "$reason" ]; then
      STATES+=("CONFLICT")
    elif [ -e "$dest" ]; then
      STATES+=("OK")
    else
      STATES+=("CREATE")
    fi
    REASONS+=("$reason")
  done
}

print_plan() {
  local i rel src dest
  for i in "${!PLAN[@]}"; do
    IFS=$'\t' read -r rel src dest <<<"${PLAN[$i]}"
    printf '  %-8s %s -> %s\n' "${STATES[$i]}" "$rel" "$dest"
    if [ -n "${REASONS[$i]}" ]; then
      printf '           %s\n' "${REASONS[$i]}"
    else
      printf '           source: %s\n' "$src"
    fi
  done
}

count_state() { # $1 = label -> how many destinations carry it
  local i n=0
  for i in "${STATES[@]}"; do
    [ "$i" = "$1" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

# The daemon an adopted session starts has to exist before the config that starts it is installed: a
# linked hypr/ with no binary is a session with nothing behind it (docs/SPEC.md §7, exit 3).
binary_ready() {
  [ -x "$BIN" ]
}

# ---- modes ----

run_plan() {
  local n_create n_ok n_conflict
  preflight
  printf 'bootstrap: plan (mode=%s, writes=no)\n' "$MODE"
  print_plan
  binary_ready ||
    note "missing artifact: $BIN — build it with: cargo build --release --manifest-path core/Cargo.toml"
  n_create="$(count_state CREATE)"
  n_ok="$(count_state OK)"
  n_conflict="$(count_state CONFLICT)"
  note "$n_create to link, $n_ok already linked, $n_conflict conflict(s)"
  [ -f "$MANIFEST" ] && note "manifest: $MANIFEST" || note 'manifest: absent'
  [ "$n_conflict" -eq 0 ]
}

run_apply() {
  local entry rel src dest i state recorded rows='' new_rows=() keep row
  preflight
  print_plan
  if ! binary_ready; then
    die "refusing: $BIN is missing, so the session this config starts has no daemon to run (build it with: cargo build --release --manifest-path core/Cargo.toml)" 3
  fi
  if [ "$(count_state CONFLICT)" -gt 0 ]; then
    die "refusing the batch: nothing linked, no backup taken, the manifest is untouched"
  fi

  # The manifest is written last, so an unwritable state directory is caught before a link exists.
  read_manifest
  for i in "${!PLAN[@]}"; do
    IFS=$'\t' read -r rel src dest <<<"${PLAN[$i]}"
    # `linked` is a pair this run created and `adopted` one it inherited. A row left behind by an
    # install the owner removed by hand must not talk a fresh link out of being undoable, and a pair
    # that was already correct on disk must stay out of undo's reach whatever the old row claimed.
    if [ "${STATES[$i]}" = "CREATE" ]; then
      new_rows+=("linked${TAB}${src}${TAB}${dest}")
    elif recorded="$(manifest_state "$dest")"; then
      new_rows+=("${recorded}${TAB}${src}${TAB}${dest}")
    else
      new_rows+=("adopted${TAB}${src}${TAB}${dest}")
    fi
  done
  for entry in "${MANIFEST_ROWS[@]+"${MANIFEST_ROWS[@]}"}"; do
    IFS=$'\t' read -r state src dest <<<"$entry"
    keep=1
    for row in "${new_rows[@]}"; do
      [ "${row##*"$TAB"}" = "$dest" ] && keep=0
    done
    [ "$keep" -eq 1 ] && new_rows+=("$entry")
  done
  printf -v rows '%s\n' "${new_rows[@]}"
  rows="${rows%$'\n'}"

  for entry in "${PLAN[@]}"; do
    IFS=$'\t' read -r rel src dest <<<"$entry"
    [ -e "$dest" ] && continue
    mkdir -p -- "${dest%/*}" || die "cannot create ${dest%/*}"
    ln -s -- "$src" "$dest" || die "cannot link $src -> $dest; the manifest was not written"
    note "linked $dest -> $src"
  done
  write_manifest "$rows"
  note "manifest: $MANIFEST ($(printf '%s\n' "${new_rows[@]}" | grep -c . ) row(s))"
  note "applied: $(count_state CREATE) linked, $(count_state OK) already in place"
}

run_status() {
  local entry rel src dest i state problems=0 row in_plan entry2 rel2 src2 dest2
  preflight
  read_manifest
  printf 'bootstrap: status (mode=status, writes=no)\n'
  for i in "${!PLAN[@]}"; do
    IFS=$'\t' read -r rel src dest <<<"${PLAN[$i]}"
    state="$(manifest_state "$dest")" || state=""
    if [ "${STATES[$i]}" = "CONFLICT" ]; then
      if [ -n "$state" ]; then
        printf '  %-11s %s — %s, recorded as %s\n' 'STALE' "$dest" "${REASONS[$i]}" "$state"
      else
        printf '  %-11s %s — %s\n' 'CONFLICT' "$dest" "${REASONS[$i]}"
      fi
      problems=$((problems + 1))
    elif [ "${STATES[$i]}" = "OK" ]; then
      case "$state" in
        linked) printf '  %-11s %s\n' 'LINKED' "$dest" ;;
        adopted) printf '  %-11s %s\n' 'ADOPTED' "$dest" ;;
        *) printf '  %-11s %s\n' 'UNRECORDED' "$dest — installed by hand, so rollback leaves it" ;;
      esac
    elif [ -n "$state" ]; then
      printf '  %-11s %s — recorded as %s, absent from disk\n' 'STALE' "$dest" "$state"
      problems=$((problems + 1))
    else
      printf '  %-11s %s\n' 'ABSENT' "$dest"
    fi
  done
  for row in "${MANIFEST_ROWS[@]+"${MANIFEST_ROWS[@]}"}"; do
    IFS=$'\t' read -r state src dest <<<"$row"
    in_plan=0
    for entry2 in "${PLAN[@]}"; do
      IFS=$'\t' read -r rel2 src2 dest2 <<<"$entry2"
      [ "$dest2" = "$dest" ] && in_plan=1
    done
    [ "$in_plan" -eq 1 ] && continue
    if [ -L "$dest" ] && [ "$(realpath -- "$dest" 2>/dev/null)" = "$(realpath -- "$src" 2>/dev/null)" ]; then
      printf '  %-11s %s — recorded as %s, off the current plan\n' 'OFF-PLAN' "$dest" "$state"
    else
      printf '  %-11s %s — recorded as %s, off the current plan and not on disk\n' 'OFF-PLAN' "$dest" "$state"
    fi
  done
  if [ -f "$MANIFEST" ]; then
    note "manifest: $MANIFEST ($(printf '%s\n' "${MANIFEST_ROWS[@]}" | grep -c . ) row(s))"
  else
    note 'manifest: absent'
  fi
  if [ "$problems" -gt 0 ]; then
    note "$problems disagreement(s) between the plan, the disk and the manifest"
    return 1
  fi
  note 'the plan, the disk and the manifest agree'
  return 0
}

case "$MODE" in
  plan) run_plan ;;
  apply) run_apply ;;
  status) run_status ;;
esac
exit $?
