// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/osd.ts. Volume and brightness reach the shell
// as a 0..1 fraction; the OSD shows a 0..100 percent, a fill and a ten-block
// text ramp. The fade curve stays in the QML adapter (Qt easing); the numbers do
// not need a second source.

import { formatPercent } from "./common.mjs"
import { volumePresentation } from "./bar.mjs"

export const OSD_HIDE_MS = 1500

export function clampPercent(value) {
  if (Number.isNaN(value)) return 0
  return Math.min(100, Math.max(0, Math.round(value)))
}

export function fractionToPercent(fraction) {
  return clampPercent(fraction * 100)
}

export function barText(percent) {
  const filled = Math.min(10, Math.max(0, Math.round(clampPercent(percent) / 10)))
  return "█".repeat(filled) + "░".repeat(10 - filled)
}

export function volumeOsd(volume01, muted) {
  const p = fractionToPercent(volume01)
  const base = volumePresentation({ percent: Math.min(1, Math.max(0, volume01)), muted })
  return {
    channel: "volume",
    percent: p,
    progress: p / 100,
    label: base.label,
    bar: barText(p),
    icons: base.icons,
    muted,
  }
}

export function brightnessOsd(brightness01) {
  const p = fractionToPercent(brightness01)
  const clamped = Math.min(1, Math.max(0, brightness01))
  return {
    channel: "brightness",
    percent: p,
    progress: p / 100,
    label: formatPercent(clamped),
    bar: barText(p),
    icons:
      clamped <= 0
        ? ["display-brightness-off-symbolic", "display-brightness-symbolic"]
        : ["display-brightness-symbolic", "brightness-high-symbolic"],
  }
}

/** The capture/demo seam: fixed mid-fill values per channel, never a device write. */
export function osdPreviewView(channel) {
  if (channel === "volume") return volumeOsd(0.6, false)
  if (channel === "brightness") return brightnessOsd(0.8)
  return null
}
