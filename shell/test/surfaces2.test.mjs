// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The five B2 surfaces' data layers: the compositor door (Lua dispatch strings),
// syspanel formatting and charts, quickaction tiles, dock grouping/order and the
// wallpaper/runner fallback chains.

import test from "node:test"
import assert from "node:assert/strict"

import {
  SAFE_CMD,
  escapeLuaString,
  execRequest,
  windowCloseRequest,
  windowFocusRequest,
  workspaceRequest,
} from "../lib/dispatch.mjs"
import {
  NA,
  chartPoints,
  cpuSeries,
  fmtGiB,
  fmtMiB,
  fmtPct,
  fmtRate,
  fmtTemp,
  memPct,
  memSeries,
  parseSample,
  sysStatusTooltip,
  trim,
} from "../lib/syspanel.mjs"
import { PROFILE_ORDER, nextProfile, quickActionTiles, tileTooltip } from "../lib/quickactions.mjs"
import {
  dockEntries,
  dockFile,
  dockSignature,
  dockTooltip,
  focusAddress,
  parsePinned,
} from "../lib/dock.mjs"
import { firstLine, loadFailure, resolveWallpaper, wallpaperFile } from "../lib/wallpaper.mjs"
import { CONTROL, PROMPT, commandName, resolve, statusText, suggestFor } from "../lib/runner.mjs"

// ── dispatch ────────────────────────────────────────────────────────────────

test("workspace requests use the Lua form Hyprland 0.57 evaluates", () => {
  assert.equal(workspaceRequest(2), "hl.dsp.focus({ workspace = 2 })")
  assert.equal(workspaceRequest("7"), "hl.dsp.focus({ workspace = 7 })")
  assert.equal(workspaceRequest("special:web"), null)
  assert.equal(workspaceRequest("-1"), null)
})

test("window requests validate the address before quoting it", () => {
  assert.equal(windowFocusRequest("0x55aa"), 'hl.dsp.focus({ window = "address:0x55aa" })')
  assert.equal(windowFocusRequest("55AA"), 'hl.dsp.focus({ window = "address:0x55AA" })')
  assert.equal(windowFocusRequest(undefined), null)
  assert.equal(windowFocusRequest("0xzz"), null)
  assert.equal(windowCloseRequest("0x1"), 'hl.dsp.window.close({ window = "address:0x1" })')
})

test("exec requests refuse control sequences and escape quotes", () => {
  assert.equal(execRequest(""), null)
  assert.equal(execRequest(" kitty"), null)
  assert.equal(execRequest("kitty; rm -rf /"), null)
  assert.equal(execRequest("kitty | cat"), null)
  assert.equal(execRequest("$(touch /tmp/x)"), null)
  assert.equal(execRequest("kitty -e vim"), 'hl.dsp.exec_cmd("kitty -e vim")')
  assert.equal(execRequest('notify-send "hi"'), 'hl.dsp.exec_cmd("notify-send \\"hi\\"")')
  assert.equal(escapeLuaString('a\\b"c'), 'a\\\\b\\"c')
  assert.ok(SAFE_CMD.test("grim -g '0,0 10x10'"))
})

// ── syspanel ────────────────────────────────────────────────────────────────

const sample = {
  cpu_pct: 42.5,
  mem_used_mib: 2048,
  mem_total_mib: 8192,
  temp_c: 51.25,
  disk_total_gib: 500,
  disk_free_gib: 125.5,
  disk_used_pct: 74.9,
  net_down_bps: 1_572_864,
  net_up_bps: 20,
}

test("sysinfo samples keep nulls honest and reject the wrong shape", () => {
  const s = parseSample(sample)
  assert.equal(s.cpuPct, 42.5)
  assert.equal(s.netDownBps, 1_572_864)
  assert.equal(parseSample({ cpu_pct: null }).cpuPct, null)
  assert.equal(parseSample({ cpu_pct: "42" }).cpuPct, null)
  assert.equal(parseSample({}), null)
  assert.equal(parseSample(null), null)
  assert.equal(parseSample([1, 2]), null)
})

