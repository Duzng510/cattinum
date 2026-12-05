// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Pure protocol-1 client logic: framing, envelope parsing, reconnect backoff.
// No Qt, no globals, so `node --test shell/test/` proves it without a session.

export const PROTO = 1;

export function helloLine() {
  return JSON.stringify({ hello: PROTO, min: PROTO, max: PROTO });
}

export function leaseLine(feed, intervalMs) {
  const frame = { lease: String(feed) };
  if (intervalMs !== undefined && intervalMs !== null) {
    frame.interval = intervalMs;
  }
  return JSON.stringify(frame);
}

export function releaseLine(feed) {
  return JSON.stringify({ release: String(feed) });
}

export function actionLine(feed, op, arg) {
  const frame = { action: String(feed), op: String(op) };
  if (arg !== undefined) {
    frame.arg = arg;
  }
  return JSON.stringify(frame);
}

// One line in, one classified frame out. The daemon answers every frame with
// an `{ok, data}` or `{ok:false, error}` object and pushes samples as
// `{event, data}`; anything else is a protocol violation the caller counts.
export function parseLine(line) {
  const text = String(line ?? "").trim();
  if (text === "") {
    return null;
  }
  let frame;
  try {
    frame = JSON.parse(text);
  } catch (err) {
    return { kind: "bad", reason: "not json" };
  }
  if (frame === null || typeof frame !== "object" || Array.isArray(frame)) {
    return { kind: "bad", reason: "not an object" };
  }
  if (typeof frame.event === "string") {
    return { kind: "event", event: frame.event, data: frame.data ?? null };
  }
  if (typeof frame.ok === "boolean") {
    return { kind: "reply", ok: frame.ok, frame };
  }
  return { kind: "bad", reason: "unrecognised frame" };
}

// A failed connection must not spin: 250 ms doubling to a 4 s ceiling.
export function backoffMs(attempt) {
  const n = Math.max(0, Math.floor(Number(attempt) || 0));
  return Math.min(4000, 250 * 2 ** Math.min(n, 5));
}
