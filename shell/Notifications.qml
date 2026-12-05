// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The per-screen notification stack. Quickshell's NotificationServer owns
// org.freedesktop.Notifications and the cards; this surface only paints what the
// server tracks, newest first, and lets a card expire itself on its own timeout
// (negative = never, which the server keeps resident).
import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: board
    required property var targetScreen

    screen: board.targetScreen

    anchors {
        top: true
        left: true
        right: true
    }
    margins.top: Theme.pad
    implicitHeight: cards.implicitHeight + 2 * Theme.pad
    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore
    visible: Notifyd.cards.length > 0

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-notifications"

    property var cardsModel: Notifyd.cards

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(360, parent.width - 32)
        implicitHeight: cards.implicitHeight + 2 * Theme.pad
        radius: Theme.radiusCard
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            id: cards
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: Theme.pad
            }
            spacing: 6

            Repeater {
                model: board.cardsModel
                delegate: Rectangle {
                    required property var modelData
                    width: parent.width
                    height: cardText.implicitHeight + 2 * Theme.pad
                    radius: Theme.radius
                    color: Theme.surfaceSunken

                    Rectangle {
                        width: 3
                        height: parent.height
                        radius: 1
                        color: modelData.urgency >= 2 ? Theme.danger
                            : (modelData.urgency <= 0 ? Theme.muted : Theme.info)
                    }

                    Column {
                        id: cardText
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            leftMargin: Theme.pad + 4
                            rightMargin: 28
                            topMargin: Theme.pad
                        }
                        spacing: 2

                        Row {
                            spacing: 6
                            Text {
                                text: modelData.summary
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontBody
                                font.bold: true
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, cardText.width)
                            }
                            Text {
                                text: modelData.appName ?? ""
                                color: Theme.muted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMeta
                            }
                        }
                        Text {
                            text: modelData.body
                            color: Theme.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontMeta
                            width: cardText.width
                            wrapMode: Text.Wrap
                            visible: text !== ""
                            maximumLineCount: 6
                            elide: Text.ElideRight
                        }
                        Row {
                            spacing: 6
                            visible: modelData.actions.length > 0
                            Repeater {
                                model: modelData.actions
                                delegate: Rectangle {
                                    required property var modelData
                                    height: 20
                                    width: actionLabel.implicitWidth + 14
                                    radius: Theme.radius
                                    color: actionArea.containsMouse ? Theme.surface : "transparent"
                                    border.width: 1
                                    border.color: Theme.border
                                    Text {
                                        id: actionLabel
                                        anchors.centerIn: parent
                                        text: modelData.text
                                        color: Theme.fg
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fontMeta
                                    }
                                    MouseArea {
                                        id: actionArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: modelData.invoke()
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        anchors {
                            right: parent.right
                            rightMargin: Theme.pad
                            top: parent.top
                            topMargin: 6
                        }
                        text: "×"
                        color: Theme.muted
                        font.pixelSize: Theme.fontBody
                    }
                    MouseArea {
                        anchors {
                            right: parent.right
                            top: parent.top
                        }
                        width: 24
                        height: 24
                        cursorShape: Qt.PointingHandCursor
                        onClicked: modelData.dismiss()
                    }

                    Timer {
                        running: modelData.expireTimeout > 0
                        interval: modelData.expireTimeout
                        onTriggered: modelData.expire()
                    }
                }
            }
        }
    }
}
