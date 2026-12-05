// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Media, network panel, calendar, launcher, clipboard and screenshot data layers:
// the five states, the documented order, the six-week grid and the grim refusal.

import test from "node:test"
import assert from "node:assert/strict"

import {
  canGoNextAction,
  canTogglePlayback,
  cardFromPlayer,
  formatClock,
  mediaTimeLabel,
  playGlyph,
  primaryPlayer,
} from "../lib/media.mjs"
import {
  networkRows,
  networkState,
  networkStateText,
  normalizeStrength,
  strengthText,
  toggleWifi,
} from "../lib/networkpanel.mjs"
import { DAYS_IN_WEEK, WEEKS, monthGrid, shiftMonth, weekKey } from "../lib/calendar.mjs"
import {
  LAUNCHER_SEARCH_DEBOUNCE_MS,
  fileRows,
  fuzzyMatch,
  launcherFeedback,
  rankApps,
} from "../lib/launcher.mjs"
import { CLIPBOARD_REFRESH_MS, feedbackText, previewOf, rowMeta, viewToRows } from "../lib/clipboard.mjs"
import {
  grimArgs,
  grimCommand,
  parseRectArg,
  screenshotsDir,
  selectionFromDrag,
  shotPath,
  validRect,
} from "../lib/screenshot.mjs"

const player = {
  identity: "mpv",
  title: "Song",
  artist: "Band",
  album: "LP",
  playbackStatus: "Playing",
  position: 2_000_000,
  length: 4_000_000,
  canPlay: true,
  canPause: true,
  canGoNext: false,
}

test("media card keeps microsecond units and gates controls", () => {
  const card = cardFromPlayer(player)
  assert.equal(card.progress, 0.5)
  assert.equal(card.playing, true)
  assert.equal(canTogglePlayback(card), true)
  assert.equal(canGoNextAction(card), false)
  assert.equal(playGlyph(card), "⏸")
  assert.equal(mediaTimeLabel(card), "0:02 / 0:04")

  assert.equal(formatClock(-1), "--:--")
  assert.equal(formatClock(65_000_000), "1:05")
  assert.equal(cardFromPlayer({ ...player, length: 0 }).durationKnown, false)

  const paused = { ...player, playbackStatus: "Paused" }
  assert.equal(primaryPlayer([paused, player]).identity, "mpv")
  assert.equal(primaryPlayer([]), null)
})

test("network panel: validation, deterministic sort and five states", () => {
  assert.equal(normalizeStrength(50), 50)
  assert.equal(normalizeStrength(101), null)
  assert.equal(normalizeStrength(NaN), null)

  const rows = networkRows({
    available: true,
    enabled: true,
    scanning: false,
    accessPoints: [
      { ssid: "b", strength: 20, active: false },
      { ssid: "a", strength: 90, active: true },
      { ssid: "c", strength: NaN, active: false },
      { ssid: "a2", strength: 90, active: false },
    ],
  })
  assert.deepEqual(
    rows.map(r => r.ssid),
    ["a", "a2", "b", "c"],
  )
  assert.equal(rows[0].connected, true)
  assert.equal(strengthText(rows[0]), "connected")
  assert.equal(strengthText(rows[3]), "unknown")

  assert.equal(networkState({ available: false, enabled: true, scanning: false, rows: [] }), "unavailable")
  assert.equal(networkState({ available: true, enabled: false, scanning: false, rows: [] }), "off")
  assert.equal(networkState({ available: true, enabled: true, scanning: true, rows: [] }), "scanning")
  assert.equal(networkState({ available: true, enabled: true, scanning: false, rows: [] }), "empty")
  assert.equal(networkState({ available: true, enabled: true, scanning: false, rows }), "list")
  assert.equal(networkStateText("empty"), "No networks found")

  const src = { available: true, enabled: true, setEnabled(v) { this.enabled = v } }
  assert.equal(toggleWifi(src), false)
})

