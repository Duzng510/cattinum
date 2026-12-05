// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The dock (ui/widget/Dock.tsx, T017/T040): one bottom-anchored strip per screen,
// hidden while nothing is running or pinned. Grouping, order and tooltip text come
// from `lib/dock.mjs`; clicks go through the one compositor door. The pointer file
// is watched so pinning/unpinning lands without a restart.
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

import "lib/dock.mjs" as Dock
import "lib/dispatch.mjs" as Door

PanelWindow {
    id: dock
    required property var targetScreen

    screen: dock.targetScreen
    anchors {
        bottom: true
        left: true
        right: true
    }
    margins.bottom: Theme.pad
    implicitHeight: 44
    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "cattinum-dock"

    readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") ?? ""
    readonly property string home: Quickshell.env("HOME") ?? ""
    property var entries: []
    property string pointerText: ""
    property int pollMs: 500

    function appViews() {
        return DesktopEntries.applications.values.map(e => ({
            id: e.id,
            name: e.name,
            icon: e.icon ?? "",
            startupClass: e.startupClass ?? "",
        }));
    }

    // A per-address sequence keeps the AGS "lowest window id first" order stable
    // across polls without depending on the compositor's list order.
    property var seqOf: ({})
    property int seqNext: 1

    function windowList() {
        const tops = Hyprland.toplevels.values;
        const out = [];
        for (const t of tops) {
            const addr = t.address ?? "";
            let seq = seqOf[addr];
            if (!seq) {
                seq = seqNext++;
                seqOf[addr] = seq;
            }
            const ipc = t.lastIpcObject ?? {};
            out.push({ id: seq, class: ipc["class"] ?? "", address: addr });
        }
        return out;
    }

    function refresh() {
        const focused = Hyprland.activeToplevel ? (Hyprland.activeToplevel.address ?? "") : "";
        const next = Dock.dockEntries(dock.windowList(), Dock.parsePinned(dock.pointerText), dock.appViews(), focused);
        if (Dock.dockSignature(next) !== Dock.dockSignature(dock.entries)) dock.entries = next;
    }

    visible: entries.length > 0

    Timer {
        interval: dock.pollMs
        repeat: true
        running: true
        onTriggered: dock.refresh()
    }
    Component.onCompleted: dock.refresh()

    FileView {
        id: pointerView
        path: Dock.dockFile(dock.dataHome, dock.home)
        watchChanges: true
        // FileView.text is a blocking function, not a property; pull it on load
        // and on every watched change.
        onLoaded: {
            dock.pointerText = pointerView.text();
            dock.refresh();
        }
        onFileChanged: {
            dock.pointerText = pointerView.text();
            dock.refresh();
        }
    }

    function onTile(entry, button) {
        if (button === Qt.LeftButton && !entry.running) {
            const app = dock.appById(entry.appId);
            if (app) app.execute();
            return;
        }
        const addr = entry.addresses.length > 0
            ? (button === Qt.LeftButton ? Dock.focusAddress(entry) : entry.addresses[entry.addresses.length - 1])
            : "";
        const req = button === Qt.LeftButton ? Door.windowFocusRequest(addr) : Door.windowCloseRequest(addr);
        if (req) Hyprland.dispatch(req);
    }

    function appById(id) {
        return id ? DesktopEntries.byId(id) : null;
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: row.implicitWidth + 2 * Theme.pad
        height: 40
        radius: Theme.radiusCard
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Row {
            id: row
            anchors.centerIn: parent
            spacing: Theme.gap

            Repeater {
                model: dock.entries
                delegate: Item {
                    required property var modelData
                    width: 34
                    height: 34

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radius
                        color: tileArea.containsMouse ? Theme.surfaceSunken : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.hoverMs } }
                    }
                    Image {
                        anchors.centerIn: parent
                        sourceSize.width: 24
                        sourceSize.height: 24
                        smooth: true
                        source: modelData.icon ? Quickshell.iconPath(modelData.icon, "image-missing") : ""
                        visible: status === Image.Ready
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !modelData.running && !modelData.icon
                        text: modelData.name ? modelData.name.charAt(0).toUpperCase() : "?"
                        color: Theme.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 4
                        height: 2
                        radius: 1
                        color: modelData.focused ? Theme.accent : (modelData.running ? Theme.fg : "transparent")
                    }
                    MouseArea {
                        id: tileArea
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onEntered: {
                            const text = Dock.dockTooltip(modelData);
                            if (!text) return;
                            // The dock hugs the bottom edge, so anchor the tooltip
                            // at the tile's top; Tooltip.qml flips if it overflows.
                            const p = tileArea.mapToItem(null, tileArea.width / 2, 0);
                            ShellState.showTip(text, p.x, p.y, dock.targetScreen);
                        }
                        onExited: ShellState.hideTip()
                        onClicked: function (mouse) { dock.onTile(modelData, mouse.button); }
                    }
                }
            }
        }
    }
}
