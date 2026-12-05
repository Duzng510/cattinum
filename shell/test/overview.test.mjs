// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The workspace overview model: grouping by workspace, the monitor sections, the
// active/focused marks and the signature the surface polls on. Every fixture is
// the plain snapshot Workspace.qml builds from the live Hyprland objects, so a
// red row here means the model mis-reads state, not that a binding moved.

import test from "node:test"
import assert from "node:assert/strict"

import {
  OVERVIEW_TITLE_MAX,
  VISIBLE_WINDOWS_MAX,
  overviewModel,
  overviewSignature,
  summaryText,
} from "../lib/overview.mjs"

const MONITORS = [
  { id: 0, name: "eDP-1" },
  { id: 1, name: "DP-3" },
]

function snapshot(over = {}) {
  return {
    monitors: MONITORS,
    workspaces: [
      { id: 1, name: "code", monitorId: 0 },
      { id: 2, name: "web", monitorId: 0 },
      { id: 3, name: "chat", monitorId: 1 },
    ],
    windows: [
      { address: "0x1", title: "editor.rs", class: "ghostty", workspaceId: 1 },
      { address: "0x2", title: "Inbox", class: "firefox", workspaceId: 2 },
      { address: "0x3", title: "Slack", class: "slack", workspaceId: 3 },
    ],
    apps: [
      { id: "org.gnome.Terminal.desktop", name: "Terminal", icon: "utilities-terminal", startupClass: "ghostty" },
      { id: "firefox.desktop", name: "Firefox", icon: "firefox", startupClass: "firefox" },
    ],
    focusedWorkspaceId: 1,
    focusedAddress: "0x1",
    currentMonitorName: "eDP-1",
    ...over,
  }
}

function card(model, id) {
  for (const section of model.sections) {
    const found = section.workspaces.find(w => w.id === id)
    if (found) return found
  }
  return null
}

test("windows group under the workspace they live on", () => {
  const model = overviewModel(snapshot())
  assert.equal(model.sections.length, 2)
  assert.deepEqual(card(model, 1).windows.map(w => w.address), ["0x1"])
  assert.deepEqual(card(model, 2).windows.map(w => w.address), ["0x2"])
  assert.deepEqual(card(model, 3).windows.map(w => w.address), ["0x3"])
  assert.equal(card(model, 1).windowCount, 1)
  assert.equal(model.workspaceCount, 3)
  assert.equal(model.windowCount, 3)
  assert.equal(model.empty, false)
})

test("a workspace with no window is an empty card, not a missing one", () => {
  const model = overviewModel(snapshot({ windows: [] }))
  const first = card(model, 1)
  assert.equal(first.empty, true)
  assert.deepEqual(first.windows, [])
  assert.equal(first.windowCount, 0)
  assert.equal(model.windowCount, 0)
  assert.equal(model.empty, true)
})

test("a workspace with no monitor lands in the unassigned section", () => {
  const model = overviewModel(snapshot({
    workspaces: [
      { id: 4, name: "lost", monitorId: null },
      { id: 1, name: "code", monitorId: 0 },
    ],
    windows: [{ address: "0x9", title: "orphan", class: "xterm", workspaceId: 4 }],
    focusedWorkspaceId: 4,
    focusedAddress: "0x9",
  }))
  const unassigned = model.sections.at(-1)
  assert.equal(unassigned.label, "Unassigned")
  assert.equal(unassigned.monitorId, null)
  assert.equal(unassigned.current, false)
  assert.deepEqual(unassigned.workspaces.map(w => w.id), [4])
  assert.deepEqual(unassigned.workspaces[0].windows.map(w => w.address), ["0x9"])
  assert.equal(card(model, 4).active, true)
  // the monitor with a workspace left is untouched
  assert.deepEqual(model.sections[0].workspaces.map(w => w.id), [1])
})

test("the focused workspace is marked active", () => {
  const model = overviewModel(snapshot({ focusedWorkspaceId: 3 }))
  assert.equal(model.activeWorkspaceId, 3)
  assert.equal(card(model, 3).active, true)
  assert.equal(card(model, 1).active, false)
})

