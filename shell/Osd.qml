// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The OSD plate, ported from ui/widget/Sliders.tsx + presentation/osd.ts. One per
// screen, top-right under the bar. Volume follows Pipewire's default sink; the
// brightness half watches /sys/class/backlight directly through FileView (no
// shell, no CLI). Candidate backlight names are explicit rather than globbed.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Wayland

import "lib/osd.mjs" as Osd

PanelWindow {
    id: osd
    required property var targetScreen

    screen: osd.targetScreen

    anchors {
        top: true
        right: true
    }
    margins.top: Theme.barHeight + Theme.panelGap
    margins.right: Theme.pad + 4
    implicitWidth: 240
    implicitHeight: 64
    color: "transparent"
    focusable: false
    exclusionMode: ExclusionMode.Ignore
    visible: ShellState.osdVisible || plate.opacity > 0.01

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cattinum-osd"

    property bool armed: false
    property real lastBrightness: -1

    property var sinkAudio: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio)
        ? Pipewire.defaultAudioSink.audio : null

    Connections {
        target: osd.sinkAudio
        function onVolumeChanged() { osd.considerVolume() }
        function onMutedChanged() { osd.considerVolume() }
    }

    function considerVolume() {
        if (!osd.armed || !osd.sinkAudio) return;
        ShellState.showOsd(Osd.volumeOsd(osd.sinkAudio.volume, osd.sinkAudio.muted));
    }

    function considerBrightness(value) {
        const fraction = value;
        if (!Number.isFinite(fraction)) return;
        if (Math.abs(fraction - osd.lastBrightness) < 0.005) return;
        osd.lastBrightness = fraction;
        if (!osd.armed) return;
        ShellState.showOsd(Osd.brightnessOsd(fraction));
    }

    // The three backlight names this fleet uses; the first with a readable value
    // wins. Reading /sys is a library read (L9: no subprocess per tick).
    FileView {
        id: intelCur
        path: "/sys/class/backlight/intel_backlight/brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }
    FileView {
        id: intelMax
        path: "/sys/class/backlight/intel_backlight/max_brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }
    FileView {
        id: amdCur
        path: "/sys/class/backlight/amdgpu_bl0/brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }
    FileView {
        id: amdMax
        path: "/sys/class/backlight/amdgpu_bl0/max_brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }
    FileView {
        id: acpiCur
        path: "/sys/class/backlight/acpi_video0/brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }
    FileView {
        id: acpiMax
        path: "/sys/class/backlight/acpi_video0/max_brightness"
        watchChanges: true
        onTextChanged: osd.recomputeBrightness()
    }

    function positive(file) {
        const n = Number(String(file.text ?? "").trim());
        return Number.isFinite(n) && n > 0 ? n : -1;
    }

    function recomputeBrightness() {
        const pairs = [
            [intelCur, intelMax],
            [amdCur, amdMax],
            [acpiCur, acpiMax],
        ];
        for (let i = 0; i < pairs.length; i++) {
            const cur = osd.positive(pairs[i][0]);
            const max = osd.positive(pairs[i][1]);
            if (cur > 0 && max > 0) {
                osd.considerBrightness(Math.min(1, cur / max));
                return;
            }
        }
    }

    Timer {
        interval: 1200
        running: true
        repeat: false
        onTriggered: {
            osd.armed = true;
            osd.recomputeBrightness();
        }
    }

    Component.onCompleted: {
        const preview = Quickshell.env("CATTINUM_OSD_PREVIEW");
        if (preview) {
            const view = Osd.osdPreviewView(preview);
            if (view) ShellState.showOsd(view);
        }
    }

    Rectangle {
        id: plate
        anchors.fill: parent
        radius: Theme.radiusCard
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        opacity: ShellState.osdVisible ? 1 : 0

        Behavior on opacity {
            NumberAnimation { duration: Theme.exitMs; easing.type: Easing.OutQuad }
        }

        Column {
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                margins: Theme.pad + 4
            }
            spacing: 4

            Row {
                spacing: 6
                Text {
                    text: ShellState.osdView ? (ShellState.osdView.channel === "volume" ? "Volume" : "Brightness") : ""
                    color: Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                }
                Text {
                    text: ShellState.osdView ? ShellState.osdView.label : ""
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontMeta
                    font.bold: true
                }
            }
            Text {
                text: ShellState.osdView ? ShellState.osdView.bar : ""
                color: Theme.accent
                font.family: "monospace"
                font.pixelSize: Theme.fontBody
            }
        }
    }
}
