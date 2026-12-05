// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The bar's only data mouth. These strings are the wire, so each one is
// pinned: a stray space or a renamed key breaks the handshake against the
// Rust daemon, not the test.

import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import {
  PROTO,
  actionLine,
  backoffMs,
  helloLine,
  leaseLine,
  parseLine,
  releaseLine,
} from "../lib/protocol.mjs";

// The Rust half (`crates/cattinum-core/tests/contract.rs`) asserts the daemon
// parses this same file; reading it here is what keeps the two sides one source.
const contract = JSON.parse(
  readFileSync(new URL("../../tests/fixtures/contract.json", import.meta.url), "utf8"),
);

test("the shared fixture agrees with the shell's protocol", () => {
  assert.equal(contract.proto, PROTO);
  assert.equal(contract.event_field, "event");
  assert.equal(contract.lease_floor_ms, 100);
  const core = readFileSync(new URL("../Core.qml", import.meta.url), "utf8");
  const declared = Number(core.match(/sysinfoIntervalMs:\s*(\d+)/)[1]);
  assert.equal(contract.lease_default_ms, declared, "Core.qml must lease at the fixture default");
});

test("hello names the same protocol the daemon speaks", () => {
  assert.equal(PROTO, 1);
  assert.equal(helloLine(), '{"hello":1,"min":1,"max":1}');
});

test("lease carries the feed and only a given interval", () => {
  assert.deepEqual(JSON.parse(leaseLine("sysinfo")), { lease: "sysinfo" });
  assert.deepEqual(JSON.parse(leaseLine("sysinfo", 1000)), {
    lease: "sysinfo",
    interval: 1000,
  });
});

test("release and action keep the daemon's field names", () => {
  assert.deepEqual(JSON.parse(releaseLine("sysinfo")), { release: "sysinfo" });
  assert.deepEqual(JSON.parse(actionLine("clipboard", "copy", "hi")), {
    action: "clipboard",
    op: "copy",
    arg: "hi",
  });
});

test("a hello reply is a reply, and its data names the feeds", () => {
  const line = '{"ok":true,"data":{"proto":1,"feeds":["sysinfo","clipboard"]}}';
  const f = parseLine(line);
  assert.equal(f.kind, "reply");
  assert.equal(f.ok, true);
  assert.deepEqual(f.frame.data.feeds, ["sysinfo", "clipboard"]);
});

test("an error reply stays an error, never a success", () => {
  const f = parseLine('{"ok":false,"error":{"code":"bad_json","msg":"x"}}');
  assert.equal(f.kind, "reply");
  assert.equal(f.ok, false);
  assert.equal(f.frame.error.code, "bad_json");
});

test("a pushed sample is an event with its data attached", () => {
  const f = parseLine('{"event":"sysinfo","data":{"cpu_pct":12.5}}');
  assert.equal(f.kind, "event");
  assert.equal(f.event, "sysinfo");
  assert.equal(f.data.cpu_pct, 12.5);
});

test("blank lines are skipped, garbage is counted, nothing throws", () => {
  assert.equal(parseLine(""), null);
  assert.equal(parseLine("   "), null);
  for (const bad of ["not json", "[]", "3", '"x"', '{"neither":1}']) {
    const f = parseLine(bad);
    assert.equal(f.kind, "bad", bad);
  }
});

test("backoff doubles to a ceiling instead of spinning", () => {
  assert.equal(backoffMs(0), 250);
  assert.equal(backoffMs(1), 500);
  assert.equal(backoffMs(2), 1000);
  assert.equal(backoffMs(10), 4000);
  assert.equal(backoffMs(-3), 250);
});