test("the focused window is marked inside its workspace", () => {
  const model = overviewModel(snapshot({ focusedAddress: "0x3" }))
  assert.equal(model.focusedAddress, "0x3")
  assert.equal(card(model, 3).windows[0].focused, true)
  assert.equal(card(model, 1).windows[0].focused, false)
})

test("a window that reports no workspace id is grouped as unassigned", () => {
  const model = overviewModel(snapshot({
    workspaces: [{ id: 1, name: "code", monitorId: 0 }],
    windows: [
      { address: "0x1", title: "editor.rs", class: "ghostty", workspaceId: 1 },
      { address: "0x7", title: "float", class: "pavucontrol", workspaceId: null },
    ],
  }))
  const orphans = card(model, 0)
  assert.equal(orphans.label, "Unassigned")
  assert.deepEqual(orphans.windows.map(w => w.address), ["0x7"])
  assert.equal(model.windowCount, 2)
})

test("monitors keep their own windows", () => {
  const model = overviewModel(snapshot())
  const [left, right] = model.sections
  assert.equal(left.label, "eDP-1")
  assert.equal(left.monitorId, 0)
  assert.equal(left.current, true)
  assert.deepEqual(left.workspaces.map(w => w.id), [1, 2])
  assert.equal(right.label, "DP-3")
  assert.equal(right.current, false)
  assert.deepEqual(right.workspaces.map(w => w.id), [3])
  assert.equal(left.windowCount, 2)
  assert.equal(right.windowCount, 1)
})

test("a window keeps the identity its card renders", () => {
  const model = overviewModel(snapshot())
  const win = card(model, 2).windows[0]
  assert.equal(win.address, "0x2")
  assert.equal(win.title, "Inbox")
  assert.equal(win.className, "firefox")
  assert.equal(win.appId, "firefox.desktop")
  assert.equal(win.icon, "firefox")
  assert.equal(win.label, "Inbox")
})

test("a window without a title falls back to the class, then to a bare card", () => {
  const model = overviewModel(snapshot({
    workspaces: [{ id: 1, name: "code", monitorId: 0 }],
    windows: [
      { address: "0x1", title: "", class: "ghostty", workspaceId: 1 },
      { address: "0x2", title: "", class: "", workspaceId: 1 },
    ],
  }))
  const [byClass, bare] = card(model, 1).windows
  assert.equal(byClass.label, "ghostty")
  assert.equal(bare.label, "Window")
  assert.equal(bare.icon, "")
})

test("a long title is truncated for the card, never for the model", () => {
  const long = "x".repeat(OVERVIEW_TITLE_MAX + 20)
  const model = overviewModel(snapshot({
    workspaces: [{ id: 1, name: "code", monitorId: 0 }],
    windows: [{ address: "0x1", title: long, class: "ghostty", workspaceId: 1 }],
  }))
  const win = card(model, 1).windows[0]
  assert.equal(win.title, long)
  assert.equal(win.label.length, OVERVIEW_TITLE_MAX)
})

test("special workspaces stay out of the overview", () => {
  const model = overviewModel(snapshot({
    workspaces: [
      { id: 1, name: "code", monitorId: 0 },
      { id: -98, name: "special:scratch", monitorId: 0 },
    ],
    windows: [{ address: "0x1", title: "editor.rs", class: "ghostty", workspaceId: 1 }],
  }))
  assert.equal(card(model, -98), null)
  assert.equal(model.workspaceCount, 1)
})

test("sections, workspaces and windows are ordered whatever the input order is", () => {
  const base = snapshot()
  const shuffled = snapshot({
    monitors: [MONITORS[1], MONITORS[0]],
    workspaces: base.workspaces.slice().reverse(),
    windows: base.windows.slice().reverse(),
  })
  assert.deepEqual(overviewModel(shuffled), overviewModel(base))
})

test("windows inside a card are ordered by address, not by arrival", () => {
  const model = overviewModel({
    ...snapshot(),
    windows: [
      { address: "0xb", title: "third", class: "c", workspaceId: 1 },
      { address: "0xa", title: "first", class: "c", workspaceId: 1 },
      { address: "0x10", title: "lowest", class: "c", workspaceId: 1 },
    ],
    workspaces: [{ id: 1, name: "code", monitorId: 0 }],
  })
  assert.deepEqual(card(model, 1).windows.map(w => w.address), ["0x10", "0xa", "0xb"])
})

