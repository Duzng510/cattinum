// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

import test from "node:test";
import assert from "node:assert/strict";

import { fmtMibPair, fmtPct, fmtTemp } from "../lib/format.mjs";

test("a missing reading reads as unknown, never as zero", () => {
  for (const v of [null, undefined, NaN, "x", Infinity]) {
    assert.equal(fmtPct(v), "--", String(v));
    assert.equal(fmtTemp(v), "--", String(v));
  }
});

test("percent and temperature keep the bar's one-decimal discipline", () => {
  assert.equal(fmtPct(12.34), "12%");
  assert.equal(fmtPct(12.34, 1), "12.3%");
  assert.equal(fmtTemp(44.6), "45\u00b0C");
});

test("memory is used/total in gibibytes", () => {
  assert.equal(fmtMibPair(8192, 32000), "8.0/31G");
  assert.equal(fmtMibPair(null, 32000), "--");
  assert.equal(fmtMibPair(8192, 0), "--");
});
