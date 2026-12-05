// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The clipboard panel (ui/widget/ClipboardPanel.tsx, D-053/T067): pull-only over
// the daemon's `action("clipboard", …)`, refreshed once a second only while open.
// User actions supersede polls (each action bumps the poll generation), and copy
// success is only the daemon's own `copied === true`.
import QtQuick
import Quickshell

import "lib/clipboard.mjs" as C

PanelFrame {
    id: clipboardPanel
    panelName: "clipboard"
    panelWidth: 400
    panelHeight: 380

    property string status: "connecting"
    property var rows: []
    property string feedback: ""
    property bool opened: false
    property int listGen: 0
    property int actionGen: 0
    property int actionsInFlight: 0

    function clientReady() {
        return ShellState.core !== null && ShellState.core.connected;
    }

    function applyView(view) {
        rows = C.viewToRows(view);
        status = "ready";
    }

    function poll() {
        if (actionsInFlight > 0 || !clipboardPanel.opened || !clientReady()) return;
        const g = ++listGen;
        ShellState.core.request("clipboard", "list", null, (ok, frame) => {
            if (!clipboardPanel.opened || g !== listGen || actionsInFlight > 0) return;
            if (!ok) {
                status = "unavailable";
                return;
            }
            applyView(frame ? frame.data : null);
        });
    }

    function act(op, arg, settle) {
        feedback = "";
        if (!clientReady()) {
            feedback = "action-failed";
            return;
        }
        const g = ++actionGen;
        listGen++;
        actionsInFlight++;
        ShellState.core.request("clipboard", op, arg, (ok, frame) => {
            actionsInFlight--;
            if (!clipboardPanel.opened || g !== actionGen) return;
            if (!ok) {
                feedback = "action-failed";
                return;
            }
            applyView(frame ? frame.data : null);
            settle(frame ? frame.data : null);
        });
    }

    function copy(id) {
        act("copy", id, view => {
            feedback = view && view.copied === true ? "copied" : "not-copied";
        });
    }
    function pin(id) {
        act("pin", id, () => {});
    }
    function remove(id) {
        act("delete", id, () => {});
    }
    function wipe() {
        act("wipe", null, () => {});
    }

    onVisibleChanged: {
        if (!visible) {
            opened = false;
            refresh.stop();
            listGen++;
            actionGen++;
            return;
        }
        opened = true;
        feedback = "";
        rows = [];
        status = clientReady() ? "ready" : "connecting";
        listGen++;
        poll();
        refresh.restart();
    }

    Timer {
        id: refresh
        interval: C.CLIPBOARD_REFRESH_MS
        repeat: true
        onTriggered: clipboardPanel.poll()
    }

    Column {
        width: parent.width
        spacing: 6

        Row {
            width: parent.width
            spacing: 8
            Text {
                text: "Clipboard"
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.bold: true
            }
            Item { width: Math.max(0, parent.width - 130); height: 1 }
            Rectangle {
                width: 56
                height: 22
                radius: Theme.radius
                color: wipeArea.containsMouse ? Theme.surfaceSunken : "transparent"
                border.width: 1
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: "wipe"
                    color: Theme.danger
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
                MouseArea {
                    id: wipeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: clipboardPanel.wipe()
                }
            }
        }

        Text {
            width: parent.width
            text: clipboardPanel.feedback !== ""
                ? C.feedbackText(clipboardPanel.feedback)
                : C.clipboardStateText(clipboardPanel.status)
            color: clipboardPanel.feedback === "not-copied" || clipboardPanel.feedback === "copy-failed"
                ? Theme.danger : Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            visible: text !== ""
        }

        ListView {
            width: parent.width
            height: Math.max(60, clipboardPanel.height - 110)
            clip: true
            spacing: 2
            model: clipboardPanel.rows
            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 44
                radius: Theme.radius
                color: rowArea.containsMouse ? Theme.surfaceSunken : "transparent"

                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: clipboardPanel.copy(modelData.id)
                }

                Text {
                    anchors {
                        left: parent.left
                        leftMargin: 8
                        top: parent.top
                        topMargin: 5
                    }
                    width: parent.width - 100
                    text: modelData.preview
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    elide: Text.ElideRight
                }
                Text {
                    anchors {
                        left: parent.left
                        leftMargin: 8
                        bottom: parent.bottom
                        bottomMargin: 5
                    }
                    text: C.rowMeta(modelData) + (modelData.pinned ? " · pinned" : "")
                    color: modelData.pinned ? Theme.accent : Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }

                Row {
                    anchors {
                        right: parent.right
                        rightMargin: 6
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4
                    Rectangle {
                        width: 34
                        height: 20
                        radius: Theme.radius
                        color: pinArea.containsMouse ? Theme.surface : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: modelData.pinned ? "unpin" : "pin"
                            color: Theme.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMeta
                        }
                        MouseArea {
                            id: pinArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: ShellState.showTipAt(pinArea, modelData.pinned ? "unpin" : "pin", clipboardPanel.targetScreen)
                            onExited: ShellState.hideTip()
                            onClicked: clipboardPanel.pin(modelData.id)
                        }
                    }
                    Rectangle {
                        width: 20
                        height: 20
                        radius: Theme.radius
                        color: delArea.containsMouse ? Theme.surface : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: Theme.danger
                            font.pixelSize: Theme.fontMeta
                        }
                        MouseArea {
                            id: delArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: ShellState.showTipAt(delArea, "delete", clipboardPanel.targetScreen)
                            onExited: ShellState.hideTip()
                            onClicked: clipboardPanel.remove(modelData.id)
                        }
                    }
                }

            }
        }
    }
}
