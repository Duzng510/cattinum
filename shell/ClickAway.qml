// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Click-away for panels, one per screen: a transparent sheet under the bar's
// lower edge that exists only while a panel is open. Panels are their own small
// layer surfaces, so nothing else receives the click that lands outside them —
// this sheet does, and closing the panel consumes that click (the AGS
// popups.onYield behaviour). It starts below the bar so the bar stays usable and
// a bar toggle can switch panels directly; panels render above it because they
// are created later.
import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    id: away
    required property var targetScreen

    screen: away.targetScreen
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    margins.top: Theme.barHeight
    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.panel !== "" && ShellState.panelScreen === away.targetScreen

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-clickaway"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: {
            ShellState.hideTip();
            ShellState.closePanel();
        }
    }
}
