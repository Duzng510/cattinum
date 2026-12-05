// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The system panel (ui/widget/SysPanel.tsx, T048/T059): the daemon's `sysinfo`
// stream formatted into five rows plus two 24-sample charts. History is collected
// only while the panel is visible — the daemon's lease is session-wide, but a
// closed panel has nothing to draw, and trimming keeps a long session bounded.
import QtQuick
import Quickshell

import "lib/syspanel.mjs" as Sys

PanelFrame {
    id: sysPanel
    panelName: "syspanel"
    panelWidth: 264
    panelHeight: 312

    property var history: []

    function pushSample(data) {
        const s = Sys.parseSample(data);
        if (s === null) return;
        history = Sys.trim(history.concat([s]), Sys.CAPACITY);
    }

    onVisibleChanged: {
        if (!visible) history = [];
    }

    Connections {
        target: ShellState.core
        function onEvent(name, data) {
            if (name === "sysinfo" && sysPanel.visible) sysPanel.pushSample(data);
        }
    }

    readonly property var latest: history.length > 0 ? history[history.length - 1] : null
    readonly property var cpuPts: Sys.chartPoints(Sys.cpuSeries(history), Sys.CAPACITY, Theme.chartWidth, Theme.chartHeight)
    readonly property var memPts: Sys.chartPoints(Sys.memSeries(history), Sys.CAPACITY, Theme.chartWidth, Theme.chartHeight)

    component StatRow: Item {
        property string label: ""
        property string value: ""
        width: sysPanel.width - 2 * Theme.pad
        height: 18
        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - valueText.implicitWidth - 8
            text: parent.label
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            elide: Text.ElideRight
        }
        Text {
            id: valueText
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: parent.value
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontBody
        }
    }

    component Chart: Item {
        property var points: []
        property color tone: Theme.accent
        width: Theme.chartWidth
        height: Theme.chartHeight

        Rectangle {
            anchors.fill: parent
            color: Theme.surfaceSunken
            radius: 3
        }
        Repeater {
            model: points
            delegate: Rectangle {
                required property var modelData
                visible: modelData.y !== null
                x: modelData.x
                y: modelData.y === null ? 0 : modelData.y
                width: Theme.chartBarWidth
                height: modelData.y === null ? 0 : parent.height - modelData.y
                color: parent.tone
            }
        }
    }

    Column {
        width: parent.width
        spacing: 6

        Item {
            width: parent.width
            height: 18
            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "System"
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.bold: true
            }
            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 6
                height: 6
                radius: 3
                color: sysPanel.latest ? Theme.success : Theme.muted
            }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                hoverEnabled: true
                onEntered: ShellState.showTipAt(sysPanel, Sys.sysStatusTooltip(sysPanel.latest !== null), sysPanel.targetScreen)
                onExited: ShellState.hideTip()
            }
        }

        StatRow {
            label: "CPU"
            value: Sys.fmtPct(sysPanel.latest ? sysPanel.latest.cpuPct : null)
        }
        StatRow {
            label: "Memory"
            value: sysPanel.latest
                ? Sys.fmtMiB(sysPanel.latest.memUsedMib) + " / " + Sys.fmtMiB(sysPanel.latest.memTotalMib)
                : Sys.NA
        }
        StatRow {
            label: "Temperature"
            value: Sys.fmtTemp(sysPanel.latest ? sysPanel.latest.tempC : null)
        }
        StatRow {
            label: "Disk"
            value: sysPanel.latest
                ? Sys.fmtPct(sysPanel.latest.diskUsedPct) + " · " + Sys.fmtGiB(sysPanel.latest.diskFreeGib) + " free"
                : Sys.NA
        }
        StatRow {
            label: "Network"
            value: sysPanel.latest
                ? "↓ " + Sys.fmtRate(sysPanel.latest.netDownBps) + "   ↑ " + Sys.fmtRate(sysPanel.latest.netUpBps)
                : Sys.NA
        }

        Text {
            text: "CPU · last " + Sys.CAPACITY + " samples"
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
        }
        Chart { points: sysPanel.cpuPts; tone: Theme.accent }
        Text {
            text: "Memory"
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
        }
        Chart { points: sysPanel.memPts; tone: Theme.info }
    }
}
