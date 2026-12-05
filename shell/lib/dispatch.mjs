// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The one door from the shell to the compositor, ported from ui/lib/compositor.ts
// (D-027, D-037, D-051). Hyprland 0.57 evaluates the dispatch slot as Lua — measured
// on this machine: "workspace 2" fails with `')' expected near '2'` while
// `hl.dsp.focus({ workspace = 2 })` moves the workspace — so every request here is
// a dispatcher expression the compositor's VM evaluates. Values are validated
// before interpolation, never quoted blindly; an unrecognised shape returns null
// and the caller dispatches nothing.

const WORKSPACE_ID = /^[0-9]+$/
const WINDOW_ADDRESS = /^(?:0x)?([0-9a-fA-F]+)$/

// A command that may travel inside `hl.dsp.exec_cmd("…")`: no control sequence
// (chained `;`, pipe, backtick or `$(` substitution), no leading space. Quotes and
// backslashes are escaped instead of refused, because a quoted `grim` geometry is
// legitimate. Body is `+`: an empty command would dispatch for nothing.
export const SAFE_CMD = /^(?! )(?:(?![;|`]|\$\()[\x20-\x7E])+$/

export function workspaceRequest(name) {
  const id = String(name)
  if (!WORKSPACE_ID.test(id)) return null
  return `hl.dsp.focus({ workspace = ${id} })`
}

export function windowFocusRequest(address) {
  const m = WINDOW_ADDRESS.exec(String(address ?? ""))
  if (!m) return null
  return `hl.dsp.focus({ window = "address:0x${m[1]}" })`
}

export function windowCloseRequest(address) {
  const m = WINDOW_ADDRESS.exec(String(address ?? ""))
  if (!m) return null
  return `hl.dsp.window.close({ window = "address:0x${m[1]}" })`
}

export function escapeLuaString(s) {
  return String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"')
}

export function execRequest(cmd) {
  const s = String(cmd ?? "")
  if (!SAFE_CMD.test(s)) return null
  return `hl.dsp.exec_cmd("${escapeLuaString(s)}")`
}
