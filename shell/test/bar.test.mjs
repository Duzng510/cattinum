// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The bar presentations, pinned to the AGS oracle's thresholds: the strip floor,
// the middle truncation, battery buckets, volume/network icon names.

import test from "node:test"
import assert from "node:assert/strict"

import { formatPercent, formatTime, truncateMiddle } from "../lib/common.mjs"
import {
  ALWAYS_SHOWN_SLOTS,
  BATTERY_CRITICAL,
  BATTERY_LOW,
  TITLE_MAX,
  batteryPresentation,
  clockText,
  networkPresentation,
  samePills,
  signalIcons,
  titlePresentation,
  trayPresentation,
  volumePresentation,
  workspacePresentation,
} from "../lib/bar.mjs"

test("common formatting is total", () => {
  assert.equal(formatPercent(0.826), "83%")
  assert.equal(formatPercent(4), "100%")
  assert.equal(formatPercent(NaN), "—")
  assert.equal(formatTime(new Date(2026, 0, 2, 7, 4)), "07:04")
  assert.equal(clockText(new Date(2026, 0, 2, 23, 59)), "23:59")
})

test("truncateMiddle keeps both ends and counts the ellipsis", () => {
  assert.equal(truncateMiddle("short", 48), "short")
  const out = truncateMiddle("a".repeat(50), 10)
  assert.equal(out.length, 10)
  assert.ok(out.includes("…"))
  assert.equal(truncateMiddle("abcdef", 1), "a")
})

test("the strip always shows slot 1..4 plus occupied and focused", () => {
  const pills = workspacePresentation({
    workspaces: [
      { id: 1, name: "", clients: [{}] },
      { id: 7, name: "", clients: [{}] },
    ],
    focusedId: 7,
  })
  assert.deepEqual(
    pills.map(p => p.id),
    [1, 2, 3, 4, 7],
  )
  assert.equal(pills[0].active, false)
  assert.equal(pills.at(-1).active, true)
  assert.equal(pills.at(-1).occupied, true)
  assert.equal(pills[1].occupied, false)
  assert.equal(ALWAYS_SHOWN_SLOTS, 4)
})

test("special workspaces are hidden and named pills carry a tooltip", () => {
  const pills = workspacePresentation({
    workspaces: [
      { id: 2, name: "web", clients: [] },
      { id: 9, name: "special:scratch", clients: [{}] },
    ],
    focusedId: 2,
  })
  assert.ok(!pills.some(p => p.id === 9))
  assert.equal(pills.find(p => p.id === 2).label, "web")
  assert.equal(pills.find(p => p.id === 2).tooltip, "web")
  assert.equal(pills.find(p => p.id === 3).tooltip, "Workspace 3")
})

test("a title falls back to the class, then to nothing", () => {
  assert.deepEqual(titlePresentation({ title: "", "class": "" }), { visible: false, label: "", full: "" })
  assert.equal(titlePresentation({ title: "", "class": "kitty" }).label, "kitty")
  const long = titlePresentation({ title: "x".repeat(TITLE_MAX + 5), "class": "" })
  assert.equal(long.label.length, TITLE_MAX)
  assert.equal(long.full.length, TITLE_MAX + 5)
})

test("tray icons end in image-missing; attention is status 2", () => {
  assert.equal(trayPresentation([]).visible, false)
  const tray = trayPresentation([
    { id: "a", iconName: "discord", tooltipText: "D", status: 2 },
    { id: "b", iconName: "", tooltipText: "", status: 1 },
  ])
  assert.deepEqual(tray.entries[0].icons, ["discord", "image-missing"])
  assert.deepEqual(tray.entries[1].icons, ["image-missing"])
  assert.equal(tray.entries[0].attention, true)
  assert.equal(tray.entries[1].attention, false)
})

test("battery buckets, tones and charging icon swap", () => {
  assert.equal(batteryPresentation({ isPresent: false, level: 0.9, charging: false }).visible, false)

  const low = batteryPresentation({ isPresent: true, level: 0.15, charging: false })
  assert.equal(low.tone, "low")
  assert.equal(low.label, "15%")
  assert.deepEqual(low.icons, ["battery-low-symbolic", "battery-caution-symbolic", "battery-030-symbolic"])

  assert.equal(batteryPresentation({ isPresent: true, level: 0.04, charging: false }).tone, "critical")
  assert.equal(BATTERY_CRITICAL <= BATTERY_LOW, true)

  const charging = batteryPresentation({ isPresent: true, level: 0.9, charging: true })
  assert.equal(charging.tone, "charging")
  assert.equal(charging.icons[0], "battery-full-charging-symbolic")
  assert.ok(charging.icons.includes("battery-full-symbolic"))
})

test("volume clamps and swaps the muted icon", () => {
  assert.equal(volumePresentation({ percent: 0.5, muted: false }).icons[0], "audio-volume-medium-symbolic")
  assert.equal(volumePresentation({ percent: 0.9, muted: false }).icons[0], "audio-volume-high-symbolic")
  assert.equal(volumePresentation({ percent: 0.9, muted: true }).icons[0], "audio-volume-muted-symbolic")
  assert.equal(volumePresentation({ percent: 7, muted: false }).label, "100%")
})

test("network signal buckets and offline wording", () => {
  assert.equal(signalIcons(0)[0], "network-wireless-signal-none-symbolic")
  assert.equal(signalIcons(39)[0], "network-wireless-signal-weak-symbolic")
  assert.equal(signalIcons(64)[0], "network-wireless-signal-ok-symbolic")
  assert.equal(signalIcons(84)[0], "network-wireless-signal-good-symbolic")
  assert.equal(signalIcons(85)[0], "network-wireless-signal-excellent-symbolic")

  const off = networkPresentation({ connected: false, strength: 80, ssid: "" })
  assert.equal(off.tooltip, "offline")
  assert.equal(off.tone, "offline")
  assert.equal(networkPresentation({ connected: true, strength: 80, ssid: "home" }).tooltip, "home")
  const wired = networkPresentation({ connected: true, strength: 0, ssid: "", wired: true })
  assert.deepEqual(wired.icons, ["network-wired-symbolic"])
})

test("pills compare field-wise, not by key order", () => {
  const base = {
    id: 2,
    label: "2",
    active: false,
    occupied: true,
    tooltip: "Workspace 2",
  }
  const reordered = {
    tooltip: "Workspace 2",
    occupied: true,
    active: false,
    label: "2",
    id: 2,
  }
  assert.equal(samePills([base], [reordered]), true)
  assert.equal(samePills([base], [{ ...base, active: true }]), false)
  assert.equal(samePills([base], []), false)
  assert.equal(samePills(null, []), false)
})
