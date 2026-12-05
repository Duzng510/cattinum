// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The calendar (ui/widget/Calendar.tsx, D-055): display-only, six Monday-first
// weeks, prev/next/today. All arithmetic is in lib/calendar.mjs and tested there.
import QtQuick
import Quickshell

import "lib/calendar.mjs" as Cal

PanelFrame {
    id: calendarPanel
    panelName: "calendar"
    panelWidth: 288
    panelHeight: 300

    property var anchor: ({ year: new Date().getFullYear(), month: new Date().getMonth() + 1 })
    property var today: {
        const d = new Date();
        return { y: d.getFullYear(), m: d.getMonth() + 1, d: d.getDate() };
    }
    property var grid: Cal.monthGrid(calendarPanel.anchor, calendarPanel.today)

    function go(delta) {
        calendarPanel.anchor = Cal.shiftMonth(calendarPanel.anchor, delta);
    }
    function goToday() {
        const d = new Date();
        calendarPanel.anchor = { year: d.getFullYear(), month: d.getMonth() + 1 };
    }

    // Capture seam (nested.sh T028): navigate the open month without a click.
    Component.onCompleted: ShellState.calendarHook = function (delta) {
        calendarPanel.go(delta);
        return true;
    }

    Column {
        width: parent.width
        spacing: 6

        Row {
            width: parent.width
            spacing: 6

            Rectangle {
                width: 24
                height: 24
                radius: Theme.radius
                color: prevArea.containsMouse ? Theme.surfaceSunken : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: "‹"
                    color: Theme.fg
                    font.pixelSize: Theme.fontTitle
                }
                MouseArea {
                    id: prevArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: calendarPanel.go(-1)
                }
            }
            Rectangle {
                width: 24
                height: 24
                radius: Theme.radius
                color: nextArea.containsMouse ? Theme.surfaceSunken : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: "›"
                    color: Theme.fg
                    font.pixelSize: Theme.fontTitle
                }
                MouseArea {
                    id: nextArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: calendarPanel.go(1)
                }
            }
            Item { width: Math.max(0, parent.width - 78); height: 1 }
            Rectangle {
                width: 52
                height: 24
                radius: Theme.radius
                color: todayArea.containsMouse ? Theme.surfaceSunken : "transparent"
                border.width: 1
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: "today"
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
                MouseArea {
                    id: todayArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: calendarPanel.goToday()
                }
            }
        }

        Text {
            text: calendarPanel.grid.monthLabel
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            font.bold: true
        }

        Row {
            spacing: 0
            Repeater {
                model: Cal.WEEKDAY_LABELS
                delegate: Text {
                    required property var modelData
                    width: (calendarPanel.width - 2 * Theme.pad) / 7
                    text: modelData
                    color: Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                    horizontalAlignment: Text.AlignHCenter
                }
            }
        }

        Repeater {
            model: calendarPanel.grid.weeks
            delegate: Row {
                required property var modelData
                spacing: 0
                Repeater {
                    model: modelData
                    delegate: Rectangle {
                        required property var modelData
                        width: (calendarPanel.width - 2 * Theme.pad) / 7
                        height: 26
                        radius: Theme.radius
                        color: modelData.isToday ? Theme.accent : "transparent"
                        Text {
                            anchors.centerIn: parent
                            text: modelData.day
                            color: modelData.isToday ? Theme.bg
                                : (modelData.inMonth ? Theme.fg : Theme.muted)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontBody
                            font.bold: modelData.isToday
                        }
                    }
                }
            }
        }
    }
}