test("history is bounded and memory percent needs a positive total", () => {
  assert.deepEqual(trim([1, 2, 3, 4], 3), [2, 3, 4])
  assert.deepEqual(trim([1], 0), [])
  assert.equal(memPct(parseSample(sample)), 25)
  assert.equal(memPct(parseSample({ mem_used_mib: 1, mem_total_mib: 0 })), null)
  assert.deepEqual(cpuSeries([parseSample(sample)]), [42.5])
  assert.deepEqual(memSeries([parseSample(sample)]), [25])
})

test("chart points map 0..100 onto height and skip nulls", () => {
  const pts = chartPoints([50, null, 100], 4, 40, 40)
  assert.deepEqual(pts, [
    { x: 0, y: 20 },
    { x: 10, y: null },
    { x: 20, y: 0 },
  ])
})

test("formatters print NA, never a zero, for a missing reading", () => {
  assert.equal(fmtPct(null), NA)
  assert.equal(fmtPct(50), "50.0%")
  assert.equal(fmtPct(150), "100.0%")
  assert.equal(fmtMiB(null), NA)
  assert.equal(fmtMiB(2048.4), "2048 MiB")
  assert.equal(fmtGiB(12.34), "12.3 GiB")
  assert.equal(fmtTemp(51.25), "51.3°C")
  assert.equal(fmtRate(null), NA)
  assert.equal(fmtRate(20), "20 B/s")
  assert.equal(fmtRate(1536), "1.5 KB/s")
  assert.equal(fmtRate(1_572_864), "1.5 MB/s")
  assert.match(sysStatusTooltip(false), /Idle/)
  assert.match(sysStatusTooltip(true), /Live/)
})

// ── quickactions ────────────────────────────────────────────────────────────

test("power profiles cycle in the AGS order", () => {
  assert.deepEqual(PROFILE_ORDER, ["power-saver", "balanced", "performance"])
  assert.equal(nextProfile("power-saver"), "balanced")
  assert.equal(nextProfile("performance"), "power-saver")
  assert.equal(nextProfile("unknown"), "power-saver")
})

test("quickaction tiles read live toggles and mark DND unsupported", () => {
  const tiles = quickActionTiles({
    wifiEnabled: true,
    wifiHardware: true,
    btAvailable: false,
    btEnabled: false,
    profile: "performance",
  })
  assert.equal(tiles.length, 4)
  assert.equal(tiles[0].value, "on")
  assert.equal(tiles[1].value, "n/a")
  assert.equal(tiles[1].enabled, false)
  assert.equal(tiles[2].value, "Performance")
  assert.equal(tiles[2].active, true)
  assert.equal(tiles[3].id, "dnd")
  assert.equal(tiles[3].enabled, false)
  assert.match(tileTooltip(tiles[3]), /unsupported/)
  assert.match(tileTooltip(tiles[0]), /click to toggle/)
})

// ── dock ────────────────────────────────────────────────────────────────────

test("pointer and pinned files live under XDG data home", () => {
  assert.equal(dockFile("/data", "/home/u"), "/data/cattinum/dock")
  assert.equal(dockFile("", "/home/u"), "/home/u/.local/share/cattinum/dock")
  assert.equal(parsePinned("\n# comment\n firefox.desktop \nkitty\n"), "firefox.desktop")
  assert.equal(parsePinned(""), "")
})

