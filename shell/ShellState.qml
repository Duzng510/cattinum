// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The shell's one shared window: which popup is open (and on which screen) and
// the OSD's show/hide deadline. The bar and every overlay read this, so opening
// the calendar from one monitor cannot leave a panel visible on another.
pragma Singleton
import QtQuick
import Quickshell

import "lib/osd.mjs" as Osd
import "lib/screenshot.mjs" as Shot

QtObject {
    id: state

    // Assigned by shell.qml once the Core scope exists.
    property var core: null

    // "" = no popup. Values: media, network, calendar, launcher, clipboard, overview.
    property string panel: ""
    property var panelScreen: null

    // The roster `qs ipc call cattinum panels` answers with, so a measurement
    // scene never cycles a list that drifted from the shell (nested.sh).
    readonly property var panelNames: [
        "syspanel", "quickactions", "network", "media", "launcher",
        "calendar", "runner", "screenshot", "clipboard", "overview",
    ]

    function openPanel(name, screen) {
        state.hideTip();
        state.closeTrayMenus();
        if (state.panel !== name || state.panelScreen !== screen) {
            if (state.panel !== "") console.log("cattinum panel: close " + state.panel);
            console.log("cattinum panel: open " + name);
        }
        panelScreen = screen;
        panel = name;
    }
    function closePanel() {
        if (state.panel !== "") console.log("cattinum panel: close " + state.panel);
        panel = "";
        panelScreen = null;
    }
    function togglePanel(name, screen) {
        if (panel === name && panelScreen === screen) closePanel();
        else openPanel(name, screen);
    }

    // One tooltip surface for the whole session (the AGS bar used GTK tooltips,
    // which QML does not have). Coordinates are window-local: bar and dock layer
    // surfaces share the screen origin, so `mapToItem(null, …)` values line up.
    property string tipText: ""
    property real tipX: 0
    property real tipY: 0
    property var tipScreen: null

    function showTip(text, x, y, screen) {
        if (!text) return;
        tipText = text;
        tipX = x;
        tipY = y;
        tipScreen = screen;
    }
    // Anchor under the middle of `item` (the bar's style). Panels and dock that
    // need a different anchor call `showTip` directly.
    function showTipAt(item, text, screen) {
        if (!text || !item) return;
        const p = item.mapToItem(null, item.width / 2, item.height);
        state.showTip(text, p.x, p.y, screen);
    }
    function hideTip() {
        tipText = "";
        tipScreen = null;
    }

    // At most one tray menu open: the bar registers its QsMenuAnchor on
    // open and clears it on close, and opening any panel pops it back down.
    property var trayMenu: null

    function registerTrayMenu(owner) {
        if (state.trayMenu && state.trayMenu !== owner) state.trayMenu.close();
        state.trayMenu = owner;
    }
    function clearTrayMenu(owner) {
        if (state.trayMenu === owner) state.trayMenu = null;
    }
    function closeTrayMenus() {
        if (state.trayMenu) state.trayMenu.close();
        state.trayMenu = null;
    }

    // Capture doors for `tools/nested.sh`, the Quickshell equivalent of the AGS
    // request seams: each panel registers the real widget's function on mount and
    // the IPC handler answers only through it. No door exists unless a surface
    // mounted it, so a typo in the harness fails loud instead of returning ok.
    property var launcherHook: null
    property var calendarHook: null
    property var runnerHook: null
    property var screenshotHook: null
    property var trayHook: null

    function requestLauncher(query) {
        if (!state.launcherHook) return "no launcher panel registered";
        return state.launcherHook(query) ? "searched " + (query || "(cleared)") : "launcher refused";
    }
    function requestCalendar(raw) {
        if (!state.calendarHook) return "no calendar panel registered";
        const delta = Number(raw);
        if (!Number.isInteger(delta)) return "calendar refused";
        return state.calendarHook(delta)
            ? "shifted " + (delta >= 0 ? "+" : "") + delta : "calendar refused";
    }
    function requestRunner(input) {
        if (!state.runnerHook) return "no runner panel registered";
        return state.runnerHook(input);
    }
    function requestScreenshot(argv) {
        if (!state.screenshotHook) return "no screenshot panel registered";
        const parts = String(argv ?? "").trim().split(/\s+/);
        if (parts[0] === "capture") {
            return state.screenshotHook.capture() ? "captured" : "capture refused";
        }
        if (parts[0] !== "rect") {
            return "usage: screenshot rect <x> <y> <w> <h> | capture";
        }
        const rect = {
            x: Number(parts[1]), y: Number(parts[2]),
            w: Number(parts[3]), h: Number(parts[4]),
        };
        if (!Shot.validRect(rect)) return "bad rect";
        return state.screenshotHook.select(rect)
            ? "selected " + rect.w + "x" + rect.h + "+" + rect.x + "+" + rect.y
            : "selection refused";
    }
    function requestTrayMenu(raw) {
        if (!state.trayHook) return "no tray mounted";
        const id = String(raw ?? "").trim();
        if (!id) return "tray refused";
        const n = state.trayHook(id);
        return n > 0 ? "tray menu " + n : "tray empty";
    }

    property bool osdVisible: false
    property var osdView: null

    function showOsd(view) {
        if (!view) return;
        osdView = view;
        osdVisible = true;
        state.osdTimer.restart();
    }
    function hideOsdNow() {
        state.osdTimer.stop();
        osdVisible = false;
    }

    // A child object cannot be assigned to a QtObject singleton (no default
    // property), so the deadline timer lives in a typed property.
    property Timer osdTimer: Timer {
        interval: Osd.OSD_HIDE_MS
        repeat: false
        onTriggered: state.osdVisible = false
    }
}
