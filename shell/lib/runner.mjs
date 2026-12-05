// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/lib/runner.ts + ui/widget/presentation/runner.ts (T073). The runner
// is a whitelist door, not a shell: only the four commands the owner declared can
// leave it, a command carrying any shell metacharacter is refused before it is
// considered, and the status line says which outcome happened. Pure so the
// acceptance test can grade every branch without a compositor.

export const ALLOWLIST = ["kitty", "dolphin", "pavucontrol", "firefox"]

// Any chaining, substitution, quoting or redirection is refused outright — the
// allowlist is exact command names, never a prefix match.
export const CONTROL = /[;|&<>`$()\n\r\t'"\\]/

export const PROMPT = "Enter to run an allowlisted command"

/** First token as typed, lowercased — the only part the allowlist sees. */
export function commandName(input) {
  const s = String(input ?? "").trim()
  if (!s) return ""
  const space = s.search(/\s/)
  return (space < 0 ? s : s.slice(0, space)).toLowerCase()
}

export function isAllowed(input) {
  return ALLOWLIST.indexOf(commandName(input)) >= 0
}

/**
 * A row set for the suggest list: allowlisted commands whose name starts with the
 * query (`q`), each with the `available` flag the caller supplies.
 */
export function suggestFor(query, available) {
  const q = String(query ?? "").trim().toLowerCase()
  return ALLOWLIST.filter(name => name.startsWith(q)).map(name => ({
    name,
    available: available ? available(name) !== false : true,
  }))
}

/**
 * The verdict for one submitted line: `{ kind: "empty" }`, `{ kind: "blocked", … }`
 * or `{ kind: "run", command }`. A blocked line carries the reason the status bar
 * prints; the caller never builds a command from anything but a `run` verdict.
 */
export function resolve(input) {
  const raw = String(input ?? "").trim()
  if (!raw) return { kind: "empty" }
  if (CONTROL.test(raw)) return { kind: "blocked", reason: "unsupported control character" }
  if (!isAllowed(raw)) return { kind: "blocked", reason: "not in the allowlist" }
  return { kind: "run", command: raw }
}

/** The text the status line shows after a verdict; `sent` is whether the dispatch landed. */
export function statusText(verdict, sent) {
  if (verdict.kind === "empty") return PROMPT
  if (verdict.kind === "blocked") return `blocked: ${verdict.reason}`
  return sent ? `sent to compositor: ${verdict.command}` : `dispatch failed: ${verdict.command}`
}
