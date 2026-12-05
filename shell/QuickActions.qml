// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Quick actions (ui/widget/QuickActions.tsx, T061): four tiles over live Quickshell
// toggles. Wi-Fi and Bluetooth write through their service objects; the power tile
// cycles PowerProfiles; DND is inert because Quickshell's NotificationServer has no
// do-not-disturb property (documented divergence, not a silent no-op).
import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower

import "lib/quickactions.mjs" as QA

PanelFrame {
    id: qaPanel
    panelName: "quickactions"
    panelWidth: 320
    panelHeight: 176

    // Measured from the qmltypes enum order: PowerSaver = 0, Balanced = 1,
    // Performance = 2 (same order as PROFILE_ORDER).
    function profileName(v) {
        return v === PowerProfiles.PowerSaver ? "power-saver"
            : v === PowerProfiles.Performance ? "performance" : "balanced";
    }

    property var tiles: QA.quickActionTiles({
        wifiEnabled: Networking.wifiEnabled,
        wifiHardware: Networking.wifiHardwareEnabled,
        btAvailable: Bluetooth.adapters.values.length > 0,
        btEnabled: Bluetooth.defaultAdapter !== null && Bluetooth.defaultAdapter.enabled,
        profile: qaPanel.profileName(PowerProfiles.profile),
    })

    function activate(id) {
        if (id === "wifi" && Networking.wifiHardwareEnabled) {
            Networking.wifiEnabled = !Networking.wifiEnabled;
        } else if (id === "bluetooth" && Bluetooth.defaultAdapter !== null) {
            Bluetooth.defaultAdapter.enabled = !Bluetooth.defaultAdapter.enabled;
        } else if (id === "power") {
            const next = QA.nextProfile(qaPanel.profileName(PowerProfiles.profile));
            PowerProfiles.profile = next === "power-saver" ? PowerProfiles.PowerSaver
                : next === "performance" ? PowerProfiles.Performance : PowerProfiles.Balanced;
        }
    }

    Column {
        width: parent.width
        spacing: 8

        Text {
            text: "Quick actions"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            font.bold: true
        }

        Grid {
            width: parent.width
            columns: 2
            spacing: Theme.gap
            columnSpacing: Theme.gap

            Repeater {
                model: qaPanel.tiles
                delegate: Rectangle {
                    required property var modelData
                    width: (qaPanel.width - 2 * Theme.pad - Theme.gap) / 2
                    height: 48
                    radius: Theme.radiusCard
                    color: modelData.active ? Theme.surface
                        : (tileArea.containsMouse && modelData.enabled ? Theme.surfaceSunken : "transparent")
                    Behavior on color { ColorAnimation { duration: Theme.hoverMs } }
                    border.width: 1
                    border.color: modelData.active ? Theme.accent : Theme.border
                    opacity: modelData.enabled ? 1 : 0.5

                    Column {
                        anchors.centerIn: parent
                        spacing: 1
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: modelData.label
                            color: Theme.fg
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: modelData.value
                            color: modelData.active ? Theme.accent : Theme.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMeta
                        }
                    }
                    MouseArea {
                        id: tileArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: modelData.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onEntered: ShellState.showTipAt(tileArea, QA.tileTooltip(modelData), qaPanel.targetScreen)
                        onExited: ShellState.hideTip()
                        onClicked: if (modelData.enabled) qaPanel.activate(modelData.id)
                    }
                }
            }
        }
    }
}
