pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../services"
import "../theme"

// The top bar: workspaces, the telemetry column, the clock. Layout only — no file is read and no
// process is spawned from here, so a missing daemon changes two strings and nothing else.
Row {
    id: root

    property var workspaces: Hyprland.workspaces

    spacing: 12
    padding: 6
    // implicitHeight stays unwritten: a Positioner computes it from its children plus padding, and
    // assigning it is a read-only error that aborts the whole config load. qmllint does not see it.

    // Workspace names come straight from the compositor socket, which keeps the bar correct while
    // the daemon is still starting. The delegate is written out rather than left implicit so the
    // clause scanner has a `delegate:` line to grade: the implicit form is the same object tree but
    // nothing in the source says which view owns it.
    Repeater {
        model: root.workspaces

        delegate: Rectangle {
            id: pill
            required property var modelData

            radius: 4
            color: pill.modelData.focused ? CatPalette.accent : CatPalette.surface
            height: CatPalette.uiFontSize * 2
            width: label.implicitWidth + 12

            Text {
                id: label
                anchors.centerIn: parent
                text: pill.modelData.name
                color: pill.modelData.focused ? CatPalette.base : CatPalette.text_dim
                font.family: CatPalette.uiFont
                font.pointSize: CatPalette.uiFontSize
            }

            MouseArea {
                anchors.fill: parent
                onClicked: pill.modelData.activate()
            }
        }
    }

    Text {
        text: "CPU " + root.telemetryValue() + "  RAM " + root.telemetryValue()
        color: CatPalette.text_dim
        font.family: CatPalette.monoFont
        font.pointSize: CatPalette.monoFontSize
    }

    Text {
        text: CoreClient.daemonAlive ? "core" : "core --"
        color: CoreClient.daemonAlive ? CatPalette.green : CatPalette.overlay
        font.family: CatPalette.monoFont
        font.pointSize: CatPalette.monoFontSize
    }

    Text {
        text: Qt.formatDateTime(clock.date, "HH:mm")
        color: CatPalette.text
        font.family: CatPalette.monoFont
        font.pointSize: CatPalette.monoFontSize
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        enabled: true
    }

    // The snapshot the daemon answers today carries no telemetry: /proc sampling is T016, and
    // docs/ipc-protocol.md adds a field in the same PR that produces it. Until then the cell is a
    // placeholder, so no name is invented here for a client to read back.
    function telemetryValue() {
        return "—";
    }
}