test("calendar: six Monday-first weeks, noon-anchored, year rollover", () => {
  const grid = monthGrid({ year: 2026, month: 3 }, { y: 2026, m: 3, d: 15 })
  assert.equal(grid.monthLabel, "March 2026")
  assert.equal(grid.weeks.length, WEEKS)
  assert.ok(grid.weeks.every(w => w.length === DAYS_IN_WEEK))
  // 2026-03-01 is a Sunday → the window opens on Mon 2026-02-23.
  assert.deepEqual(grid.weeks[0][0], { day: 23, inMonth: false, isToday: false })
  const today = grid.weeks.flat().filter(d => d.isToday)
  assert.equal(today.length, 1)
  assert.equal(today[0].day, 15)
  assert.equal(new Set(grid.weeks.map(weekKey)).size, WEEKS)

  assert.deepEqual(shiftMonth({ year: 2026, month: 12 }, 1), { year: 2027, month: 1 })
  assert.deepEqual(shiftMonth({ year: 2026, month: 1 }, -1), { year: 2025, month: 12 })
})

test("launcher: fuzzy filter, no invented score, documented order", () => {
  assert.equal(fuzzyMatch("", "anything"), true)
  assert.equal(fuzzyMatch("kt", "kitty"), true)
  assert.equal(fuzzyMatch("tk", "kitty"), false)
  const apps = [
    { id: "kitty", name: "Kitty" },
    { id: "kate", name: "Kate" },
    { id: "firefox", name: "Firefox" },
  ]
  const ranked = rankApps(apps, "k", new Map([["kitty", 3]]))
  assert.deepEqual(
    ranked.map(a => a.id),
    ["kitty", "kate"],
  )
  assert.equal(ranked[0].count, 3)
  assert.equal(LAUNCHER_SEARCH_DEBOUNCE_MS, 120)

  assert.deepEqual(
    fileRows({ files: [{ name: "a", path: "/a" }, { name: "a", path: "/a" }, { bad: 1 }] }),
    [{ name: "a", path: "/a" }],
  )
  assert.equal(
    launcherFeedback({ query: "z", apps: [], files: [], status: "ready", fileStatus: "ok" }),
    "no matching apps or files",
  )
  assert.equal(
    launcherFeedback({ query: "z", apps: ranked, files: [], status: "unavailable", fileStatus: "failed" }),
    "file search unavailable — apps still rank",
  )
})

test("clipboard: folded preview and honest counts", () => {
  const folded = previewOf("  one\t two\n\nthree  ")
  assert.deepEqual(folded, { preview: "one two three", multiline: true })
  const long = previewOf("x".repeat(200))
  assert.equal(long.preview.length, 80)
  assert.ok(long.preview.endsWith("…"))

  const rows = viewToRows({
    items: [
      { id: 2, text: "a\nb", pinned: true },
      { id: "bad", text: "x" },
      { id: 1, text: "one" },
    ],
  })
  assert.deepEqual(rows.map(r => r.id), [2, 1])
  assert.equal(rowMeta(rows[0]), "3 chars · 2 lines · multiline")
  assert.equal(rowMeta(rows[1]), "3 chars · 1 line")
  assert.equal(CLIPBOARD_REFRESH_MS, 1000)
  assert.equal(feedbackText("copied"), "copied")
  assert.equal(feedbackText(""), "")
})

test("screenshot: drag normalisation, strict args, grim argv", () => {
  assert.deepEqual(selectionFromDrag({ x: 30.5, y: 40.9 }, { x: 10.2, y: 20.1 }), {
    x: 10,
    y: 20,
    w: 20,
    h: 20,
  })
  assert.equal(validRect({ x: 0, y: 0, w: 0, h: 5 }), false)
  assert.deepEqual(parseRectArg(["1", "2", "3", "4"]), { x: 1, y: 2, w: 3, h: 4 })
  assert.equal(parseRectArg(["1", "2", "3", "+4"]), null)
  assert.equal(parseRectArg(["1", "2", "3"]), null)

  const dir = screenshotsDir({ HOME: "/home/me" })
  assert.equal(dir, "/home/me/.local/share/cattinum/screenshots")
  const path = shotPath({ HOME: "/home/me" }, "20261205-101112")
  assert.equal(path, "/home/me/.local/share/cattinum/screenshots/cattinum-20261205-101112.png")
  assert.equal(shotPath({ HOME: "/home/me" }, "nope"), null)

  const rect = { x: 10, y: 20, w: 30, h: 40 }
  assert.equal(grimCommand(rect, path), `grim -g "10,20 30x40" "${path}"`)
  assert.deepEqual(grimArgs(rect, path), ["grim", "-g", "10,20 30x40", path])
  assert.equal(grimCommand(rect, "/tmp/a b.png"), null)
  assert.equal(grimCommand({ x: -1, y: 0, w: 3, h: 3 }, path), null)
})
