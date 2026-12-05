// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The workspace overview: one fullscreen surface per screen that lays the live
// Hyprland state out as monitor sections, workspace cards and window chips, so the
// desktop can be read at a glance. The bar opens it through ShellState; Escape or a
// click on the scrim closes it.
//
// This surface only shows state: focusing, closing, moving and dragging windows are
// deliberately absent (the task doc names the follow-ups). Grouping, ordering and the
// wording belong to `lib/overview.mjs`; this file binds the live Hyprland models to
// it. The card claims no thumbnail it cannot take: a window is an application
// identity, a title, and a monogram when no icon resolves.
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

import "lib/overview.mjs" as Pres

PanelWindow {
    id: ov
    required property var targetScreen

    screen: ov.targetScreen
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    color: "transparent"
    focusable: true
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.panel === "overview" && ShellState.panelScreen === ov.targetScreen

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-overview"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    // The published model and the signature it was built from: one rebuild per real
    // change, the same poll discipline as the bar strip, because Hyprland's models do
    // not notify a binding on every mutation. `rebuilds` is what the capture counts.
    property var model: null
    property string sig: ""
    property int pollMs: 250
    property int rebuilds: 0

    // Three cards across the screen, clamped: the grid is responsive without a second
    // layout language, and a card never grows past a readable width.
    readonly property int cardWidth: Math.round(Math.min(300, Math.max(180,
        (ov.width - 4 * Theme.pad - 2 * Theme.pad) / 3)))

    function monitorName() {
        const mon = Hyprland.monitorFor(ov.targetScreen);
        return mon ? (mon.name ?? "") : "";
    }

    function snapshot() {
        return {
            monitors: Hyprland.monitors.values.map(m => ({ id: m.id, name: m.name })),
            workspaces: Hyprland.workspaces.values.map(w => ({
                id: w.id,
                name: w.name,
                monitorId: w.monitor ? w.monitor.id : null,
            })),
            windows: Hyprland.toplevels.values.map(t => ({
                address: t.address ?? "",
                title: t.title ?? "",
                class: t.lastIpcObject ? (t.lastIpcObject["class"] ?? "") : "",
                workspaceId: t.workspace ? t.workspace.id : null,
            })),
            apps: DesktopEntries.applications.values.map(e => ({
                id: e.id,
                name: e.name,
                icon: e.icon ?? "",
                startupClass: e.startupClass ?? "",
            })),
            focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0,
            focusedAddress: Hyprland.activeToplevel ? (Hyprland.activeToplevel.address ?? "") : "",
            currentMonitorName: ov.monitorName(),
        };
    }

    function refresh() {
        const next = Pres.overviewModel(ov.snapshot());
        const nextSig = Pres.overviewSignature(next);
        if (nextSig === ov.sig) return;
        ov.sig = nextSig;
        ov.model = next;
        ov.rebuilds += 1;
        console.log("cattinum overview: rebuild " + next.workspaceCount + " workspace(s), "
            + next.windowCount + " window(s)");
    }

    Timer {
        interval: ov.pollMs
        repeat: true
        running: ov.visible
        onTriggered: ov.refresh()
    }
    // Built on the way in, released on the way out: nothing repaints behind the
    // desktop while the surface is hidden, and a re-open never shows a stale grid.
    onVisibleChanged: {
        if (visible) {
            ov.refresh();
        } else {
            ov.sig = "";
            ov.model = null;
        }
    }

    // A fullscreen sheet of its own rather than a stretched PanelFrame: that frame is
    // right-anchored and card-shaped, and the overview has to cover the bar band too.
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(Theme.bg.r, Theme.bg.g, Theme.bg.b, Theme.overviewScrim)
        opacity: ov.visible ? 1 : 0
        Behavior on opacity {
            NumberAnimation { duration: Theme.enterMs; easing.type: Easing.OutCubic }
        }
    }

    // The dismiss: cards carry their own mouse area, so only the scrim closes.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: ShellState.closePanel()
    }

    FocusScope {
        anchors.fill: parent
        anchors.leftMargin: Theme.pad
        anchors.rightMargin: Theme.pad
        anchors.topMargin: Theme.barHeight + Theme.panelGap
        anchors.bottomMargin: Theme.pad
        focus: ov.visible
        Keys.onEscapePressed: ShellState.closePanel()

        Column {
            id: page
            width: parent.width
            height: parent.height
            spacing: Theme.pad

            // The hint sits on the right of the header line, so the header is a plain Item:
            // a Row refuses left/right anchors on its children and silently stops laying out.
            Item {
                id: header
                width: page.width
                height: Math.max(headline.implicitHeight, hint.implicitHeight)

                Row {
                    spacing: Theme.pad

                    Text {
                        id: headline
                        text: "Workspace overview"
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontTitle
                        font.bold: true
                    }
                    Text {
                        anchors.verticalCenter: headline.verticalCenter
                        text: ov.model ? Pres.summaryText(ov.model) : ""
                        color: Theme.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontMeta
                    }
                }
                Text {
                    id: hint
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: "Esc closes"
                    color: Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
            }

            Flickable {
                width: page.width
                height: page.height - header.height - page.spacing
                visible: ov.model !== null && ov.model.sections.length > 0
                clip: true
                interactive: contentHeight > height
                contentHeight: sections.height

                Column {
                    id: sections
                    width: parent.width
                    spacing: Theme.pad * 2

                    Repeater {
                        model: ov.model ? ov.model.sections : []
                        delegate: Column {
                            id: section
                            required property var modelData
                            width: sections.width
                            spacing: Theme.gap

                            Text {
                                text: modelData.label
                                    + (modelData.current ? " · this screen" : "")
                                    + " · " + modelData.workspaceCount + " workspace(s), "
                                    + modelData.windowCount + " window(s)"
                                color: modelData.current ? Theme.accent : Theme.muted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontMeta
                                font.bold: modelData.current
                                font.letterSpacing: 0.5
                            }

                            Flow {
                                width: section.width
                                spacing: Theme.pad

                                Repeater {
                                    model: section.modelData.workspaces
                                    delegate: Rectangle {
                                        id: workspace
                                        required property var modelData
                                        width: ov.cardWidth
                                        height: Math.max(Theme.overviewCardHeight,
                                            wsHead.height + chips.height + 3 * Theme.pad)
                                        radius: Theme.radiusCard
                                        color: modelData.active ? Theme.surface : Theme.surfaceSunken
                                        border.width: modelData.active ? 2 : 1
                                        border.color: modelData.active ? Theme.accent : Theme.border

                                        // Swallows the click: a card is not an action in this
                                        // version, and the surface stays open.
                                        MouseArea {
                                            anchors.fill: parent
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        }

                                        Column {
                                            x: Theme.pad
                                            width: parent.width - 2 * Theme.pad
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: Theme.gap

                                            Row {
                                                id: wsHead
                                                width: parent.width
                                                spacing: Theme.iconLabelGap

                                                Text {
                                                    id: wsName
                                                    text: modelData.label
                                                    color: modelData.active ? Theme.accent : Theme.fg
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontBody
                                                    font.bold: modelData.active
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    anchors.verticalCenter: wsName.verticalCenter
                                                    text: modelData.windowCount === 1
                                                        ? "1 window" : modelData.windowCount + " windows"
                                                    color: Theme.muted
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fontMeta
                                                }
                                            }

                                            Flow {
                                                id: chips
                                                width: parent.width
                                                spacing: Theme.gap * 2

                                                Repeater {
                                                    model: workspace.modelData.visibleWindows
                                                    delegate: Rectangle {
                                                        id: chip
                                                        required property var modelData
                                                        readonly property bool hasIcon: modelData.icon !== ""
                                                        width: Math.min(chips.width,
                                                            (hasIcon ? Theme.iconPx + Theme.iconLabelGap : 0)
                                                            + chipText.implicitWidth + 2 * Theme.pad)
                                                        height: Theme.iconLargePx + Theme.gap
                                                        radius: Theme.radius
                                                        color: modelData.focused ? Theme.surface : Theme.bg
                                                        border.width: modelData.focused ? 1 : 0
                                                        border.color: Theme.accent

                                                        Row {
                                                            anchors.centerIn: parent
                                                            spacing: Theme.iconLabelGap

                                                            Image {
                                                                visible: chip.hasIcon
                                                                sourceSize.width: Theme.iconPx
                                                                sourceSize.height: Theme.iconPx
                                                                smooth: true
                                                                source: chip.hasIcon
                                                                    ? Quickshell.iconPath(modelData.icon, "image-missing") : ""
                                                            }
                                                            Text {
                                                                id: chipText
                                                                width: Math.min(implicitWidth,
                                                                    chip.width - (chip.hasIcon ? Theme.iconPx + Theme.iconLabelGap : 0) - 2 * Theme.pad)
                                                                text: modelData.label
                                                                color: modelData.focused ? Theme.fg : Theme.muted
                                                                font.family: Theme.fontFamily
                                                                font.pixelSize: Theme.fontMeta
                                                                elide: Text.ElideRight
                                                            }
                                                        }
                                                    }
                                                }

                                                Repeater {
                                                    model: workspace.modelData.hiddenCount > 0 ? 1 : 0
                                                    delegate: Text {
                                                        text: "+" + workspace.modelData.hiddenCount + " more"
                                                        color: Theme.muted
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.fontMeta
                                                    }
                                                }

                                                Repeater {
                                                    model: workspace.modelData.empty ? 1 : 0
                                                    delegate: Text {
                                                        text: "No windows"
                                                        color: Theme.muted
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.fontMeta
                                                        font.italic: true
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Text {
                visible: ov.model !== null && ov.model.sections.length === 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: "No workspaces reported"
                color: Theme.muted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
            }
        }
    }
}
