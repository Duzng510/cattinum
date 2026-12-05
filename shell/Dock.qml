// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The dock (ui/widget/Dock.tsx, T017/T040, smart-dock v1 in T003): one bottom-
// anchored strip per screen, hidden while nothing is running or pinned. This file
// only binds live Hyprland objects to the pure model and paints the cells:
//   - toplevels flatten to plain records carrying a stable discovery id, the WM_CLASS
//     and the compositor's workspace id;
//   - every focus transition is folded into a bounded most-recently-focused list
//     (Dock.nextFocusOrder) so a cell points at the window the user touched last;
//   - grouping, recency, workspace context, order and tooltip text come from
//     `lib/dock.mjs`; the model rebuilds only when its rendered state actually moved.
// Clicks go through the one compositor door (dispatch.mjs). The pointer file is
// watched so pinning/unpinning lands without a restart.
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

    // A per-address sequence keeps the AGS "lowest window id first" order stable
    // across polls without depending on the compositor's list order. The model and
    // the focus history are the only things that decide which window a cell targets.
    property var seqOf: ({})
    property int seqNext: 1
    // Most-recently-focused window addresses (front = most recent), kept in the
    // surface because that is where the compositor focus signal arrives; the pure
    // model receives it as ordinary data.
    property var focusOrder: []

    function appViews() {
        return DesktopEntries.applications.values.map(e => ({
            id: e.id,
            name: e.name,
            icon: e.icon ?? "",
            startupClass: e.startupClass ?? "",
        }));
    }

    // Flatten the live toplevels to plain records and prune the discovery map, so a
    // destroyed window leaves no residue behind. Returns the windows and the set of
    // addresses the compositor still reports.
    function windowList() {
        const tops = Hyprland.toplevels.values;
        const out = [];
        const live = new Set();
        for (const t of tops) {
            const addr = t.address ?? "";
            if (!addr) continue;
            live.add(addr);
            let seq = dock.seqOf[addr];
            if (!seq) {
                seq = dock.seqNext++;
                dock.seqOf[addr] = seq;
            }
            const ipc = t.lastIpcObject ?? {};
            const ws = t.workspace;
            out.push({
                id: seq,
                class: ipc["class"] ?? "",
                address: addr,
                // Follow the compositor: a real workspace id, which may be negative
                // for a special workspace, or null when none has been reported yet.
                workspaceId: (ws && ws.id !== undefined) ? ws.id : null,
            });
        }
        const pruned = {};
        for (const a in dock.seqOf) {
            if (live.has(a)) pruned[a] = dock.seqOf[a];
        }
        dock.seqOf = pruned;
        return { windows: out, live: live };
    }

    function refresh() {
        const list = dock.windowList();
        const focused = Hyprland.activeToplevel ? (Hyprland.activeToplevel.address ?? "") : "";
        dock.focusOrder = Dock.nextFocusOrder(dock.focusOrder, focused, list.live);
        const activeWs = Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id !== undefined
            ? Hyprland.focusedWorkspace.id : null;
        const next = Dock.dockEntries(
            list.windows,
            Dock.parsePinned(dock.pointerText),
            dock.appViews(),
            { focused: focused, focusOrder: dock.focusOrder, activeWorkspaceId: activeWs },
        );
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

    // Left click focuses the cell's most recently focused window; middle/right close
    // the same valid address. A pinned, not-running cell launches the app instead.
    // The address always comes from Dock.focusAddress, which only ever names a live
    // window, so a stale or empty one is never interpolated into a dispatch.
    function onTile(entry, button) {
        if (button === Qt.LeftButton && !entry.running) {
            const app = dock.appById(entry.appId);
            if (app) app.execute();
            return;
        }
        const addr = Dock.focusAddress(entry);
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
                    id: tile
                    required property var modelData
                    width: 34
                    height: 34
                    readonly property var wsList: modelData.workspaces ?? []
                    readonly property int activeWs: modelData.activeWorkspaceId ?? 0

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radius
                        color: tileArea.containsMouse ? Theme.surfaceSunken : "transparent"
                        Behavior on color { ColorAnimation { duration: Theme.hoverMs } }
                    }
                    // A focused window's cell gets a restrained accent ring rather
                    // than a second indicator competing with the workspace dots.
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: Theme.radius
                        color: "transparent"
                        visible: modelData.focused
                        border.width: 1
                        border.color: Theme.accent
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
                    // Multi-window badge: one count over an app that owns several
                    // windows, top-right, so grouping stays one icon per application.
                    Rectangle {
                        visible: (modelData.windowCount ?? 0) > 1
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 1
                        anchors.rightMargin: 2
                        width: countText.implicitWidth + 6
                        height: 12
                        radius: 6
                        color: Theme.surfaceSunken
                        border.width: 1
                        border.color: Theme.border
                        Text {
                            id: countText
                            anchors.centerIn: parent
                            text: modelData.windowCount
                            color: Theme.fg
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                        }
                    }
                    // Workspace context: one dot per distinct workspace the app spans,
                    // the active one filled with the accent. Missing metadata draws
                    // nothing rather than inventing a workspace.
                    Row {
                        visible: modelData.running && tile.wsList.length > 0
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 3
                        Repeater {
                            model: Math.min(tile.wsList.length, 4)
                            delegate: Rectangle {
                                required property int index
                                width: 5
                                height: 5
                                radius: 2.5
                                readonly property int wsId: tile.wsList[index]
                                color: wsId === tile.activeWs ? Theme.accent : Theme.fg
                                opacity: wsId === tile.activeWs ? 1.0 : 0.55
                            }
                        }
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
