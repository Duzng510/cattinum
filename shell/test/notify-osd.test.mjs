// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Notification timeout semantics and the OSD's percent/ramp, both ported verbatim
// from the AGS oracle.

import test from "node:test"
import assert from "node:assert/strict"

import { cardKey, cardModel, effectiveTimeout, isExpired, stack, urgencyClass } from "../lib/notify.mjs"
import {
  OSD_HIDE_MS,
  barText,
  brightnessOsd,
  clampPercent,
  fractionToPercent,
  osdPreviewView,
  volumeOsd,
} from "../lib/osd.mjs"

test("expire_timeout: negative never, zero defers, positive wins", () => {
  assert.equal(effectiveTimeout({ expireTimeout: -1 }, 5000), -1)
  assert.equal(effectiveTimeout({ expireTimeout: 0 }, 5000), 5000)
  assert.equal(effectiveTimeout({ expireTimeout: 1200 }, 5000), 1200)
})

test("expiry and newest-first stacking", () => {
  const now = 10_000
  assert.equal(isExpired({ time: 9_000, expireTimeout: -1 }, now, 5000), false)
  assert.equal(isExpired({ time: 1_000, expireTimeout: 5000 }, now, 5000), true)
  const cards = stack(
    [
      { id: 1, time: 1_000, expireTimeout: -1 },
      { id: 3, time: 9_900, expireTimeout: 200 },
      { id: 2, time: 9_990, expireTimeout: -1 },
    ],
    now,
    5000,
  )
  assert.deepEqual(cards.map(n => n.id), [3, 2, 1])
})

test("urgency class and card key include what the card paints", () => {
  assert.equal(urgencyClass(0), "urg-low")
  assert.equal(urgencyClass(1), "urg-normal")
  assert.equal(urgencyClass(2), "urg-critical")
  const n = { id: 4, urgency: 2, summary: "s", body: "b", appName: null, actions: [] }
  assert.deepEqual(cardModel(n), { title: "s", body: "b", source: "", urgency: 2, actions: [] })
  assert.equal(cardKey(n), "4:2:s:b")
})

test("OSD percent and ramp are total", () => {
  assert.equal(clampPercent(-3), 0)
  assert.equal(clampPercent(103), 100)
  assert.equal(fractionToPercent(0.555), 56)
  assert.equal(barText(0), "░".repeat(10))
  assert.equal(barText(100), "█".repeat(10))
  assert.equal(barText(55), "█".repeat(6) + "░".repeat(4))
  assert.equal(OSD_HIDE_MS, 1500)
})

test("volume and brightness views reuse the bar buckets", () => {
  const v = volumeOsd(0.6, false)
  assert.equal(v.channel, "volume")
  assert.equal(v.percent, 60)
  assert.equal(v.bar, "█".repeat(6) + "░".repeat(4))
  assert.deepEqual(v.icons, ["audio-volume-medium-symbolic"])
  assert.equal(v.label, "60%")

  const muted = volumeOsd(0.6, true)
  assert.deepEqual(muted.icons, ["audio-volume-muted-symbolic"])
  assert.equal(muted.muted, true)

  const b = brightnessOsd(0)
  assert.equal(b.percent, 0)
  assert.deepEqual(b.icons, ["display-brightness-off-symbolic", "display-brightness-symbolic"])

  assert.equal(osdPreviewView("volume").percent, 60)
  assert.equal(osdPreviewView("brightness").percent, 80)
  assert.equal(osdPreviewView("nope"), null)
})
