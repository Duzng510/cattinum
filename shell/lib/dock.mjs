// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/dock.ts. Pure: windows, the pinned ids, the
// desktop-entry table and the focus history in, the ordered cells out. Nothing
// here touches a Quickshell object — Dock.qml folds each compositor signal into
// ordinary data (a focus MRU, workspace ids) and hands it over, so the grouping,
// recency and workspace rules are provable without a compositor.
//
// Rules:
//   - one cell per running application (grouped by the app its WM_CLASS resolves
//     to), plus one per pinned app that is not running; a window that matches no
//     desktop entry still gets a cell (class-keyed) so it can be focused or closed;
//   - pinned cells come first, in the pointer file's first-seen order (the order
//     `tools/dock.sh list` prints), then running cells by the lowest discovery id,
//     so a rebuild never depends on the compositor's event order;
//   - focus recency is data, not a Qt binding: nextFocusOrder folds each focus
//     transition into a bounded MRU list and the cell points at the window the
//     user touched last (currentAddress / focusAddress), falling back to the last
//     discovered address when no history is available;
//   - every cell carries its window count and the set of workspace ids its windows
//     occupy (Hyprland ids, which may be negative for special workspaces), so the
//     surface renders a badge and workspace dots without re-grouping;
//   - left click focuses that current window, middle/right click closes it.
// A pinned id with no desktop entry is drawn honestly (one letter-tile, no icon).

export const DOCK_NAME = "dock"

export function dockFile(dataHome, home) {
  const base = dataHome && dataHome.length > 0 ? dataHome : `${home}/.local/share`
  return `${base}/cattinum/dock`
}

/**
 * The pinned ids in the order the dock paints them: every non-empty, non-comment
 * line of the pointer file, trimmed. The file is exactly what `tools/dock.sh`
 * writes — one `.desktop` id per line, with or without the extension — so the
 * parser and the CLI agree on a list. Callers must not iterate a single id as if
 * it were the whole collection: the old contract returned the first line as a
 * string and `dockEntries` looped over its characters.
 *
 * Blank lines and `#` comments are skipped, duplicates are tolerated (they
 * collapse to one cell in `dockEntries`, de-duped on the base key), and an id with
 * no desktop entry is kept (the surface falls back to a letter tile) because the
 * pinned choice is the user's, not a validation gate.
 */
export function parsePinned(contents) {
  const out = []
  for (const raw of String(contents ?? "").split("\n")) {
    const line = raw.trim()
    if (!line || line.startsWith("#")) continue
    out.push(line)
  }
  return out
}

function baseName(id) {
  const s = String(id).toLowerCase()
  return s.endsWith(".desktop") ? s.slice(0, -".desktop".length) : s
}

/** `apps`: `{ id, name, icon, startupClass }[]`; returns the matching app or null. */
function appForId(apps, id) {
  const want = baseName(id)
  if (!want) return null
  return apps.find(a => baseName(a.id) === want) ?? null
}

/** The desktop entry a WM_CLASS resolves to, or null: the same match the dock cell and the overview card share. */
export function appForClass(apps, wmClass) {
  const want = String(wmClass ?? "").toLowerCase().trim()
  if (!want) return null
  return apps.find(a => a.startupClass && a.startupClass.toLowerCase() === want) ?? null
}

/**
 * Fold one focus transition into the most-recently-focused list of window
 * addresses (front = most recent). This is the history the cell uses to pick a
 * window to focus or close.
 *
 *   - `prev`:   the previous MRU list (any order of stale entries is fine);
 *   - `focused`: the address that just gained focus, or ""/undefined for none;
 *   - `live`:   every address the compositor currently reports (array or Set).
 *
 * Addresses no longer live are dropped, so the list stays bounded by the number of
 * open windows and never grows without limit or points at a destroyed window. A
 * focus event for an address that is not live is ignored, so history only ever
 * holds valid windows. Refocusing moves an address to the front without duplicating
 * it; a focus event equal to the current front leaves the list byte-for-byte the
 * same so a no-op poll does not churn the model.
 */
export function nextFocusOrder(prev, focused, live) {
  const liveSet = live instanceof Set ? live : new Set(live ?? [])
  const kept = (prev ?? []).filter(a => liveSet.has(a))
  if (focused && liveSet.has(focused)) {
    if (kept.length > 0 && kept[0] === focused) return kept
    return [focused, ...kept.filter(a => a !== focused)]
  }
  return kept
}

/**
 * The window a click on a cell should act on: the member the user focused most
 * recently (lowest rank in the MRU), falling back to the last discovered address
 * when none of them is in the history. The fallback keeps behaviour deterministic
 * when the focus model is unavailable and matches the pre-history dock.
 */
function currentAddress(addresses, rank) {
  if (!addresses || addresses.length === 0) return ""
  let best = null
  let bestRank = Infinity
  for (const a of addresses) {
    const r = rank.get(a)
    if (r !== undefined && r < bestRank) {
      best = a
      bestRank = r
    }
  }
  return best ?? addresses[addresses.length - 1]
}