test("dock groups windows by app, pinned first, running by window id", () => {
  const windows = [
    { id: 2, class: "Firefox", address: "0x2" },
    { id: 1, class: "Firefox", address: "0x1" },
    { id: 3, class: "XTerm", address: "0x3" },
  ]
  const apps = [
    { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "Firefox" },
    { id: "dolphin", name: "Dolphin", icon: "dolphin", startupClass: "dolphin" },
  ]
  const entries = dockEntries(windows, ["firefox", "dolphin"], apps, "0x2")
  assert.equal(entries.length, 3)
  assert.equal(entries[0].key, "app:firefox")
  assert.equal(entries[0].pinned, true)
  assert.deepEqual(entries[0].addresses, ["0x1", "0x2"])
  assert.equal(entries[0].focused, true)
  assert.equal(dockTooltip(entries[0]), "Firefox · 2 windows")
  assert.equal(entries[1].key, "pinned:dolphin")
  assert.equal(entries[1].running, false)
  assert.equal(dockTooltip(entries[1]), "Dolphin · pinned, not running")
  assert.equal(entries[2].key, "class:xterm")
  assert.equal(entries[2].focused, false)
  assert.equal(focusAddress(entries[0]), "0x2")
})

test("a window matching no desktop entry still gets a class-keyed cell", () => {
  const entries = dockEntries([{ id: 9, class: "weird", address: "0x9" }], [], [], undefined)
  assert.equal(entries.length, 1)
  assert.equal(entries[0].key, "class:weird")
  assert.equal(entries[0].name, "weird")
  assert.equal(dockTooltip(entries[0]), "weird · 1 window")
})

test("dock signature changes on focus but not on a tooltip alone", () => {
  const base = [
    { key: "a", name: "A", pinned: false, running: true, focused: false, icon: "", addresses: ["0x1"] },
  ]
  const focused = [{ ...base[0], focused: true }]
  assert.equal(dockSignature(base), dockSignature(base.map(e => ({ ...e }))))
  assert.notEqual(dockSignature(base), dockSignature(focused))
})

// ── wallpaper ───────────────────────────────────────────────────────────────

test("wallpaper resolves env, then pointer, then the themed gradient", () => {
  assert.equal(wallpaperFile("", "/home/u"), "/home/u/.local/share/cattinum/wallpaper")
  assert.equal(firstLine("\n# x\n/pics/a.png\n/pics/b.png\n"), "/pics/a.png")

  assert.deepEqual(
    resolveWallpaper({ envPath: "/e.png", pointer: "/p.png", readable: () => true }),
    { kind: "image", path: "/e.png" },
  )
  assert.deepEqual(
    resolveWallpaper({ envPath: "", pointer: "/p.png\n", readable: p => p === "/p.png" }),
    { kind: "image", path: "/p.png" },
  )
  const missing = resolveWallpaper({ envPath: "", pointer: "/gone.png", readable: () => false })
  assert.equal(missing.kind, "gradient")
  assert.match(missing.reason, /gone\.png cannot be read/)
  assert.equal(resolveWallpaper({ envPath: "", pointer: "", readable: () => false }).reason, "no wallpaper chosen")
  assert.match(loadFailure("/x.png").reason, /could not be loaded/)
})

// ── runner ──────────────────────────────────────────────────────────────────

test("runner refuses metacharacters before consulting the allowlist", () => {
  assert.ok(CONTROL.test("firefox; rm -rf /"))
  assert.ok(CONTROL.test("kitty $(whoami)"))
  assert.equal(commandName("  Firefox --new-tab "), "firefox")
  assert.deepEqual(resolve(""), { kind: "empty" })
  assert.equal(resolve("rm -rf /").kind, "blocked")
  assert.match(resolve("firefox; rm").reason, /control/)
  assert.deepEqual(resolve("firefox --new-tab"), { kind: "run", command: "firefox --new-tab" })
  assert.equal(resolve("Firefox").kind, "run")
})

test("suggest list prefixes the allowlist and status text names the outcome", () => {
  assert.deepEqual(suggestFor("fi", () => true), [{ name: "firefox", available: true }])
  assert.equal(suggestFor("").length, 4)
  assert.equal(statusText(resolve(""), true), PROMPT)
  assert.equal(statusText(resolve("rm"), true), "blocked: not in the allowlist")
  assert.equal(statusText(resolve("kitty"), true), "sent to compositor: kitty")
  assert.equal(statusText(resolve("kitty"), false), "dispatch failed: kitty")
})
