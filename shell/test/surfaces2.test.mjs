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
  nextFocusOrder,
  parsePinned,
  workspaceLabel,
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

const dockApps = [
  { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "Firefox" },
  { id: "dolphin", name: "Dolphin", icon: "dolphin", startupClass: "dolphin" },
]

test("pointer file lives under XDG data home", () => {
  assert.equal(dockFile("/data", "/home/u"), "/data/cattinum/dock")
  assert.equal(dockFile("", "/home/u"), "/home/u/.local/share/cattinum/dock")
})

// ── pin model (A1) ───────────────────────────────────────────────────────────

test("parsePinned returns the whole id list, not a single line to be read as characters", () => {
  // The persisted file is one id per line (what tools/dock.sh writes); the parser
  // and dockEntries must agree it is a list.
  assert.deepEqual(parsePinned("\n# comment\n firefox.desktop \nkitty\n"), ["firefox.desktop", "kitty"])
  assert.deepEqual(parsePinned(""), [])            // empty configuration
  assert.deepEqual(parsePinned("# only comments\n\n"), []) // blank and comment lines
  assert.deepEqual(parsePinned("firefox"), ["firefox"]) // one valid pin
  assert.deepEqual(parsePinned("a\nb\na"), ["a", "b", "a"]) // duplicates survive parse, collapse later
})