test("the signature survives a rebuild of the same state", () => {
  const before = overviewSignature(overviewModel(snapshot()))
  const after = overviewSignature(overviewModel(snapshot({
    workspaces: [
      { id: 3, name: "chat", monitorId: 1 },
      { id: 2, name: "web", monitorId: 0 },
      { id: 1, name: "code", monitorId: 0 },
    ],
  })))
  assert.equal(after, before)
})

test("the signature moves when the data the card shows moves", () => {
  const base = overviewSignature(overviewModel(snapshot()))
  const renamed = overviewSignature(overviewModel(snapshot({
    workspaces: [
      { id: 1, name: "build", monitorId: 0 },
      { id: 2, name: "web", monitorId: 0 },
      { id: 3, name: "chat", monitorId: 1 },
    ],
  })))
  const retitled = overviewSignature(overviewModel(snapshot({
    windows: [
      { address: "0x1", title: "other.rs", class: "ghostty", workspaceId: 1 },
      { address: "0x2", title: "Inbox", class: "firefox", workspaceId: 2 },
      { address: "0x3", title: "Slack", class: "slack", workspaceId: 3 },
    ],
  })))
  const refocused = overviewSignature(overviewModel(snapshot({ focusedAddress: "0x2" })))
  const moved = overviewSignature(overviewModel(snapshot({
    windows: [
      { address: "0x1", title: "editor.rs", class: "ghostty", workspaceId: 2 },
      { address: "0x2", title: "Inbox", class: "firefox", workspaceId: 2 },
      { address: "0x3", title: "Slack", class: "slack", workspaceId: 3 },
    ],
  })))
  for (const [name, next] of [["renamed", renamed], ["retitled", retitled], ["refocused", refocused], ["moved", moved]]) {
    assert.notEqual(next, base, `${name} must change the signature`)
  }
})

test("an empty desktop models as one empty section list", () => {
  const model = overviewModel(snapshot({ monitors: [], workspaces: [], windows: [], focusedWorkspaceId: 0, focusedAddress: "" }))
  assert.deepEqual(model.sections, [])
  assert.equal(model.empty, true)
  assert.equal(model.workspaceCount, 0)
  assert.equal(typeof overviewSignature(model), "string")
})

test("a crowded card keeps its full model but shows a capped list", () => {
  const many = []
  for (let i = 0; i < VISIBLE_WINDOWS_MAX + 3; i++) {
    many.push({ address: `0x${i}`, title: `w${i}`, class: "ghostty", workspaceId: 1 })
  }
  many.push({ address: "0x99", title: "solo", class: "firefox", workspaceId: 2 })
  const model = overviewModel(snapshot({
    workspaces: [
      { id: 1, name: "code", monitorId: 0 },
      { id: 2, name: "web", monitorId: 0 },
    ],
    windows: many,
  }))
  const ws = card(model, 1)
  assert.equal(ws.windows.length, VISIBLE_WINDOWS_MAX + 3)
  assert.equal(ws.windowCount, VISIBLE_WINDOWS_MAX + 3)
  assert.equal(ws.visibleWindows.length, VISIBLE_WINDOWS_MAX)
  assert.equal(ws.hiddenCount, 3)
  assert.equal(card(model, 2).hiddenCount, 0)
  assert.equal(card(model, 2).visibleWindows.length, 1)
  assert.equal(card(model, 2).empty, false)
})

test("the summary line counts what the grid shows", () => {
  assert.equal(summaryText(overviewModel(snapshot())), "3 workspaces · 3 windows")
  assert.equal(summaryText(overviewModel(snapshot({ windows: [] }))), "3 workspaces · no windows")
  assert.equal(
    summaryText(overviewModel({ ...snapshot(), workspaces: [{ id: 1, name: "code", monitorId: 0 }], windows: [{ address: "0x1", title: "a", class: "b", workspaceId: 1 }] })),
    "1 workspace · 1 window",
  )
})
