// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The bar cells as pure data: a direct port of ui/widget/presentation/
// {workspaces,title,tray,battery,volume,network,clock}.ts. Thresholds and icon
// candidate lists are copied from the AGS oracle, not re-derived, so the QML bar
// and the old bar cannot drift.

import { formatPercent, formatTime, truncateMiddle } from "./common.mjs"

export const ALWAYS_SHOWN_SLOTS = 4
export const TITLE_MAX = 48
/** Tray item status codes (SNI): PASSIVE = 0, ACTIVE = 1, NEEDS_ATTENTION = 2. */
export const STATUS_NEEDS_ATTENTION = 2
export const BATTERY_LOW = 0.2
export const BATTERY_CRITICAL = 0.05

/** The scratch special workspace is not a slot: the bar strip and the overview both hide it. */
export function isSpecialWorkspace(workspace) {
  return (workspace.name ?? "").startsWith("special:")
}

/**
 * Pills for ids 1..slots plus every occupied workspace plus the focused one. A
 * fixed floor keeps closing the last window on a workspace from renumbering the
 * strip.
 */
export function workspacePresentation({ workspaces, focusedId, slots = ALWAYS_SHOWN_SLOTS }) {
  const real = workspaces.filter(w => !isSpecialWorkspace(w))
  const byId = new Map(real.map(w => [w.id, w]))

  const ids = new Set()
  for (let id = 1; id <= slots; id++) ids.add(id)
  for (const w of real) {
    if ((w.clients?.length ?? 0) > 0) ids.add(w.id)
  }
  ids.add(focusedId)

  return [...ids]
    .sort((a, b) => a - b)
    .map(id => {
      const w = byId.get(id)
      const name = w?.name || ""
      return {
        id,
        label: truncateMiddle(name || String(id), TITLE_MAX),
        active: id === focusedId,
        occupied: (w?.clients?.length ?? 0) > 0,
        tooltip: name ? name : `Workspace ${id}`,
      }
    })
}

/**
 * Field-wise pill comparison for the bar's poll. Serialising both sides would
 * work only by accident — key order is not data — so the refresh reads the
 * fields the pills actually carry (L11').
 */
export function samePills(a, b) {
  if (!a || !b || a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) {
    const x = a[i]
    const y = b[i]
    if (
      x.id !== y.id ||
      x.label !== y.label ||
      x.active !== y.active ||
      x.occupied !== y.occupied ||
      x.tooltip !== y.tooltip
    ) {
      return false
    }
  }
  return true
}

/** A window title: verbatim tail kept (it names the thing), no window = empty cell. */export function titlePresentation(input) {
  const title = input.title ?? ""
  const className = input["class"] ?? ""
  const max = input.max ?? TITLE_MAX
  const text = title || className
  if (!text) return { visible: false, label: "", full: "" }
  return { visible: true, label: truncateMiddle(text, max), full: text }
}

/** Each tray item's icon candidates end in `image-missing`, never a broken box. */
export function trayPresentation(items) {
  if (items.length === 0) return { visible: false, entries: [] }
  return {
    visible: true,
    entries: items.map(item => ({
      id: item.id,
      icons: item.iconName ? [item.iconName, "image-missing"] : ["image-missing"],
      tooltip: item.tooltipText ?? "",
      attention: item.status === STATUS_NEEDS_ATTENTION,
    })),
  }
}

const BUCKETS = {
  full: ["battery-full-symbolic", "battery-100-symbolic", "battery-good-symbolic"],
  good: ["battery-good-symbolic", "battery-060-symbolic", "battery-full-symbolic"],
  low: ["battery-low-symbolic", "battery-caution-symbolic", "battery-030-symbolic"],
  empty: ["battery-empty-symbolic", "battery-000-symbolic", "battery-caution-symbolic"],
}

function bucketOf(level) {
  if (level >= 0.8) return "full"
  if (level >= 0.4) return "good"
  if (level >= 0.1) return "low"
  return "empty"
}

function batteryIcons(level, charging) {
  const plain = BUCKETS[bucketOf(level)]
  if (!charging) return plain
  return [...plain.map(name => name.replace("-symbolic", "-charging-symbolic")), ...plain]
}

export function batteryPresentation({ isPresent, level, charging }) {
  if (!isPresent) return { visible: false, label: "", icons: [], tone: "absent" }
  const tone = charging
    ? "charging"
    : level < BATTERY_CRITICAL
      ? "critical"
      : level < BATTERY_LOW
        ? "low"
        : "normal"
  return { visible: true, label: formatPercent(level), icons: batteryIcons(level, charging), tone }
}

function volumeIcons(percent) {
  if (percent <= 0) return ["audio-volume-muted-symbolic"]
  if (percent < 0.34) return ["audio-volume-low-symbolic"]
  if (percent < 0.67) return ["audio-volume-medium-symbolic"]
  return ["audio-volume-high-symbolic"]
}

export function volumePresentation({ percent, muted }) {
  const p = Math.min(1, Math.max(0, Number(percent) || 0))
  return {
    visible: true,
    label: formatPercent(p),
    icons: muted ? ["audio-volume-muted-symbolic"] : volumeIcons(p),
    tone: muted ? "muted" : "normal",
  }
}

/** Signal buckets shared by the bar cell and the network panel (one source). */
export function signalIcons(strength) {
  if (strength <= 0) return ["network-wireless-signal-none-symbolic"]
  if (strength < 40) return ["network-wireless-signal-weak-symbolic"]
  if (strength < 65) return ["network-wireless-signal-ok-symbolic"]
  if (strength < 85) return ["network-wireless-signal-good-symbolic"]
  return ["network-wireless-signal-excellent-symbolic"]
}

export function networkPresentation({ connected, strength, ssid, wired = false }) {
  if (!connected) {
    return {
      visible: true,
      label: "",
      tooltip: "offline",
      icons: ["network-wireless-offline-symbolic", "network-wireless-signal-none-symbolic"],
      tone: "offline",
    }
  }
  return {
    visible: true,
    label: "",
    tooltip: wired ? "wired" : ssid || "online",
    icons: wired ? ["network-wired-symbolic"] : signalIcons(strength),
    tone: "online",
  }
}

export function clockText(now) {
  return formatTime(now)
}
