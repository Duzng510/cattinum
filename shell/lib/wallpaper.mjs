// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/lib/wallpaper.ts + ui/widget/presentation/wallpaper.ts (T072/T073).
// Resolution order, highest first: CATTINUM_WALLPAPER, then the first usable line
// of the pointer file, then the AGS diagonal gradient as the honest fallback (a
// fresh install has no pointer and must still paint a themed desktop). `readable`
// is injected so the tests grade the chain without touching the disk.

export const POINTER_NAME = "wallpaper"

export function wallpaperFile(dataHome, home) {
  const base = dataHome && dataHome.length > 0 ? dataHome : `${home}/.local/share`
  return `${base}/cattinum/wallpaper`
}

/** First non-empty, non-comment line of the pointer, or "" for none. */
export function firstLine(contents) {
  for (const raw of String(contents ?? "").split("\n")) {
    const line = raw.trim()
    if (!line || line.startsWith("#")) continue
    return line
  }
  return ""
}

/**
 * The chosen image, or a gradient fallback with the reason. `readable(path)` asks
 * the OS whether that absolute path can be opened.
 */
export function resolveWallpaper(opts) {
  const envPath = String(opts.envPath ?? "").trim()
  const pointerPath = firstLine(opts.pointer)
  const readable = opts.readable ?? (() => true)

  if (envPath) {
    return readable(envPath)
      ? { kind: "image", path: envPath }
      : { kind: "gradient", reason: `CATTINUM_WALLPAPER=${envPath} cannot be read` }
  }
  if (pointerPath) {
    return readable(pointerPath)
      ? { kind: "image", path: pointerPath }
      : { kind: "gradient", reason: `${pointerPath} cannot be read` }
  }
  return { kind: "gradient", reason: "no wallpaper chosen" }
}

/** The reason the QML layer shows if a path resolved but the Image then failed to load. */
export function loadFailure(path) {
  return { kind: "gradient", reason: `${path} could not be loaded` }
}
