// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The network panel (ui/widget/Network.tsx, D-043): list + radio toggle only, no
// connect and no passphrase field. The five states come from lib/networkpanel.mjs;
// this file maps Quickshell's Networking model to its plain input shape.
import QtQuick
import Quickshell
import Quickshell.Networking

import "lib/networkpanel.mjs" as Net

PanelFrame {
    id: networkPanel
    panelName: "network"
    panelWidth: 300
    panelHeight: 340

    property var wifiDevice: {
        const devs = Networking.devices.values;
        for (const d of devs) if (d.type === 1) return d;
        return null;
    }
    property bool scanning: false
    property var snap: ({
        available: networkPanel.wifiDevice !== null,
        enabled: Networking.wifiEnabled,
        scanning: networkPanel.scanning,
        rows: Net.networkRows({
            available: networkPanel.wifiDevice !== null,
            enabled: Networking.wifiEnabled,
            scanning: networkPanel.scanning,
            accessPoints: networkPanel.wifiDevice && networkPanel.wifiDevice.networks
                ? networkPanel.wifiDevice.networks.values.map(n => ({
                      ssid: n.name ?? "",
                      strength: n.signalStrength,
                      active: n.connected,
                  }))
                : [],
        }),
    })
    property string state: Net.networkState(snap)

    Timer {
        interval: 1000
        repeat: true
        running: networkPanel.visible
        onTriggered: networkPanel.scanning = networkPanel.wifiDevice ? networkPanel.wifiDevice.scannerEnabled : false
    }

    Column {
        width: parent.width
        spacing: 8

        Row {
            width: parent.width
            spacing: 8
            Text {
                text: "Network"
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontTitle
                font.bold: true
            }
            Item { width: Math.max(0, parent.width - 160); height: 1 }
            Rectangle {
                width: 92
                height: 24
                radius: Theme.radius
                color: radioArea.containsMouse ? Theme.surfaceSunken : "transparent"
                border.width: 1
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: Net.radioLabel(networkPanel.snap)
                    color: Net.radioSensitive(networkPanel.snap) ? Theme.fg : Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
                MouseArea {
                    id: radioArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: Net.radioSensitive(networkPanel.snap)
                    onClicked: Networking.wifiEnabled = !Networking.wifiEnabled
                }
            }
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: Net.networkStateText(networkPanel.state)
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            wrapMode: Text.Wrap
        }

        ListView {
            width: parent.width
            height: Math.max(60, networkPanel.height - 130)
            clip: true
            spacing: 2
            model: networkPanel.snap.rows
            delegate: Rectangle {
                required property var modelData
                width: ListView.view.width
                height: 34
                radius: Theme.radius
                color: rowArea.containsMouse ? Theme.surfaceSunken : "transparent"

                Text {
                    anchors {
                        left: parent.left
                        leftMargin: 6
                        verticalCenter: parent.verticalCenter
                    }
                    text: modelData.ssid
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                    width: parent.width - 110
                    elide: Text.ElideRight
                }
                Text {
                    anchors {
                        right: parent.right
                        rightMargin: 6
                        verticalCenter: parent.verticalCenter
                    }
                    text: Net.strengthText(modelData)
                    color: modelData.connected ? Theme.accent : Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (networkPanel.wifiDevice) networkPanel.wifiDevice.scannerEnabled = true
                }
            }
        }
    }
}
