#!/usr/bin/env bash
# cattinum · undo: removes the symlinks scripts/bootstrap.sh recorded in the manifest and nothing else.
# This is not `git checkout main -- paths`, which leaves files it never tracked on disk (docs/SPEC.md §7).
set -u -o pipefail

REPO="${BASH_SOURCE[0]%/*}"
REPO="$(cd -- "$REPO/.." && pwd)"
TAB=$'\t'

usage() {
  printf 'usage: bash scripts/rollback.sh\n'
  printf '  remove every destination the bootstrap manifest records as linked by this repo\n'
  printf '  a link that points elsewhere, a real file or directory, and an adopted pair all stay put\n'
}

die() {
  printf 'rollback: %s\n' "$1" >&2
  exit 1
}

note() {
  printf 'rollback: %s\n' "$1"
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  '') ;;
  *)
    usage >&2
    die "unknown argument: $1"
    ;;
esac

# The same rule scripts/bootstrap.sh resolves with, restated rather than sourced so this script stays
# standalone; the row in tools/verify.sh applies with one script and undoes with the other, which is
# what proves the two agree on a path instead of trusting the prose.
state_home() {
  local root="${XDG_STATE_HOME:-}"
  if [ -z "$root" ]; then
    [ -n "${HOME:-}" ] || {
      printf 'rollback: XDG_STATE_HOME is unset and HOME is unavailable\n' >&2
      return 1
    }
    root="${HOME%/}/.local/state"
  fi
  case "$root" in
    /*) printf '%s' "${root%/}" ;;
    *)
      printf 'rollback: XDG_STATE_HOME is not an absolute path: %s\n' "$root" >&2
      return 1
      ;;
  esac
}

STATE_HOME="$(state_home)" || exit 1
[ -n "$STATE_HOME" ] || exit 1
STATE_DIR="$STATE_HOME/cattinum"
MANIFEST="$STATE_DIR/bootstrap-manifest.tsv"

if [ ! -e "$MANIFEST" ]; then
  note "no manifest at $MANIFEST — nothing this repo recorded, nothing removed"
  exit 0
fi
if [ -L "$MANIFEST" ] || [ ! -f "$MANIFEST" ]; then
  die "$MANIFEST is not a regular file"
fi
if [ -L "$STATE_DIR" ]; then
  die "$STATE_DIR is a symlink"
fi

ROWS=()
while IFS= read -r line; do
  case "$line" in
    '' | '#'*) continue ;;
  esac
  ROWS+=("$line")
done <"$MANIFEST"

if [ ${#ROWS[@]} -eq 0 ]; then
  rm -- "$MANIFEST" || die "cannot remove $MANIFEST"
  note 'the manifest held no pair, so it is gone'
  exit 0
fi

# One pass decides every row; `left` counts what a full undo may not claim, and it is what the exit
# code reports.
KEEP=()
removed=0
absent=0
untouched=0
stuck=0
for row in "${ROWS[@]}"; do
  IFS=$'\t' read -r state src dest <<<"$row"
  [ -n "${dest:-}" ] || {
    note "skipped a malformed manifest row: $row"
    KEEP+=("$row")
    stuck=$((stuck + 1))
    continue
  }
  if [ ! -L "$dest" ]; then
    if [ -e "$dest" ]; then
      note "kept $dest — it is a ${state} row but the path is not a symlink, and this script removes no real file"
      KEEP+=("$row")
      stuck=$((stuck + 1))
    else
      note "absent $dest — already gone, so its ${state} row leaves the manifest"
      absent=$((absent + 1))
    fi
    continue
  fi
  if [ "$state" != linked ]; then
    note "kept $dest — recorded as $state, a pair this repo adopted rather than created"
    KEEP+=("$row")
    untouched=$((untouched + 1))
    continue
  fi
  resolved="$(realpath -- "$dest" 2>/dev/null)"
  wanted="$(realpath -- "$src" 2>/dev/null)"
  inside=0
  case "$resolved" in
    "$REPO"/*) inside=1 ;;
  esac
  if [ -z "$wanted" ] || [ "$resolved" != "$wanted" ] || [ "$inside" -ne 1 ]; then
    note "kept $dest — it resolves to ${resolved:-nothing}, not to the recorded source $src inside $REPO"
    KEEP+=("$row")
    stuck=$((stuck + 1))
    continue
  fi
  rm -- "$dest" || die "cannot remove $dest"
  note "removed $dest — it pointed at $src"
  removed=$((removed + 1))
done

if [ ${#KEEP[@]} -eq 0 ]; then
  rm -- "$MANIFEST" || die "cannot remove $MANIFEST"
  note "manifest: $MANIFEST removed with its last pair"
else
  tmp="$(mktemp "$STATE_DIR/.bootstrap-manifest.tsv.XXXXXX")" || die "cannot write into $STATE_DIR"
  if printf '%s\n' \
    '# cattinum bootstrap manifest — one tab-separated state, source, destination per line' \
    "$(printf '%s\n' "${KEEP[@]}")" >"$tmp"; then
    mv -f -- "$tmp" "$MANIFEST" || {
      rm -f -- "$tmp"
      die "cannot replace $MANIFEST"
    }
  else
    rm -f -- "$tmp"
    die "cannot write $tmp"
  fi
  note "manifest: $MANIFEST keeps ${#KEEP[@]} row(s)"
fi

note "$removed removed, $absent already absent, $untouched adopted and left in place, $stuck not undoable"
[ "$stuck" -eq 0 ] || exit 1
exit 0
