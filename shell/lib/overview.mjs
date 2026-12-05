// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The workspace overview as pure data: snapshots of workspaces, windows, monitors
// and desktop entries in, the cards the surface renders out. Nothing here touches
// a Quickshell object — the QML file reads the live models, flattens them to plain
// records and hands them over, so the grouping rules are provable without a
// compositor.
//
// Rules, all of them measured against what Hyprland reports:
//   - a card exists for every non-special workspace, plus one for the windows whose
//     workspace id is unknown (the bar strip's "Workspace N" placeholder is the same
//     shape: the id is real, only its record has not arrived yet);
//   - a card joins the section of the monitor it belongs to; a workspace whose
//     monitor is missing or unknown joins the trailing `Unassigned` section, so one
//     monitor never displays another monitor's windows;
//   - order is derived, never inherited: sections by monitor id, cards by workspace
//     id, windows by address, so a poll cannot shuffle the grid;
//   - the signature is length-prefixed field by field, because a title may hold any
//     separator, and a serialisation compared for a refresh is the shape L11 names.

import { truncateMiddle } from "./common.mjs"
import { appForClass } from "./dock.mjs"
import { isSpecialWorkspace } from "./bar.mjs"

/** A window card shows a title, not a paragraph: the ellipsis counts in. */
export const OVERVIEW_TITLE_MAX = 32

/** The label the orphan group and its card carry. */
export const UNASSIGNED_LABEL = "Unassigned"

/** Hyprland workspace ids start at 1, so 0 is free for the orphan group. */
const ORPHAN_ID = 0

/** What a card paints before the rest is counted, so a busy workspace cannot push the grid out. */
export const VISIBLE_WINDOWS_MAX = 6

function numOr(value, fallback) {
  // Number(null) is 0, and a monitor id of 0 is a real monitor: an absent field
  // must fall back, not resolve to the first screen.
  if (value === null || value === undefined || value === "") return fallback
  const n = Number(value)
  return Number.isFinite(n) ? n : fallback
}

function windowCard(win, apps, focusedAddress) {
  const title = String(win.title ?? "")
  const className = String(win.class ?? "")
  const app = appForClass(apps, className)
  return {
    address: String(win.address ?? ""),
    title,
    className,
    label: truncateMiddle(title || className || "Window", OVERVIEW_TITLE_MAX),
    appId: app ? app.id : "",
    appName: app ? app.name : "",
    icon: app ? app.icon || "" : "",
    focused: !!focusedAddress && String(win.address ?? "") === focusedAddress,
  }
}

/**
 * `workspaces`: `{ id, name, monitorId }[]`, `windows`: `{ address, title, class,
 * workspaceId }[]`, `monitors`: `{ id, name }[]`, `apps`: the desktop-entry table,
 * `focusedWorkspaceId` / `focusedAddress`: the compositor's focus, and
 * `currentMonitorName`: the Hyprland monitor the surface itself sits on.
 */
export function overviewModel({
  workspaces,
  windows,
  monitors,
  apps = [],
  focusedWorkspaceId,
  focusedAddress,
  currentMonitorName = "",
}) {
  const wsList = workspaces ?? []
  const wsById = new Map()
  for (const ws of wsList) {
    if (!isSpecialWorkspace(ws)) wsById.set(numOr(ws.id, ORPHAN_ID), ws)
  }

  const byAddress = (a, b) => a.address.localeCompare(b.address)
  const groups = new Map()
  for (const win of windows ?? []) {
    const id = numOr(win.workspaceId, ORPHAN_ID)
    if (!groups.has(id)) groups.set(id, [])
    groups.get(id).push(win)
  }

  const ids = new Set([...wsById.keys(), ...groups.keys()])
  const cards = []
  for (const id of ids) {
    const ws = wsById.get(id)
    const monitorId = numOr(ws?.monitorId, NaN)
    const monitor = Number.isFinite(monitorId) ? (monitors ?? []).find(m => numOr(m.id, -1) === monitorId) : null
    const wins = (groups.get(id) ?? [])
      .map(win => windowCard(win, apps, focusedAddress ? String(focusedAddress) : ""))
      .sort(byAddress)
    const name = String(ws?.name ?? "")
    cards.push({
      id,
      name,
      label: id === ORPHAN_ID ? UNASSIGNED_LABEL : (name || `Workspace ${id}`),
      monitorId: monitor ? numOr(monitor.id, null) : null,
      monitorName: monitor ? String(monitor.name ?? "") : "",
      active: id === numOr(focusedWorkspaceId, 0),
      empty: wins.length === 0,
      windowCount: wins.length,
      visibleWindows: wins.slice(0, VISIBLE_WINDOWS_MAX),
      hiddenCount: Math.max(0, wins.length - VISIBLE_WINDOWS_MAX),
      windows: wins,
    })
  }
  cards.sort((a, b) => a.id - b.id)

  const byMonitor = new Map()
  const unassigned = []
  for (const card of cards) {
    if (card.monitorId === null) {
      unassigned.push(card)
      continue
    }
    if (!byMonitor.has(card.monitorId)) byMonitor.set(card.monitorId, [])
    byMonitor.get(card.monitorId).push(card)
  }

  const sections = [...byMonitor.keys()]
    .sort((a, b) => a - b)
    .map(id => monitorSection(id, byMonitor.get(id), currentMonitorName))
  if (unassigned.length > 0) {
    sections.push({
      key: "unassigned",
      label: UNASSIGNED_LABEL,
      monitorId: null,
      current: false,
      workspaces: unassigned,
      workspaceCount: unassigned.length,
      windowCount: unassigned.reduce((n, c) => n + c.windowCount, 0),
    })
  }

  return {
    sections,
    workspaceCount: cards.length,
    windowCount: cards.reduce((n, c) => n + c.windowCount, 0),
    activeWorkspaceId: numOr(focusedWorkspaceId, 0),
    focusedAddress: focusedAddress ? String(focusedAddress) : "",
    empty: cards.every(c => c.empty),
  }
}

function monitorSection(id, cardList, currentMonitorName) {
  const name = cardList.length > 0 ? cardList[0].monitorName : ""
  return {
    key: `monitor:${id}`,
    label: name || `Monitor ${id}`,
    monitorId: id,
    current: !!currentMonitorName && name === currentMonitorName,
    workspaces: cardList,
    workspaceCount: cardList.length,
    windowCount: cardList.reduce((n, c) => n + c.windowCount, 0),
  }
}

/** Field-wise and length-prefixed: a title holding a separator cannot fake equality. */
export function overviewSignature(model) {
  if (!model) return ""
  const field = value => {
    const s = String(value ?? "")
    return `${s.length}:${s}`
  }
  const win = w => field(w.address) + field(w.label) + field(w.className) + w.focused
  const card = c => field(c.label) + c.id + c.active + c.windows.map(win).join("+")
  const section = s => field(s.key) + s.current + s.workspaces.map(card).join(",")
  return `${model.sections.map(section).join("/")}|${model.windowCount}`
}

/** The header line: what the grid holds, in the words the surface prints. */
export function summaryText(model) {
  if (!model) return ""
  const ws = `${model.workspaceCount} workspace${model.workspaceCount === 1 ? "" : "s"}`
  const wins = model.windowCount === 0
    ? "no windows"
    : `${model.windowCount} window${model.windowCount === 1 ? "" : "s"}`
  return `${ws} · ${wins}`
}
