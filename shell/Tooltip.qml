// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The session's one tooltip surface, per screen. The AGS bar got tooltips from
// GTK; here every hoverable cell calls ShellState.showTip with its own
// window-local anchor and this overlay draws the plate, flipping above the
// anchor when it would run off the bottom (dock). The window mask is empty, so
// the overlay never intercepts pointer input from the cells that spawned it.
import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: tip
    required property var targetScreen

    screen: tip.targetScreen
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.tipText !== "" && ShellState.tipScreen === tip.targetScreen

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-tooltip"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    Rectangle {
        id: card
        property bool above: ShellState.tipY + 6 + height > tip.height - 4
        x: Math.max(4, Math.min(ShellState.tipX - width / 2, tip.width - width - 4))
        y: above ? ShellState.tipY - height - 6 : ShellState.tipY + 6
        width: label.implicitWidth + 2 * Theme.pad
        height: label.implicitHeight + 8
        radius: Theme.radius
        color: Theme.surfaceSunken
        border.width: 1
        border.color: Theme.border

        Text {
            id: label
            anchors.centerIn: parent
            text: ShellState.tipText
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
        }
    }
}