test("dock groups windows by app, pinned first in file order, running by discovery id", () => {
  const windows = [
    { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 },
    { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
    { id: 3, class: "XTerm", address: "0x3", workspaceId: 2 },
  ]
  const entries = dockEntries(windows, ["firefox", "dolphin"], dockApps, { focused: "0x2" })
  assert.equal(entries.length, 3)
  assert.equal(entries[0].key, "app:firefox")
  assert.equal(entries[0].pinned, true) // a running pinned app is one cell, not two
  assert.deepEqual(entries[0].addresses, ["0x1", "0x2"])
  assert.equal(entries[0].windowCount, 2)
  assert.equal(entries[0].focused, true)
  assert.equal(dockTooltip(entries[0]), "Firefox · 2 windows · on 1")
  assert.equal(entries[1].key, "pinned:dolphin")
  assert.equal(entries[1].running, false)
  assert.equal(dockTooltip(entries[1]), "Dolphin · pinned, not running")
  assert.equal(entries[2].key, "class:xterm") // running, unpinned → after the pinned block
  assert.equal(entries[2].focused, false)
  assert.equal(focusAddress(entries[0]), "0x2") // no history yet → last discovered
})

test("pinned cells keep the file order, not alphabetical key order", () => {
  const entries = dockEntries([], ["zed", "alpha", "mid"], [], {})
  assert.deepEqual(entries.map(e => e.key), ["pinned:zed", "pinned:alpha", "pinned:mid"])
})

test("a window matching no desktop entry still gets a class-keyed cell", () => {
  const entries = dockEntries([{ id: 9, class: "weird", address: "0x9" }], [], [], undefined)
  assert.equal(entries.length, 1)
  assert.equal(entries[0].key, "class:weird")
  assert.equal(entries[0].name, "weird")
  assert.equal(dockTooltip(entries[0]), "weird · 1 window")
})

test("a pinned id with no desktop entry is a single letter tile, duplicates collapse", () => {
  const entries = dockEntries([], ["ghostapp", "GhostApp.desktop", "firefox"], dockApps, {})
  // "ghostapp" and "GhostApp.desktop" are the same base key → one tile.
  const ghost = entries.filter(e => e.key === "pinned:ghostapp")
  assert.equal(ghost.length, 1)
  assert.equal(ghost[0].icon, "")
  assert.equal(ghost[0].running, false)
  // firefox is pinned but not running → its own pinned tile, after ghost (file order).
  assert.deepEqual(entries.map(e => e.key), ["pinned:ghostapp", "pinned:firefox"])
})

// ── focus history (A2) ───────────────────────────────────────────────────────

test("nextFocusOrder folds focus into a bounded MRU and drops dead addresses", () => {
  const live = ["0x1", "0x2", "0x3"]
  // A window is discovered before it is focused: no focus event yet → empty history.
  assert.deepEqual(nextFocusOrder([], "", live), [])
  // Focus 0x2, then 0x3, then back to 0x1 — recency moves to the front.
  let order = nextFocusOrder([], "0x2", live)
  assert.deepEqual(order, ["0x2"])
  order = nextFocusOrder(order, "0x3", live)
  assert.deepEqual(order, ["0x3", "0x2"])
  order = nextFocusOrder(order, "0x2", live) // refocus an older window
  assert.deepEqual(order, ["0x2", "0x3"])
  // Re-focusing the current front is a no-op (byte-identical, so a poll does not churn).
  assert.deepEqual(nextFocusOrder(order, "0x2", live), order)
  // A destroyed window leaves the history (bounded by live windows).
  order = nextFocusOrder(order, "0x1", ["0x1", "0x3"])
  assert.deepEqual(order, ["0x1", "0x3"])
  // An unknown (never-live) address is ignored: history never points at a dead window.
  assert.deepEqual(nextFocusOrder(order, "0xdead", ["0x1", "0x3"]), order)
})

test("the dock points at the most recently focused window, not the last discovered", () => {
  const windows = [
    { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
    { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 },
  ]
  // Discovery made 0x2 last, but the user is focused on 0x1 → focus and close target 0x1.
  const entries = dockEntries(windows, [], dockApps, { focused: "0x1", focusOrder: ["0x1", "0x2"] })
  assert.equal(entries[0].current, "0x1")
  assert.equal(focusAddress(entries[0]), "0x1")
  // Switching focus between two windows of the same app re-points the cell.
  const flipped = dockEntries(windows, [], dockApps, { focused: "0x2", focusOrder: ["0x2", "0x1"] })
  assert.equal(focusAddress(flipped[0]), "0x2")
})

test("focus recency wins across applications and is stable when input order changes", () => {
  const windows = [
    { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
    { id: 2, class: "XTerm", address: "0x2", workspaceId: 1 },
  ]
  // Firefox focused most recently → its cell current is 0x1; xterm falls back to last seen.
  const order = ["0x1", "0x2"]
  const a = dockEntries(windows, [], [], { focusOrder: order })
  assert.equal(a[0].current, "0x1")
  assert.equal(a[1].current, "0x2")
  // Reordering the compositor's window list does not change the resolved targets.
  const b = dockEntries(windows.slice().reverse(), [], [], { focusOrder: order })
  assert.deepEqual(
    a.map(e => [e.key, e.current]),
    b.map(e => [e.key, e.current]),
  )
})

// ── workspace context (Phase C) ──────────────────────────────────────────────

test("a cell reports the distinct workspaces its windows occupy", () => {
  const windows = [
    { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
    { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 }, // same ws → deduped
    { id: 3, class: "Firefox", address: "0x3", workspaceId: 4 }, // different ws
  ]
  const entries = dockEntries(windows, [], dockApps, { activeWorkspaceId: 4 })
  assert.deepEqual(entries[0].workspaces, [1, 4]) // sorted, unique
  assert.deepEqual(workspaceLabel(entries[0]), ["on 1, 4"][0])
  assert.equal(dockTooltip(entries[0]), "Firefox · 3 windows · on 1, 4")
})

test("workspace ids follow the compositor, including negative special workspaces", () => {
  const windows = [{ id: 1, class: "Firefox", address: "0x1", workspaceId: -99 }]
  const entries = dockEntries(windows, [], dockApps, { activeWorkspaceId: -99 })
  assert.deepEqual(entries[0].workspaces, [-99]) // a real id, not mistaken for "missing"
})

test("missing workspace metadata is honest, and a move changes the cell", () => {
  const onWs1 = dockEntries([{ id: 1, class: "Firefox", address: "0x1", workspaceId: 1 }], [], dockApps, {})
  assert.deepEqual(onWs1[0].workspaces, [1])
  // The compositor has not reported a workspace yet → empty list, not a fabricated one.
  const noWs = dockEntries([{ id: 1, class: "Firefox", address: "0x1", workspaceId: null }], [], dockApps, {})
  assert.deepEqual(noWs[0].workspaces, [])
  assert.equal(workspaceLabel(noWs[0]), "")
  assert.equal(dockTooltip(noWs[0]), "Firefox · 1 window")
  // After the window moves, a fresh build reflects the new workspace.
  const moved = dockEntries([{ id: 1, class: "Firefox", address: "0x1", workspaceId: 3 }], [], dockApps, {})
  assert.deepEqual(moved[0].workspaces, [3])
})

// ── model stability (signature) ──────────────────────────────────────────────

test("dock signature changes on focus, count, current and workspace — but not a tooltip alone", () => {
  const base = dockEntries(
    [
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
      { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 },
    ],
    [],
    dockApps,
    { focused: "0x1", focusOrder: ["0x1", "0x2"], activeWorkspaceId: 1 },
  )
  // A no-op rebuild (same inputs) preserves the signature.
  const same = dockEntries(
    [
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
      { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 },
    ],
    [],
    dockApps,
    { focused: "0x1", focusOrder: ["0x1", "0x2"], activeWorkspaceId: 1 },
  )
  assert.equal(dockSignature(base), dockSignature(same))
  assert.equal(dockSignature(base), dockSignature(base.map(e => ({ ...e }))))

  // Focus moves to the other window → current changes → signature changes.
  const refocus = dockEntries(
    [
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
      { id: 2, class: "Firefox", address: "0x2", workspaceId: 1 },
    ],
    [],
    dockApps,
    { focused: "0x2", focusOrder: ["0x2", "0x1"], activeWorkspaceId: 1 },
  )
  assert.notEqual(dockSignature(base), dockSignature(refocus))

  // A window moves to another workspace → workspace indicator changes → rebuild.
  const moved = dockEntries(
    [
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
      { id: 2, class: "Firefox", address: "0x2", workspaceId: 5 },
    ],
    [],
    dockApps,
    { focused: "0x1", focusOrder: ["0x1", "0x2"], activeWorkspaceId: 1 },
  )
  assert.notEqual(dockSignature(base), dockSignature(moved))

  // A count change (one window closed) changes the signature.
  const oneLeft = dockEntries([{ id: 1, class: "Firefox", address: "0x1", workspaceId: 1 }], [], dockApps, {})
  assert.notEqual(dockSignature(base), dockSignature(oneLeft))
})

test("malformed and duplicate window records do not corrupt the model", () => {
  const entries = dockEntries(
    [
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 },
      { id: 1, class: "Firefox", address: "0x1", workspaceId: 1 }, // exact duplicate row
      { id: 2, class: null, address: null },                        // no address → unusable
      null,                                                          // not even an object
    ],
    [],
    dockApps,
    {},
  )
  // The model builds from the one real window: the duplicate is counted once and the
  // address-less / non-object rows are dropped, so focus/close never target an empty
  // or invalid address.
  assert.equal(entries.length, 1)
  assert.equal(entries[0].key, "app:firefox")
  assert.deepEqual(entries[0].addresses, ["0x1"])
  assert.equal(entries[0].windowCount, 1)
  assert.ok(entries.every(e => e.addresses.every(a => a && a.length > 0)))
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
