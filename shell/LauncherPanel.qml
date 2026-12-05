// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The launcher (ui/widget/Launcher.tsx, D-050 + T064): the local app ranking is
// instant and offline; the daemon's file search is trailing-edge debounced with a
// generation guard so a slow reply cannot overwrite a fresher keystroke.
import QtQuick
import Quickshell

import "lib/launcher.mjs" as L

PanelFrame {
    id: launcherPanel
    panelName: "launcher"
    panelWidth: 420
    panelHeight: 380

    property var counts: ({})
    property string query: ""
    property var files: []
    property string fileStatus: "pending"
    property int generation: 0

    property var appsList: {
        const out = [];
        const all = DesktopEntries.applications.values;
        for (const a of all) {
            if (a.noDisplay) continue;
            out.push({ id: a.id, name: a.name, icon: a.icon ?? "" });
        }
        return out;
    }

    function countMap() {
        return new Map(Object.keys(counts).map(k => [k, counts[k]]));
    }

    property var rankedApps: L.rankApps(appsList, query, countMap())
    property string status: (ShellState.core && ShellState.core.connected) ? "ready" : "connecting"
    property string feedback: L.launcherFeedback({
        query: query,
        apps: rankedApps,
        files: files,
        status: status,
        fileStatus: fileStatus,
    })

    property var rows: {
        const out = [];
        for (const a of rankedApps) out.push({ kind: "app", id: a.id, label: a.name, meta: a.count > 0 ? `${a.count} launches` : "" });
        for (const f of files) out.push({ kind: "file", id: f.path, label: f.name, meta: f.path });
        return out;
    }

    function submit() {
        if (!ShellState.core || !ShellState.core.connected || query === "") return;
        const q = query;
        const g = ++generation;
        fileStatus = "pending";
        ShellState.core.request("launcher", "search", q, (ok, frame) => {
            if (g !== generation) return;
            if (!ok) {
                fileStatus = "failed";
                return;
            }
            files = L.fileRows(frame ? frame.data : null);
            fileStatus = "ok";
        });
    }

    onQueryChanged: {
        debounce.stop();
        if (query === "") {
            files = [];
            fileStatus = "pending";
            generation++;
            return;
        }
        if (status !== "ready") {
            fileStatus = "pending";
            return;
        }
        debounce.restart();
    }

    onStatusChanged: {
        if (status === "ready" && query !== "") submit();
    }

    onVisibleChanged: {
        if (!visible) {
            generation++;
            debounce.stop();
            return;
        }
        query = "";
        files = [];
        fileStatus = "pending";
        generation++;
        input.text = "";
        input.forceActiveFocus();
    }

    Timer {
        id: debounce
        interval: L.LAUNCHER_SEARCH_DEBOUNCE_MS
        repeat: false
        onTriggered: launcherPanel.submit()
    }

    function activate(row) {
        launcherPanel.generation++;
        if (row.kind === "app") {
            const entry = DesktopEntries.byId(row.id);
            if (entry) entry.execute();
            const next = Object.assign({}, launcherPanel.counts);
            next[row.id] = (next[row.id] ?? 0) + 1;
            launcherPanel.counts = next;
        }
        ShellState.closePanel();
    }

    // Capture seam (nested.sh T026): type a query into the panel without a keyboard.
    Component.onCompleted: ShellState.launcherHook = function (q) {
        input.text = q;
        launcherPanel.query = q;
        return true;
    }

    Column {
        width: parent.width
        spacing: 8

        Rectangle {
            width: parent.width
            height: 34
            radius: Theme.radius
            color: Theme.surfaceSunken
            border.width: 1
            border.color: input.activeFocus ? Theme.focusRing : Theme.border

            TextInput {
                id: input
                anchors {
                    fill: parent
                    leftMargin: 10
                    rightMargin: 10
                }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.fg
                selectionColor: Theme.accent
                selectedTextColor: Theme.bg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                focus: true
                clip: true
                onTextChanged: launcherPanel.query = text
                Keys.onEscapePressed: ShellState.closePanel()
            }
            Text {
                anchors {
                    left: parent.left
                    leftMargin: 10
                    verticalCenter: parent.verticalCenter
                }
                visible: input.text === ""
                text: "Search apps and files…"
                color: Theme.muted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
            }
        }

        ListView {
            width: parent.width
            height: Math.max(80, launcherPanel.height - 120)
            clip: true
            spacing: 1
            model: launcherPanel.rows
            delegate: Rectangle {
                required property var modelData
                required property int index
                width: ListView.view.width
                height: 32
                radius: Theme.radius
                color: rowArea.containsMouse ? Theme.surfaceSunken : "transparent"

                Text {
                    anchors {
                        left: parent.left
                        leftMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    width: parent.width - 150
                    text: modelData.kind === "app" ? modelData.label : "▤ " + modelData.label
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    elide: Text.ElideRight
                }
                Text {
                    anchors {
                        right: parent.right
                        rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    width: 130
                    text: modelData.meta
                    color: Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                    horizontalAlignment: Text.AlignRight
                    elide: Text.ElideLeft
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: ShellState.showTipAt(rowArea, modelData.name, launcherPanel.targetScreen)
                    onExited: ShellState.hideTip()
                    onClicked: launcherPanel.activate(modelData)
                }
            }
        }

        Text {
            width: parent.width
            text: launcherPanel.feedback
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            visible: text !== ""
        }
    }
}
