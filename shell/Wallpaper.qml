// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The desktop wallpaper (ui/widget/Wallpaper.tsx, T072/T073): CATTINUM_WALLPAPER,
// else the first line of the pointer file, else the AGS diagonal gradient. The one
// divergence is mechanical: Qt's Rectangle.gradient only runs vertically or
// horizontally, so the diagonal is a QtQuick.Shapes LinearGradient with the same
// three stops. A path that resolves but then fails to decode falls back the same way.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick.Shapes

import "lib/wallpaper.mjs" as Wall

PanelWindow {
    id: wallpaper
    required property var targetScreen

    screen: wallpaper.targetScreen
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    color: Theme.bg
    focusable: false
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "cattinum-wallpaper"

    readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") ?? ""
    readonly property string home: Quickshell.env("HOME") ?? ""

    // FileView.text is a function (a blocking read), not a property, so the text is
    // pulled on load and on every watched change into this plain string.
    property string pointerText: ""
    readonly property string candidate: {
        const override = (Quickshell.env("CATTINUM_WALLPAPER") ?? "").trim();
        if (override) return override;
        return Wall.firstLine(pointerText);
    }

    FileView {
        id: pointerView
        path: Wall.wallpaperFile(wallpaper.dataHome, wallpaper.home)
        watchChanges: true
        onLoaded: wallpaper.pointerText = pointerView.text()
        onFileChanged: wallpaper.pointerText = pointerView.text()
    }

    Image {
        id: photo
        anchors.fill: parent
        source: wallpaper.candidate ? "file://" + wallpaper.candidate : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
        cache: false
        visible: wallpaper.candidate !== "" && status !== Image.Error
        onStatusChanged: wallpaper.logChoice()
    }

    // The branch this frame actually painted, logged for the capture harness. The
    // path is masked to $HOME/… so the evidence never carries a user's tree (L6).
    property string loggedChoice: ""

    function mask(path) {
        return wallpaper.home && path.indexOf(wallpaper.home) === 0
            ? "$HOME" + path.slice(wallpaper.home.length) : path;
    }
    function logChoice() {
        let text = "";
        if (!wallpaper.candidate) {
            text = "gradient (no wallpaper chosen)";
        } else if (photo.status === Image.Error) {
            text = "gradient (" + wallpaper.mask(wallpaper.candidate) + " could not be loaded)";
        } else {
            text = "image " + wallpaper.mask(wallpaper.candidate);
        }
        if (text === wallpaper.loggedChoice) return;
        wallpaper.loggedChoice = text;
        console.log("cattinum wallpaper: " + text);
    }
    Component.onCompleted: wallpaper.logChoice()
    onCandidateChanged: wallpaper.logChoice()

    Shape {
        anchors.fill: parent
        visible: wallpaper.candidate === "" || photo.status === Image.Error

        ShapePath {
            strokeWidth: 0
            fillGradient: LinearGradient {
                x1: 0
                y1: 0
                x2: wallpaper.width
                y2: wallpaper.height
                GradientStop { position: 0.0; color: Theme.bg }
                GradientStop { position: 0.5; color: Theme.surface }
                GradientStop { position: 1.0; color: Theme.accent }
            }
            startX: 0
            startY: 0
            PathLine { x: wallpaper.width; y: 0 }
            PathLine { x: wallpaper.width; y: wallpaper.height }
            PathLine { x: 0; y: wallpaper.height }
            PathLine { x: 0; y: 0 }
        }
    }
}
