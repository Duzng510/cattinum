// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/networkpanel.ts (D-043: list + toggle only, no
// connect and therefore no field that could hold a passphrase). Strength is
// validated at this boundary; unknown is null, never a fake 0%.

import { signalIcons } from "./bar.mjs"

export function normalizeStrength(strength) {
  return Number.isFinite(strength) && strength >= 0 && strength <= 100 ? strength : null
}

/** Strongest first, unknown last, ssid byte-order tie-break so scans do not flicker. */
export function networkRows(src) {
  if (!src.available || !src.enabled) return []
  return [...src.accessPoints]
    .sort(
      (a, b) =>
        (normalizeStrength(b.strength) ?? -1) - (normalizeStrength(a.strength) ?? -1) ||
        (a.ssid < b.ssid ? -1 : a.ssid > b.ssid ? 1 : 0),
    )
    .map(ap => {
      const strength = normalizeStrength(ap.strength)
      return {
        ssid: ap.ssid,
        strength,
        connected: ap.active ?? false,
        icons: signalIcons(strength ?? 0),
      }
    })
}

export function readNetwork(src) {
  return {
    available: src.available,
    enabled: src.enabled,
    scanning: src.scanning,
    rows: networkRows(src),
  }
}

export function networkState(snap) {
  if (!snap.available) return "unavailable"
  if (!snap.enabled) return "off"
  if (snap.rows.length > 0) return "list"
  return snap.scanning ? "scanning" : "empty"
}

export function networkStateText(state) {
  switch (state) {
    case "unavailable":
      return "No wireless device"
    case "off":
      return "Turn Wi-Fi on to see networks"
    case "scanning":
      return "Scanning for networks…"
    case "empty":
      return "No networks found"
    default:
      return ""
  }
}

export function radioLabel(snap) {
  return snap.enabled ? "Wi-Fi: on" : "Wi-Fi: off"
}

export function radioSensitive(snap) {
  return snap.available
}

export function radioTooltip(snap) {
  if (!snap.available) return "No wireless device detected"
  return snap.enabled ? "Turn Wi-Fi off" : "Turn Wi-Fi on"
}

export function strengthText(row) {
  if (row.connected) return "connected"
  return row.strength === null ? "unknown" : `${row.strength}%`
}

export function networkRowKey(row) {
  return `${row.ssid}:${row.strength}:${row.connected}`
}

/** Flip through the one setter, then report what the source says now. */
export function toggleWifi(src) {
  src.setEnabled(!src.enabled)
  return src.enabled
}
