// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/launcher.ts + the D-050 ranking rule: a boolean
// fuzzy filter, then count desc / name byte-order asc. No fuzzy score is invented.
// File search lives in the daemon; `fileRows` only dedupes its reply.

export const LAUNCHER_SEARCH_DEBOUNCE_MS = 120

export function fuzzyMatch(query, text) {
  const q = query.toLowerCase()
  if (!q) return true
  const t = text.toLowerCase()
  let i = 0
  for (const ch of t) {
    if (ch === q[i]) i += 1
    if (i === q.length) return true
  }
  return false
}

export function rankApps(apps, query, counts) {
  const matched = []
  for (const a of apps) {
    if (!a || typeof a.name !== "string") continue
    if (!fuzzyMatch(query, a.name) && !fuzzyMatch(query, a.id)) continue
    matched.push({ id: a.id, name: a.name, icon: a.icon ?? "", count: counts.get(a.id) ?? 0 })
  }
  matched.sort((x, y) => {
    if (y.count !== x.count) return y.count - x.count
    return x.name < y.name ? -1 : x.name > y.name ? 1 : 0
  })
  return matched
}

/** Skip malformed hits, drop repeated paths, keep the daemon's capped order. */
export function fileRows(view) {
  if (!view || !Array.isArray(view.files)) return []
  const rows = []
  const seen = new Set()
  for (const hit of view.files) {
    if (!hit || typeof hit.path !== "string" || typeof hit.name !== "string") continue
    if (seen.has(hit.path)) continue
    seen.add(hit.path)
    rows.push({ name: hit.name, path: hit.path })
  }
  return rows
}

/** The one feedback line, chosen so a working app list is never buried. */
export function launcherFeedback(s) {
  const hasApps = s.apps.length > 0
  if (s.query === "") return hasApps ? "" : "no apps installed"
  if (s.status === "connecting") return hasApps ? "" : "connecting to core…"
  if (s.status === "unavailable" || s.fileStatus === "failed")
    return hasApps ? "file search unavailable — apps still rank" : "file search unavailable"
  if (s.fileStatus === "pending") return ""
  if (s.files.length > 0 || hasApps) return ""
  return "no matching apps or files"
}
