// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The daemon client every widget shares: one socket, one parser, one handshake.
// Framing, envelope classification and backoff live in the pure `lib/protocol.mjs`
// so `node --test shell/test/` proves them without a compositor; this file wires
// those pure functions to a real Qt socket and exposes the latest `sysinfo` sample.
import QtQuick
import Quickshell
import Quickshell.Io

import "lib/protocol.mjs" as Proto

Scope {
    id: core

    // Mirrors the daemon's own derivation (crates/cattinum-core/src/main.rs): an
    // explicit override, else $XDG_RUNTIME_DIR/cattinum, else /tmp/cattinum.
    readonly property string runtimeDir: {
        const explicit = Quickshell.env("CATTINUM_RUNTIME_DIR");
        if (explicit) return explicit;
        const xdg = Quickshell.env("XDG_RUNTIME_DIR");
        return (xdg && xdg.length > 0 ? xdg : "/tmp") + "/cattinum";
    }
    readonly property string socketPath: runtimeDir + "/core.sock"

    // The newest `sysinfo` payload, or null before the first sample. Raw numbers:
    // display formatting belongs to the widget, never to the transport.
    property var sample: null
    property bool connected: false
    property string lastError: ""
    property int attempts: 0
    property int sysinfoIntervalMs: 2000
    property bool loggedDown: false

    // Pushed samples (e.g. the sysinfo tick) are broadcast here; widgets that pull
    // through `request` never need to parse frames themselves.
    signal event(string name, var data)
    // Replies arrive in request order (protocol.rs answers one frame per request),
    // so the queue position is the match — never a client-invented id.
    property var waiters: []

    function request(feed, op, arg, cb) {
        if (!sendLine(Proto.actionLine(feed, op, arg))) {
            cb(false, null);
            return false;
        }
        waiters.push(cb);
        return true;
    }

    function failWaiters() {
        const pending = waiters;
        waiters = [];
        for (let i = 0; i < pending.length; i++) {
            pending[i](false, null);
        }
    }

    function sendLine(line) {
        if (!sock.connected) {
            return false;
        }
        sock.write(line + "\n");
        sock.flush();
        return true;
    }

    // hello, then one lease: the daemon samples nothing for a feed nobody leased.
    // The hello reply is also the handshake witness the capture harness reads.
    function handshake() {
        if (!sendLine(Proto.helloLine())) {
            return;
        }
        waiters.push(function (ok, frame) {
            const feeds = ok && frame && frame.feeds ? frame.feeds.join(",") : "?";
            const proto = ok && frame ? frame.proto : "?";
            console.log("cattinum core: proto=" + proto + " feeds=" + feeds);
        });
        sendLine(Proto.leaseLine("sysinfo", sysinfoIntervalMs));
    }

    function onLine(line) {
        const frame = Proto.parseLine(line);
        if (frame === null) {
            return;
        }
        if (frame.kind === "event") {
            if (frame.event === "sysinfo") {
                sample = frame.data;
                lastError = "";
            }
            event(frame.event, frame.data);
            return;
        }
        if (frame.kind === "bad") {
            lastError = frame.reason;
            return;
        }
        const waiter = waiters.length > 0 ? waiters.shift() : null;
        if (waiter) {
            waiter(frame.ok, frame.frame);
        }
        // A reply the daemon refused is diagnosable; one it accepted is silent.
        if (frame.kind === "reply" && !frame.ok) {
            const e = frame.frame && frame.frame.error ? frame.frame.error : {};
            lastError = (e.code || "error") + (e.msg ? ": " + e.msg : "");
        }
    }

    Socket {
        id: sock
        path: core.socketPath
        parser: SplitParser {
            splitMarker: "\n"
            onRead: function (line) { core.onLine(line); }
        }
        // Quickshell's Socket only signals connectionStateChanged; the edge is
        // read off the `connected` property.
        onConnectionStateChanged: {
            if (sock.connected) {
                core.connected = true;
                core.attempts = 0;
                core.lastError = "";
                core.loggedDown = false;
                core.handshake();
            } else {
                core.connected = false;
                core.sample = null;
                if (!core.loggedDown) {
                    console.log("cattinum core: unavailable (" + (core.lastError || "socket closed") + ")");
                    core.loggedDown = true;
                }
                core.failWaiters();
                retry.restart();
            }
        }
        onError: function (error) {
            core.connected = false;
            core.lastError = "socket error " + error;
            if (!core.loggedDown) {
                console.log("cattinum core: unavailable (" + core.lastError + ")");
                core.loggedDown = true;
            }
            core.failWaiters();
            retry.restart();
        }
        // Quickshell's Socket does not dial on construction and does not emit an
        // initial state change, so boot must open the first connection itself.
        Component.onCompleted: connected = true
    }

    // 250 ms doubling to a 4 s ceiling: a daemon that is not up yet must not spin.
    Timer {
        id: retry
        interval: Proto.backoffMs(core.attempts)
        repeat: false
        onTriggered: {
            core.attempts += 1;
            sock.connected = true;
        }
    }
}
