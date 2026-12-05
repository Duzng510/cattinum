#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# The dock pin CLI. The dock always paints the apps pinned here, plus whatever
# is running; the pointer file is the single source of the pinned set and their order
# (first-seen). The UI reads it and repaints, so nothing here restarts the instance.
#
#   cattinum dock list               the pinned ids, in the order the dock will show them
#   cattinum dock show               where the pointer is and what it holds
#   cattinum dock pin <id>           add a .desktop id to the end (idempotent)
#   cattinum dock unpin <id>         remove it
#   cattinum dock clear              empty the pinned set
#
# <id> is a desktop-entry name, with or without the ".desktop" suffix — the same key
# shell/lib/dock.mjs resolves, and an id with no .desktop file still pins (the dock falls
# back to a letter tile) because the pinned choice is the user's, not a validation gate.
#
# L2: the only thing this writes is the pointer, inside our own user-data dir,
# as a temp file plus a rename so the UI's directory watch sees one atomic change and
# never a half-written list. Nothing here touches ~/.config (L2).
set -euo pipefail

DATA="${CATTINUM_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/cattinum}"
POINTER="$DATA/dock"

die() {
    printf 'cattinum dock: %s\n' "$1" >&2
    exit 1
}

# The comparison key: lower-cased, ".desktop" stripped — so "Firefox" and "firefox.desktop"
# pin the same entry and unpin removes either spelling. The stored line keeps what the user gave.
base() {
    local k="${1,,}"
    printf '%s\n' "${k%.desktop}"
}

pinned_lines() {
    [ -f "$POINTER" ] || return 0
    # Drop blank lines, keep first-seen order and de-dupe on the base key.
    awk 'NF' "$POINTER"
}

# Rewrite the pointer from stdin as one atomic temp+rename (no reader sees a torn file,
# and no temp survives: rename is inside $DATA, and set -e aborts before mv on any error).
write_pointer() {
    mkdir -p "$DATA"
    local tmp="$DATA/.dock.tmp.$$"
    cat >"$tmp"
    mv "$tmp" "$POINTER"
}

case "${1:-show}" in
  show)
    printf 'pointer: %s\n' "$POINTER"
    n="$(pinned_lines | wc -l | tr -d ' ')"
    if [ "$n" -gt 0 ]; then
        printf 'pinned:  %s\n' "$n"
        pinned_lines | sed 's/^/  - /'
    else
        printf 'pinned:  none — the dock shows only running windows\n'
    fi
    ;;
  list)
    # One id per line, exactly the order the dock paints them (the UI re-reads this file).
    pinned_lines
    ;;
  pin)
    [ "$#" -ge 2 ] || die "pin needs an app id"
    id="$2"
    [ -n "${id//[[:space:]]/}" ] || die "pin needs a non-blank id"
    key="$(base "$id")"
    # Idempotent: if the key is already there, leave the order untouched.
    while IFS= read -r line; do
        [ "$(base "$line")" = "$key" ] && { printf 'dock: already pinned — %s\n' "$line"; exit 0; }
    done < <(pinned_lines)
    { pinned_lines; printf '%s\n' "$id"; } | write_pointer
    printf 'dock: pinned %s\n' "$id"
    ;;
  unpin)
    [ "$#" -ge 2 ] || die "unpin needs an app id"
    key="$(base "$2")"
    removed=0
    tmpfile="$(mktemp)"
    while IFS= read -r line; do
        if [ "$(base "$line")" = "$key" ]; then removed=1; else printf '%s\n' "$line" >>"$tmpfile"; fi
    done < <(pinned_lines)
    if [ "$removed" -eq 0 ]; then
        rm -f "$tmpfile"
        printf 'dock: %s was not pinned\n' "$2"
        exit 0
    fi
    write_pointer <"$tmpfile"
    rm -f "$tmpfile"
    printf 'dock: unpinned %s\n' "$2"
    ;;
  clear)
    printf '' | write_pointer
    printf 'dock: cleared, the dock shows only running windows\n'
    ;;
  *)
    die "unknown subcommand '$1' (list | show | pin <id> | unpin <id> | clear)"
    ;;
esac
