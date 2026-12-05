// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The screenshot region picker (ui/widget/ScreenSelect.tsx, D-052): a full-screen
// overlay, drag to select whole pixels, Escape cancels. grim runs from a validated
// argv (no shell); the output path is built by lib/screenshot.mjs in the pinned zone.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import "lib/screenshot.mjs" as Shot

PanelWindow {
    id: shot
    required property var targetScreen

    screen: shot.targetScreen
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    color: "transparent"
    focusable: true
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.panel === "screenshot" && ShellState.panelScreen === shot.targetScreen

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-screenshot"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property var dragFrom: null
    property var sel: null
    property var grimArgv: null
    property string pendingName: ""

    function reset() {
        dragFrom = null;
        sel = null;
        canvas.requestPaint();
    }

    onVisibleChanged: if (!visible) shot.reset()

    function capture() {
        const rect = shot.sel;
        if (!Shot.validRect(rect)) {
            ShellState.closePanel();
            return false;
        }
        const env = { XDG_DATA_HOME: Quickshell.env("XDG_DATA_HOME"), HOME: Quickshell.env("HOME") };
        const path = Shot.shotPath(env, Shot.stampOf(new Date()));
        const args = path ? Shot.grimArgs(rect, path) : null;
        if (!args) {
            ShellState.closePanel();
            return false;
        }
        shot.grimArgv = args;
        shot.pendingName = path.slice(path.lastIndexOf("/") + 1);
        mkdirProcess.command = ["mkdir", "-p", Shot.screenshotsDir(env)];
        mkdirProcess.running = true;
        ShellState.closePanel();
        return true;
    }

    // Capture seam (nested.sh T027): place the band, then release it, because no
    // pointer event can be injected on this machine. Only the file's own name is
    // logged, never the directory it lives in (L6).
    Component.onCompleted: ShellState.screenshotHook = {
        select: function (rect) {
            if (!Shot.validRect(rect)) return false;
            shot.dragFrom = null;
            shot.sel = rect;
            canvas.requestPaint();
            return true;
        },
        capture: function () {
            return shot.capture();
        },
    }

    Process {
        id: mkdirProcess
        onExited: {
            if (shot.grimArgv && shot.grimArgv.length > 0) {
                grimProcess.command = shot.grimArgv;
                grimProcess.running = true;
                console.log("cattinum shot: captured " + shot.pendingName);
                shot.grimArgv = null;
            }
        }
    }
    Process {
        id: grimProcess
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            ctx.fillStyle = "rgba(0, 0, 0, " + Theme.selectDimAlpha + ")";
            const s = shot.sel;
            if (!s || !Shot.validRect(s)) {
                ctx.fillRect(0, 0, width, height);
                return;
            }
            ctx.fillRect(0, 0, width, s.y);
            ctx.fillRect(0, s.y + s.h, width, height - (s.y + s.h));
            ctx.fillRect(0, s.y, s.x, s.h);
            ctx.fillRect(s.x + s.w, s.y, width - (s.x + s.w), s.h);
            ctx.strokeStyle = Theme.accent;
            ctx.lineWidth = 1;
            ctx.strokeRect(s.x + 0.5, s.y + 0.5, s.w - 1, s.h - 1);
            ctx.fillStyle = Theme.fg;
            ctx.font = Theme.fontMeta + "px " + Theme.fontFamily;
            ctx.fillText(s.w + " × " + s.h, s.x + 4, Math.max(12, s.y - 6));
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: ShellState.closePanel()

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.CrossCursor
            onPressed: mouse => {
                shot.dragFrom = { x: mouse.x, y: mouse.y };
                shot.sel = Shot.selectionFromDrag(shot.dragFrom, shot.dragFrom);
                canvas.requestPaint();
            }
            onPositionChanged: mouse => {
                if (!pressed || !shot.dragFrom) return;
                shot.sel = Shot.selectionFromDrag(shot.dragFrom, { x: mouse.x, y: mouse.y });
                canvas.requestPaint();
            }
            onReleased: {
                shot.capture();
            }
        }
    }
}
