// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of `ui/widget/common.ts`: the three text helpers every surface shares.
// Kept separate from `format.mjs` (which formats daemon sysinfo numbers) because
// these take a 0..1 fraction, not a percent.

export function formatTime(d, opts = {}) {
  const pad = n => String(n).padStart(2, "0")
  const base = `${pad(d.getHours())}:${pad(d.getMinutes())}`
  return opts.seconds ? `${base}:${pad(d.getSeconds())}` : base
}

/** `0..1` as shown in the bar; anything unparseable becomes an em dash. */
export function formatPercent(value) {
  if (typeof value !== "number" || Number.isNaN(value)) return "—"
  const clamped = Math.min(1, Math.max(0, value))
  return `${Math.round(clamped * 100)}%`
}

export function truncateMiddle(text, max) {
  if (text.length <= max) return text
  if (max <= 1) return text.slice(0, Math.max(0, max))
  const head = Math.ceil((max - 1) / 2)
  const tail = max - 1 - head
  return `${text.slice(0, head)}…${tail > 0 ? text.slice(text.length - tail) : ""}`
}
