#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# The wallpaper choice CLI. The user points the shell at an image of their
# own; the UI reads the pointer and repaints, so nothing here restarts the instance.
#
#   cattinum wallpaper list              what the folder offers, with the current one marked
#   cattinum wallpaper show              where the pointer is and what it holds
#   cattinum wallpaper set <file>        choose one image
#   cattinum wallpaper next              walk the folder, wrapping at the end
#   cattinum wallpaper clear             back to the token gradient
#
# L2: the only thing this writes is the pointer, inside our own user-data
# dir, and it writes it as a temp file plus a rename so a reader never sees a
# half-written path. Nothing here touches ~/.config (L2), and nothing is copied
# into the repo (L6): the image stays where the user put it.
set -euo pipefail

DATA="${CATTINUM_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/cattinum}"
POINTER="$DATA/wallpaper"
MENU_DIR="${CATTINUM_WALLPAPER_DIR:-$HOME/Pictures/Wallpapers}"
# Only what shapes the menu: the UI does not filter by name, it decodes and falls
# back, so an exotic format is refused here rather than silently becoming a gradient.
EXTS="png jpg jpeg webp bmp"

shopt -s nullglob

die() {
    printf 'cattinum wallpaper: %s\n' "$1" >&2
    exit 1
}

is_image() {
    local ext="${1##*.}"
    ext="${ext,,}"
    [[ " $EXTS " == *" $ext "* ]]
}

menu() {
    [ -d "$MENU_DIR" ] || return 0
    local f
    for f in "$MENU_DIR"/*; do
        [ -f "$f" ] && is_image "$f" && printf '%s\n' "$f"
    done | LC_ALL=C sort
}

chosen=""
if [ -f "$POINTER" ]; then
    chosen="$(head -n1 "$POINTER" | tr -d '\r\n')"
fi

case "${1:-show}" in
  show)
    printf 'pointer: %s\n' "$POINTER"
    printf 'folder:  %s\n' "$MENU_DIR"
    if [ -n "$chosen" ]; then
        printf 'chosen:  %s\n' "$chosen"
        [ -r "$chosen" ] || printf '         (not readable right now — the shell paints the gradient)\n'
    else
        printf 'chosen:  none — the gradient shows\n'
    fi
    ;;
  list)
    count=0
    while IFS= read -r f; do
        count=$((count + 1))
        [ "$f" = "$chosen" ] && printf '  [x] %s\n' "$f" || printf '  [ ] %s\n' "$f"
    done < <(menu)
    [ "$count" -gt 0 ] || printf 'no images in %s (add some, or use: cattinum wallpaper set <file>)\n' "$MENU_DIR"
    ;;
  set)
    [ "$#" -ge 2 ] || die "set needs a path"
    file="$2"
    [ -f "$file" ] || die "$file is not a file"
    [ -r "$file" ] || die "$file is not readable"
    is_image "$file" || die "$file has no image extension among: $EXTS"
    mkdir -p "$DATA"
    tmp="$DATA/.wallpaper.tmp.$$"
    printf '%s\n' "$file" >"$tmp"
    mv "$tmp" "$POINTER"
    printf 'wallpaper: %s\n' "$file"
    ;;
  next)
    mapfile -t files < <(menu)
    [ "${#files[@]}" -gt 0 ] || die "no images in $MENU_DIR"
    at=-1
    for i in "${!files[@]}"; do
        [ "${files[$i]}" = "$chosen" ] && at=$i
    done
    "$0" set "${files[$(( (at + 1) % ${#files[@]} ))]}"
    ;;
  clear)
    rm -f "$POINTER"
    printf 'wallpaper: cleared, the gradient is back\n'
    ;;
  *)
    die "unknown subcommand '$1' (list | show | set | next | clear)"
    ;;
esac
