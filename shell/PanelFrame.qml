// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The one frame every popup shares: a right-anchored overlay under the bar, one
// open panel at a time (ShellState.panel + ShellState.panelScreen), Escape closes, content
// is a FocusScope so text panels can take keys. `centered` gives the runner the
// AGS placement (a card in the middle of the screen) without a second frame type.
// The enter ramp is the T071 motion (140 ms fade + 6 px rise, zero under reduced
// motion); panels deliberately have no exit ramp (D-042) — closing unmaps at once.
import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: frame
    required property var targetScreen
    property string panelName: ""
    property bool centered: false
    property int panelWidth: 320
    property int panelHeight: 400
    default property alias content: host.data

    screen: frame.targetScreen
    anchors {
        top: true
        right: !frame.centered
        left: frame.centered
        bottom: frame.centered
    }
    margins.top: frame.centered ? 0 : Theme.barHeight + Theme.panelGap
    margins.right: frame.centered ? 0 : Theme.pad
    implicitWidth: frame.centered ? screen.width : panelWidth
    implicitHeight: frame.centered ? screen.height : panelHeight
    color: "transparent"
    focusable: true
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.panel === frame.panelName && ShellState.panelScreen === frame.targetScreen

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-" + frame.panelName

    Rectangle {
        id: card
        x: frame.centered ? (parent.width - width) / 2 : 0
        y: frame.centered ? (parent.height - height) / 2 : 0
        width: frame.centered ? frame.panelWidth : parent.width
        height: frame.centered ? frame.panelHeight : parent.height
        radius: Theme.radiusCard
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        opacity: frame.visible ? 1 : 0
        Behavior on opacity {
            NumberAnimation { duration: Theme.enterMs; easing.type: Easing.OutCubic }
        }
        transform: Translate {
            y: frame.visible ? 0 : (Theme.reducedMotion ? 0 : 6)
            Behavior on y {
                NumberAnimation { duration: Theme.enterMs; easing.type: Easing.OutCubic }
            }
        }

        FocusScope {
            id: host
            anchors.fill: parent
            anchors.margins: Theme.pad
            focus: true
            Keys.onEscapePressed: ShellState.closePanel()
        }
    }
}
