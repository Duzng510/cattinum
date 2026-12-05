// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/screenshot.ts (D-052). The refusal matters more
// than the string: the QML adapter runs grim through a Process argv (no shell), and
// this module still refuses a rect or path that is not exactly what we build.

export const SELECT_DIM_ALPHA = 0.55
export const READOUT_GAP_PX = 6

function pixels(value) {
  return typeof value === "number" && Number.isInteger(value) && value >= 0
}

export function validRect(rect) {
  if (!rect) return false
  return pixels(rect.x) && pixels(rect.y) && pixels(rect.w) && pixels(rect.h) && rect.w > 0 && rect.h > 0
}

/** Two pointer positions → top-left-origin whole-pixel rect, either drag direction. */
export function selectionFromDrag(from, to) {
  const ax = Math.floor(from.x)
  const ay = Math.floor(from.y)
  const bx = Math.floor(to.x)
  const by = Math.floor(to.y)
  return {
    x: Math.min(ax, bx),
    y: Math.min(ay, by),
    w: Math.abs(bx - ax),
    h: Math.abs(by - ay),
  }
}

/** Absolute and shell-inert: a path needing quoting is by definition not ours. */
export const SAFE_PATH = /^\/[A-Za-z0-9._/-]*$/

export function grimCommand(rect, outPath) {
  if (!validRect(rect)) return null
  if (typeof outPath !== "string" || !SAFE_PATH.test(outPath)) return null
  return `grim -g "${rect.x},${rect.y} ${rect.w}x${rect.h}" "${outPath}"`
}

/** The argv form of the same validated command, for Quickshell.Io.Process. */
export function grimArgs(rect, outPath) {
  if (!validRect(rect)) return null
  if (typeof outPath !== "string" || !SAFE_PATH.test(outPath)) return null
  return ["grim", "-g", `${rect.x},${rect.y} ${rect.w}x${rect.h}`, outPath]
}

export function screenshotsDir(env) {
  const data = env.XDG_DATA_HOME || (env.HOME ? `${env.HOME}/.local/share` : "")
  return data ? `${data}/cattinum/screenshots` : ""
}

export function stampOf(d) {
  const pad = n => String(n).padStart(2, "0")
  return (
    `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}` +
    `-${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`
  )
}

const STAMP = /^[0-9]{8}-[0-9]{6}$/

export function shotName(stamp) {
  return STAMP.test(stamp) ? `cattinum-${stamp}.png` : null
}

export function shotPath(env, stamp) {
  const dir = screenshotsDir(env)
  const name = shotName(stamp)
  return dir && name ? `${dir}/${name}` : null
}

/** Strict: each token must be a run of digits (`+5` and `1e3` are refused). */
export function parseRectArg(tokens) {
  if (tokens.length !== 4) return null
  if (!tokens.every(t => /^[0-9]+$/.test(t))) return null
  const [x, y, w, h] = tokens.map(Number)
  const rect = { x, y, w, h }
  return validRect(rect) ? rect : null
}
