// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/syspanel.ts (T048/T059). The `sysinfo` frame
// carries nine keys, each a number or honest null (a sensor that is not there, or
// a rate whose previous reading has not arrived). Null flows to the formatters,
// which print NA, and to the chart, which draws no bar — never an invented zero.

export const NA = "n/a"

// T059's CAPACITY: the panel keeps the last 24 samples (48 s at the daemon's 2 s tick).
export const CAPACITY = 24

const SYS_KEYS = [
  "cpu_pct",
  "mem_used_mib",
  "mem_total_mib",
  "temp_c",
  "disk_total_gib",
  "disk_free_gib",
  "disk_used_pct",
  "net_down_bps",
  "net_up_bps",
]

function num(v) {
  return typeof v === "number" && Number.isFinite(v) ? v : null
}

export function parseSample(data) {
  if (typeof data !== "object" || data === null || Array.isArray(data)) return null
  if (!SYS_KEYS.some(k => k in data)) return null
  return {
    cpuPct: num(data.cpu_pct),
    memUsedMib: num(data.mem_used_mib),
    memTotalMib: num(data.mem_total_mib),
    tempC: num(data.temp_c),
    diskTotalGib: num(data.disk_total_gib),
    diskFreeGib: num(data.disk_free_gib),
    diskUsedPct: num(data.disk_used_pct),
    netDownBps: num(data.net_down_bps),
    netUpBps: num(data.net_up_bps),
  }
}

/** Keep the last `capacity` samples, oldest first — a panel open for hours stays bounded. */
export function trim(items, capacity) {
  if (capacity <= 0) return []
  return items.length <= capacity ? items.slice() : items.slice(items.length - capacity)
}

export function memPct(s) {
  if (s.memUsedMib === null || s.memTotalMib === null || s.memTotalMib <= 0) return null
  return clampPct((s.memUsedMib / s.memTotalMib) * 100)
}

export function cpuSeries(samples) {
  return samples.map(s => (s.cpuPct === null ? null : clampPct(s.cpuPct)))
}

export function memSeries(samples) {
  return samples.map(memPct)
}

const dec1 = n => n.toFixed(1)
const round3 = n => Math.round(n * 1000) / 1000

/** Top of each bar on a `width × height` grid; a null value yields `y === null` (no bar). */
export function chartPoints(values, capacity, width, height) {
  const n = Math.max(1, capacity)
  const step = width / n
  return values.map((v, i) => ({
    x: round3(i * step),
    y: v === null ? null : round3(height - (clampPct(v) / 100) * height),
  }))
}

export function fmtPct(v) {
  return v === null ? NA : `${dec1(clampPct(v))}%`
}

export function fmtMiB(v) {
  return v === null ? NA : `${Math.round(v)} MiB`
}

export function fmtGiB(v) {
  return v === null ? NA : `${dec1(v)} GiB`
}

export function fmtTemp(v) {
  return v === null ? NA : `${dec1(v)}°C`
}

/** The daemon's `*_bps` are bytes/s (net counters), so the unit is B/s, never bit/s. */
export function fmtRate(bytesPerSec) {
  if (bytesPerSec === null) return NA
  const KB = 1024
  const MB = KB * 1024
  if (bytesPerSec >= MB) return `${dec1(bytesPerSec / MB)} MB/s`
  if (bytesPerSec >= KB) return `${dec1(bytesPerSec / KB)} KB/s`
  return `${Math.round(bytesPerSec)} B/s`
}

function clampPct(p) {
  return p < 0 ? 0 : p > 100 ? 100 : p
}

export function sysStatusTooltip(up) {
  return up
    ? "Live — readings stream from the system feed while this panel is open"
    : "Idle — no sample yet; readings stream while this panel is open"
}
