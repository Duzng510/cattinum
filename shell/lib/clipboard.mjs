// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/clipboard.ts. The panel is pull-only: every verb
// is an `action("clipboard", …)`; nothing here leases the feed, so no clipboard
// content can arrive as an unsolicited event (L7).

export const PREVIEW_MAX = 80
/** Refresh cadence while the panel is visibly open; the daemon answers from RAM. */
export const CLIPBOARD_REFRESH_MS = 1000

export function previewOf(text) {
  const multiline = /[\n\r]/.test(text)
  const folded = text.replace(/[\t\r\n]+/g, " ").replace(/ {2,}/g, " ").trim()
  if (folded.length <= PREVIEW_MAX) return { preview: folded, multiline }
  return { preview: `${folded.slice(0, PREVIEW_MAX - 1).replace(/\s+$/, "")}…`, multiline }
}

function toRow(item) {
  if (typeof item?.text !== "string" || typeof item.id !== "number") return null
  const { preview, multiline } = previewOf(item.text)
  return {
    id: item.id,
    pinned: !!item.pinned,
    preview,
    multiline,
    chars: item.text.length,
    lines: item.text.split(/\r\n|\r|\n/).length,
  }
}

/** Daemon order is already newest-first; one malformed item is skipped, not fatal. */
export function viewToRows(view) {
  if (!view || !Array.isArray(view.items)) return []
  const rows = []
  for (const item of view.items) {
    const row = toRow(item)
    if (row) rows.push(row)
  }
  return rows
}

export function rowMeta(row) {
  const lines = `${row.lines} ${row.lines === 1 ? "line" : "lines"}`
  return row.multiline ? `${row.chars} chars · ${lines} · multiline` : `${row.chars} chars · ${lines}`
}

export function feedbackText(feedback) {
  switch (feedback) {
    case "copied":
      return "copied"
    case "not-copied":
      return "not copied — clipboard van is off"
    case "copy-failed":
      return "copy failed"
    case "action-failed":
      return "action failed"
    default:
      return ""
  }
}

export function clipboardStateText(status) {
  switch (status) {
    case "connecting":
      return "connecting to core…"
    case "unavailable":
      return "clipboard unavailable"
    default:
      return ""
  }
}
