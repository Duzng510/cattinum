// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/quickactions.ts (T061). The AGS surface read four
// GObject properties every second; the QML panel reads the same four live bindings,
// so this module is the formatting and the two decisions the tiles make — which
// profile comes next, and how a tile shows on/off — kept pure for the tests.

export const PROFILE_ORDER = ["power-saver", "balanced", "performance"]

const PROFILE_LABELS = {
  "power-saver": "Power saver",
  balanced: "Balanced",
  performance: "Performance",
}

export const QA_REFRESH_MS = 1000

export function profileLabel(id) {
  return PROFILE_LABELS[id] ?? String(id)
}

/** Cycle in PROFILE_ORDER; an unknown current profile lands on the first. */
export function nextProfile(current) {
  const i = PROFILE_ORDER.indexOf(current)
  return PROFILE_ORDER[(i + 1) % PROFILE_ORDER.length]
}

export function stateWord(on) {
  return on ? "on" : "off"
}

/**
 * Four tiles in reading order. `src` is the live slice the QML layer reads:
 * `{ wifiEnabled, wifiHardware, btAvailable, btEnabled, profile }`.
 * DND has no Quickshell equivalent (NotificationServer carries no dont-disturb),
 * so it renders as an inert tile that says so rather than pretending a toggle.
 */
export function quickActionTiles(src) {
  const btOff = src.btAvailable === false
  return [
    {
      id: "wifi",
      label: "Wi-Fi",
      value: src.wifiEnabled ? "on" : "off",
      active: !!src.wifiEnabled,
      enabled: src.wifiHardware !== false,
      note: src.wifiHardware === false ? "no adapter" : "",
    },
    {
      id: "bluetooth",
      label: "Bluetooth",
      value: btOff ? "n/a" : src.btEnabled ? "on" : "off",
      active: !btOff && !!src.btEnabled,
      enabled: !btOff,
      note: btOff ? "no adapter" : "",
    },
    {
      id: "power",
      label: "Power profile",
      value: profileLabel(src.profile),
      active: src.profile === "performance",
      enabled: true,
      note: "",
    },
    {
      id: "dnd",
      label: "Do not disturb",
      value: "n/a",
      active: false,
      enabled: false,
      note: "unsupported by this notification server",
    },
  ]
}

export function tileTooltip(tile) {
  if (tile.id === "dnd") return `${tile.label} — ${tile.note}`
  if (!tile.enabled) return tile.note ? `${tile.label} — ${tile.note}` : `${tile.label} unavailable`
  if (tile.id === "power") return `Power profile: ${tile.value} — click to cycle`
  return `${tile.label}: ${tile.value} — click to toggle`
}
