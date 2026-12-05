// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/dock.ts. Pure: windows and the pinned
// list in, the ordered cells out. The rules the AGS surface had:
//   - one cell per running application (grouped by the app its WM_CLASS resolves to),
//     plus one per pinned app that is not running;
//   - pinned cells first, then running cells by the lowest window id — a rebuild
//     must not depend on event order;
//   - tooltips "… · pinned, not running" and "… · N windows";
//   - middle/right click closes, left focuses the most recently focused address.
// A window that matches no desktop entry still gets a cell (class-keyed) so it can
// be focused or closed; a pinned id with no desktop entry is dropped honestly (the
// AGS dock drew an icon-missing cell — the same shape, one cell, no name).

export const DOCK_NAME = "dock"

export function dockFile(dataHome, home) {
  const base = dataHome && dataHome.length > 0 ? dataHome : `${home}/.local/share`
  return `${base}/cattinum/dock`
}

/** First non-empty, non-comment line: a `.desktop` id, with or without the extension. */
export function parsePinned(contents) {
  for (const raw of String(contents ?? "").split("\n")) {
    const line = raw.trim()
    if (!line || line.startsWith("#")) continue
    return line
  }
  return ""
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
 * `windows`: `{ id, class, address }[]`, `pinned`: string[] of desktop ids,
 * `apps`: the desktop-entry table. `focusedAddress`: the compositor's focused
 * client address (optional).
 */
export function dockEntries(windows, pinned, apps, focusedAddress) {
  const byKey = new Map()

  const sorted = windows.slice().sort((a, b) => a.id - b.id)
  for (const w of sorted) {
    const app = appForClass(apps, w.class)
    const key = app ? `app:${app.id}` : `class:${String(w.class ?? "").toLowerCase()}`
    let entry = byKey.get(key)
    if (!entry) {
      entry = {
        key,
        appId: app ? app.id : "",
        name: app ? app.name : w.class || "Window",
        icon: app ? app.icon : "",
        pinned: false,
        addresses: [],
      }
      byKey.set(key, entry)
    }
    entry.addresses.push(w.address)
  }

  const pinnedKeys = new Set()
  for (const pid of pinned) {
    const app = appForId(apps, pid)
    const key = `pinned:${baseName(pid)}`
    if (pinnedKeys.has(key)) continue
    pinnedKeys.add(key)
    const running = app ? byKey.get(`app:${app.id}`) : undefined
    if (running) {
      // A pinned app that is running is one cell, not two.
      running.pinned = true
      continue
    }
    byKey.set(key, {
      key,
      appId: app ? app.id : baseName(pid),
      name: app ? app.name : baseName(pid),
      icon: app ? app.icon : "",
      pinned: true,
      missing: !app,
      addresses: [],
    })
  }

  const all = [...byKey.values()]
  const firstPinned = all.filter(e => e.pinned).sort((a, b) => a.key.localeCompare(b.key))
  const firstRunning = all.filter(e => !e.pinned)

  return firstPinned.concat(firstRunning).map(e => {
    const focused = !!focusedAddress && e.addresses.indexOf(focusedAddress) >= 0
    return {
      key: e.key,
      appId: e.appId,
      name: e.name,
      icon: e.missing ? "" : e.icon,
      pinned: e.pinned,
      running: e.addresses.length > 0,
      focused,
      addresses: e.addresses.slice(),
    }
  })
}

export function dockTooltip(entry) {
  if (!entry.running) return `${entry.name} · pinned, not running`
  const n = entry.addresses.length
  return `${entry.name} · ${n} window${n === 1 ? "" : "s"}`
}

/** Left click targets the most recently focused window of the cell (its last address). */
export function focusAddress(entry) {
  return entry.addresses.length > 0 ? entry.addresses[entry.addresses.length - 1] : ""
}

/** Cells different keys; a tooltip changing alone must not force a rebuild. */
export function dockSignature(entries) {
  return entries
    .map(e => `${e.key}|${e.name}|${e.running}|${e.focused}|${e.icon}|${e.addresses.join(",")}`)
    .join("\n")
}
