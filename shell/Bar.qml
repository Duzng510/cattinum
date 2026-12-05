// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// One bar per screen, ported from ui/widget/Bar.tsx: brand + workspace pills on
// the left, the focused window title in the middle, tray/volume/network/battery/
// clock/launcher on the right. Presentation is pure (`lib/bar.mjs`); this file
// only binds live Hyprland/SystemTray/UPower/Pipewire/Networking objects to it.
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Services.UPower

import "lib/bar.mjs" as Pres
import "lib/dispatch.mjs" as Door

PanelWindow {
    id: bar
    required property var targetScreen
    required property var core

    screen: bar.targetScreen

    anchors {
        top: true
        left: true
        right: true
    }
    implicitHeight: Theme.barHeight
    color: Theme.bg
    exclusiveZone: Theme.barHeight
    focusable: false

    // --- workspaces ---------------------------------------------------------
    // Hyprland's models do not notify bindings on every mutation, so the strip is
    // re-derived on a short poll and only reassigned when the data actually moved
    // (no flicker from a rebuilt Repeater).
    property var pills: []
    property int wsPollMs: 250
    property var traySeam: ({}) // id -> {open, count}, registered by each tray delegate
    // The process-side witness tools/nested.sh reads back (`cattinum bar: workspace
    // a -> b`): only transitions, so an already-showing target contributes nothing.
    property int seenFocused: -1
    property string seenTitle: ""
    property bool seenOnce: false

    function derivePills() {
        const focused = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const tops = Hyprland.toplevels.values;
        const workspaces = Hyprland.workspaces.values.map(w => ({
            id: w.id,
            name: w.name,
            clients: tops.filter(t => t.workspace && t.workspace.id === w.id),
        }));
        return Pres.workspacePresentation({ workspaces: workspaces, focusedId: focused });
    }

    function refreshWorkspaces() {
        const next = derivePills();
        if (!Pres.samePills(next, pills)) {
            pills = next;
        }
        const focused = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const title = bar.titleModel ? bar.titleModel.full : "";
        if (bar.seenOnce) {
            if (focused !== bar.seenFocused) {
                console.log("cattinum bar: workspace " + bar.seenFocused + " -> " + focused);
            }
            if (title !== bar.seenTitle) {
                console.log('cattinum bar: title "' + bar.seenTitle + '" -> "' + title + '"');
            }
        }
        bar.seenFocused = focused;
        bar.seenTitle = title;
        bar.seenOnce = true;
    }

    Timer {
        interval: bar.wsPollMs
        repeat: true
        running: true
        onTriggered: bar.refreshWorkspaces()
    }
    Component.onCompleted: {
        bar.refreshWorkspaces();
        // Capture seam (nested.sh): pop an item's menu by id, the door a
        // pointer event cannot provide here. The count comes from the live
        // dbusmenu model, never a hand-typed expectation.
        ShellState.trayHook = function (id) {
            const entry = bar.traySeam[id];
            if (!entry) return 0;
            entry.open();
            return entry.count();
        };
    }

    // --- window title -------------------------------------------------------
    property var titleModel: {
        const top = Hyprland.activeToplevel;
        const cls = top && top.lastIpcObject ? (top.lastIpcObject["class"] ?? "") : "";
        return Pres.titlePresentation({ title: top ? top.title : "", "class": cls });
    }

    // --- sensors ------------------------------------------------------------
    property var sinkAudio: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio)
        ? Pipewire.defaultAudioSink.audio : null
    property var volume: Pres.volumePresentation({
        percent: bar.sinkAudio ? bar.sinkAudio.volume : 0,
        muted: bar.sinkAudio ? bar.sinkAudio.muted : false,
    })
    property var battery: {
        const dev = UPower.displayDevice;
        if (!dev) return Pres.batteryPresentation({ isPresent: false, level: 0, charging: false });
        const charging = dev.state === 1 || dev.state === 4;
        return Pres.batteryPresentation({ isPresent: dev.isPresent, level: dev.percentage / 100, charging: charging });
    }
    property var net: {
        const devs = Networking.devices.values;
        for (const d of devs) {
            if (d.type === 2) {
                if (d.connected) return Pres.networkPresentation({ connected: true, strength: 0, ssid: "", wired: true });
            }
        }
        for (const d of devs) {
            if (d.type !== 1) continue;
            const nets = d.networks ? d.networks.values : [];
            for (const n of nets) {
                if (n.connected) {
                    return Pres.networkPresentation({
                        connected: true,
                        strength: n.signalStrength ?? 0,
                        ssid: n.name ?? "",
                        wired: false,
                    });
                }
            }
        }
        return Pres.networkPresentation({ connected: false, strength: 0, ssid: "" });
    }

    // --- clock --------------------------------------------------------------
    property string clock: Pres.clockText(new Date())
    Timer {
        interval: Theme.tickMs
        repeat: true
        running: true
        onTriggered: {
            const next = Pres.clockText(new Date());
            if (next !== bar.clock) bar.clock = next;
        }
    }

    function iconSource(name) {
        if (!name) return "";
        const plain = name.replace("-symbolic", "");
        if (Quickshell.hasThemeIcon(plain)) return Quickshell.iconPath(plain);
        if (Quickshell.hasThemeIcon(name)) return Quickshell.iconPath(name);
        return "";
    }

    // Anchor a tooltip under `item` (the bar sits at the top edge).
    function showTipAt(item, text) {
        ShellState.showTipAt(item, text, bar.targetScreen);
    }

    // A cell: a rounded hover plate whose content is a Row.
    component Cell: Rectangle {
        id: cell
        default property alias content: cellRow.data
        property bool clickable: false
        property string tip: ""
        signal clicked()

        implicitWidth: cellRow.implicitWidth + 2 * Theme.pillInset
        implicitHeight: Math.min(Theme.barHeight - 6, 24)
        radius: Theme.radius
        color: area.containsMouse && cell.clickable ? Theme.surface : "transparent"
        Behavior on color { ColorAnimation { duration: Theme.hoverMs } }

        Row {
            id: cellRow
            anchors.centerIn: parent
            spacing: Theme.iconLabelGap
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: cell.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onEntered: bar.showTipAt(area, cell.tip)
            onExited: ShellState.hideTip()
            onClicked: cell.clicked()
        }
    }

    component CellText: Text {
        height: 18
        verticalAlignment: Text.AlignVCenter
        color: Theme.fg
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontBody
    }

    component CellIcon: Item {
        property alias source: img.source
        width: Theme.iconPx
        height: 18
        Image {
            id: img
            anchors.centerIn: parent
            sourceSize.width: Theme.iconPx
            sourceSize.height: Theme.iconPx
            smooth: true
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.bg

        // left: connection dot, brand, workspace pills
        Row {
            id: leftRow
            anchors.left: parent.left
            anchors.leftMargin: Theme.pad
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.gap

            Rectangle {
                width: 6
                height: 20
                color: "transparent"
                Rectangle {
                    width: 6
                    height: 6
                    radius: 3
                    anchors.centerIn: parent
                    color: bar.core.connected ? Theme.success
                        : (bar.core.lastError ? Theme.danger : Theme.muted)
                }
            }
            Text {
                height: 20
                verticalAlignment: Text.AlignVCenter
                text: "cattinum"
                color: Theme.muted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontMeta
                font.letterSpacing: 0.5
            }

            Repeater {
                model: bar.pills
                delegate: Rectangle {
                    required property var modelData
                    width: Math.max(22, label.implicitWidth + 10)
                    height: 20
                    radius: Theme.radius
                    color: modelData.active ? Theme.accent
                        : (area.containsMouse ? Theme.surface : "transparent")
                    border.width: modelData.occupied && !modelData.active ? 1 : 0
                    border.color: Theme.border

                    Text {
                        id: label
                        anchors.centerIn: parent
                        text: modelData.label
                        color: modelData.active ? Theme.bg : Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMeta
                        font.bold: modelData.active
                    }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: bar.showTipAt(area, modelData.tooltip)
                        onExited: ShellState.hideTip()
                        onClicked: {
                            // Hyprland 0.57 evaluates the dispatch slot as Lua; the
                            // classic "workspace N" form fails with a parse error
                            // (measured live). The door builds the Lua request.
                            const request = Door.workspaceRequest(modelData.id);
                            if (request) Hyprland.dispatch(request);
                        }
                    }
                }
            }
        }

        // center: focused window title
        Text {
            id: titleText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, Math.max(0, parent.width - leftRow.width - rightRow.width - 48))
            text: bar.titleModel.visible ? bar.titleModel.label : ""
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideNone
            clip: true
        }
        MouseArea {
            anchors.fill: titleText
            acceptedButtons: Qt.NoButton
            hoverEnabled: true
            visible: bar.titleModel.visible
            onEntered: bar.showTipAt(titleText, bar.titleModel.full)
            onExited: ShellState.hideTip()
        }

        // right: tray, volume, network, battery, clock, launcher
        Row {
            id: rightRow
            anchors.right: parent.right
            anchors.rightMargin: Theme.pad
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Repeater {
                model: SystemTray.items.values
                delegate: Item {
                    required property var modelData
                    width: 22
                    height: 20

                    Image {
                        id: trayIcon
                        anchors.centerIn: parent
                        sourceSize.width: Theme.iconPx
                        sourceSize.height: Theme.iconPx
                        source: Quickshell.iconPath(modelData.icon, "image-missing")
                        visible: source !== ""
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.radius
                        color: trayArea.containsMouse ? Theme.surface : "transparent"
                        z: -1
                    }
                    // An item with a menu opens it on click; a menu-less
                    // item keeps the plain D-Bus activate. QsMenuAnchor renders the
                    // dbusmenu natively and owns AboutToShow on open.
                    QsMenuAnchor {
                        id: trayMenu
                        menu: modelData.menu
                        // PopupAnchor is not creatable from QML; QsMenuAnchor
                        // exposes it const, so the grouped form is the door.
                        anchor.item: trayIcon
                        anchor.edges: Edges.Bottom | Edges.Left
                        anchor.gravity: Edges.Bottom | Edges.Right
                        onOpened: ShellState.registerTrayMenu(trayMenu)
                        onClosed: ShellState.clearTrayMenu(trayMenu)
                    }
                    QsMenuOpener {
                        id: trayEntries
                        menu: modelData.menu
                    }
                    Component.onCompleted: {
                        const key = modelData.id;
                        bar.traySeam[key] = {
                            open: function () { trayMenu.open(); },
                            count: function () { return trayEntries.children.values.length; },
                        };
                    }
                    MouseArea {
                        id: trayArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: bar.showTipAt(trayArea, modelData.tooltipText ?? "")
                        onExited: ShellState.hideTip()
                        onClicked: {
                            if (!modelData.hasMenu) {
                                modelData.activate();
                                return;
                            }
                            ShellState.hideTip();
                            if (trayMenu.visible) trayMenu.close();
                            else trayMenu.open();
                        }
                    }
                }
            }

            Cell {
                clickable: true
                tip: bar.volume.label
                onClicked: ShellState.togglePanel("media", bar.targetScreen)
                CellIcon { source: bar.iconSource(bar.volume.icons[0]) }
                CellText { text: bar.volume.label }
            }

            Cell {
                clickable: true
                tip: bar.net.tooltip
                onClicked: ShellState.togglePanel("network", bar.targetScreen)
                CellIcon { source: bar.iconSource(bar.net.icons[0]) }
                Item {
                    width: 4
                    height: 18
                    Rectangle {
                        width: 4
                        height: 4
                        radius: 2
                        anchors.centerIn: parent
                        color: bar.net.tone === "online" ? Theme.success : Theme.muted
                    }
                }
            }

            Cell {
                visible: bar.battery.visible
                tip: bar.battery.label
                CellIcon {
                    source: bar.iconSource(bar.battery.icons[0])
                }
                CellText {
                    text: bar.battery.label
                    color: bar.battery.tone === "critical" ? Theme.danger
                        : (bar.battery.tone === "low" ? Theme.accent : Theme.fg)
                }
            }

            Cell {
                clickable: true
                tip: "Calendar"
                onClicked: ShellState.togglePanel("calendar", bar.targetScreen)
                CellText { text: bar.clock; font.bold: true }
            }

            Cell {
                clickable: true
                tip: "Workspace overview"
                onClicked: ShellState.togglePanel("overview", bar.targetScreen)
                CellText { text: "▦"; font.pixelSize: Theme.fontTitle }
            }

            Cell {
                clickable: true
                tip: "Application launcher"
                onClicked: ShellState.togglePanel("launcher", bar.targetScreen)
                CellText { text: "⌕"; font.pixelSize: Theme.fontTitle }
            }

            Cell {
                clickable: true
                tip: "System panel"
                onClicked: ShellState.togglePanel("syspanel", bar.targetScreen)
                CellText { text: "⋮"; font.pixelSize: Theme.fontTitle }
            }
        }

        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
            }
            height: 1
            color: Theme.border
        }
    }
}
