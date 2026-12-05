// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Display formatting for the bar. Every sensor can be null on this machine
// (optional CPU delta, no probe), so null must read as "unknown", never 0.

export function fmtPct(value, digits = 0) {
  const n = Number(value);
  if (value === null || value === undefined || !Number.isFinite(n)) {
    return "--";
  }
  return `${n.toFixed(digits)}%`;
}

export function fmtTemp(value) {
  const n = Number(value);
  if (value === null || value === undefined || !Number.isFinite(n)) {
    return "--";
  }
  return `${n.toFixed(0)}\u00b0C`;
}

export function fmtMibPair(used, total) {
  const u = Number(used);
  const t = Number(total);
  if (
    used === null ||
    used === undefined ||
    total === null ||
    total === undefined ||
    !Number.isFinite(u) ||
    !Number.isFinite(t) ||
    t <= 0
  ) {
    return "--";
  }
  return `${(u / 1024).toFixed(1)}/${(t / 1024).toFixed(0)}G`;
}