/**
 * Build the ordered dock cells.
 *
 * `windows`: `{ id, class, address, workspaceId }[]` — `id` is a stable discovery
 *   sequence the surface assigns (lowest = first seen), `workspaceId` may be null
 *   when the compositor has not reported a workspace yet;
 * `pinned`:  string[] of desktop ids, in the order the pointer file lists them;
 * `apps`:    the desktop-entry table;
 * `opts`:    `{ focused, focusOrder, activeWorkspaceId }` — the compositor's focused
 *   address, the MRU from nextFocusOrder, and the focused workspace id. Any field
 *   may be absent; the cells stay deterministic without it. A workspace id is kept
 *   as the compositor reports it, so a special workspace (negative id) renders
 *   rather than being mistaken for "no workspace".
 */
export function dockEntries(windows, pinned, apps, opts = {}) {
  const focused = opts.focused ? String(opts.focused) : ""
  const focusOrder = opts.focusOrder ?? []
  const activeWorkspaceId = opts.activeWorkspaceId ?? null
  const rank = new Map(focusOrder.map((a, i) => [a, i]))

  // Only a record with a real address can ever be focused or closed, so a
  // malformed row (no object, no address) is dropped rather than corrupting a cell;
  // a duplicate row for the same address is counted once.
  const list = (windows ?? []).filter(w => w && typeof w === "object" && w.address)
  const byKey = new Map()
  const cells = []
  for (const w of list.slice().sort((a, b) => (Number(a.id) || 0) - (Number(b.id) || 0))) {
    const app = appForClass(apps, w.class)
    const key = app ? `app:${app.id}` : `class:${String(w.class ?? "").toLowerCase()}`
    let cell = byKey.get(key)
    if (!cell) {
      cell = {
        key,
        appId: app ? app.id : "",
        name: app ? app.name : w.class || "Window",
        icon: app ? app.icon : "",
        pinned: false,
        addresses: [],
        ws: new Set(),
      }
      byKey.set(key, cell)
      cells.push(cell)
    }
    if (!cell.addresses.includes(w.address)) {
      cell.addresses.push(w.address)
      if (w.workspaceId !== null && w.workspaceId !== undefined && w.workspaceId !== "") {
        cell.ws.add(w.workspaceId)
      }
    }
  }

  // Pinned cells first, in the file's order; a pinned app that is running is the
  // one existing cell (marked pinned), not a duplicate. De-duped on the base key.
  const pinnedCells = []
  const runningUnpinned = []
  const seenPin = new Set()
  for (const pid of pinned ?? []) {
    const app = appForId(apps, pid)
    const runKey = app ? `app:${app.id}` : null
    const pinKey = `pinned:${baseName(pid)}`
    const dedupe = runKey ?? pinKey
    if (seenPin.has(dedupe)) continue
    seenPin.add(dedupe)
    if (runKey && byKey.has(runKey)) {
      const cell = byKey.get(runKey)
      cell.pinned = true
      pinnedCells.push(cell)
      continue
    }
    pinnedCells.push({
      key: pinKey,
      appId: app ? app.id : baseName(pid),
      name: app ? app.name : baseName(pid),
      icon: app ? app.icon : "",
      pinned: true,
      missing: !app,
      addresses: [],
      ws: new Set(),
    })
  }
  for (const cell of cells) if (!cell.pinned) runningUnpinned.push(cell)

  return pinnedCells.concat(runningUnpinned).map(e => ({
    key: e.key,
    appId: e.appId,
    name: e.name,
    icon: e.missing ? "" : e.icon,
    pinned: e.pinned,
    running: e.addresses.length > 0,
    focused: !!focused && e.addresses.indexOf(focused) >= 0,
    windowCount: e.addresses.length,
    addresses: e.addresses.slice(),
    current: currentAddress(e.addresses, rank),
    workspaces: [...e.ws].sort((a, b) => a - b),
    activeWorkspaceId,
  }))
}

/** A short, honest workspace context line for a cell, or "" when there is none. */
export function workspaceLabel(entry) {
  const ws = entry.workspaces ?? []
  if (ws.length === 0) return ""
  return `on ${ws.join(", ")}`
}

export function dockTooltip(entry) {
  if (!entry.running) return `${entry.name} · pinned, not running`
  const n = entry.windowCount ?? entry.addresses?.length ?? 0
  const ws = workspaceLabel(entry)
  const base = `${entry.name} · ${n} window${n === 1 ? "" : "s"}`
  return ws ? `${base} · ${ws}` : base
}

/** Left click targets the cell's most recently focused window (its current address). */
export function focusAddress(entry) {
  if (!entry) return ""
  if (entry.current) return entry.current
  return entry.addresses && entry.addresses.length > 0 ? entry.addresses[entry.addresses.length - 1] : ""
}

/**
 * Field-wise signature covering everything the surface paints: the cell identity,
 * its running/focused/icon state, the window addresses, the focus target, the
 * count and the workspace context. A tooltip that is not backed by a rendered
 * field must not force a rebuild, so it is deliberately left out (L11: a refresh
 * compares the published state, never a serialisation of it).
 */
export function dockSignature(entries) {
  return (entries ?? [])
    .map(e =>
      `${e.key}|${e.name}|${e.running}|${e.focused}|${e.icon}|` +
      `${(e.addresses ?? []).join(",")}|${e.current ?? ""}|${e.windowCount ?? (e.addresses ?? []).length}|` +
      `${(e.workspaces ?? []).join(",")}|${e.activeWorkspaceId ?? ""}`,
    )
    .join("\n")
}
