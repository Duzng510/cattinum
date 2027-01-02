pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "../state"
import "../theme"

// One card, several sources. The card watches the *device*, not the keybind, so a change made by a
// keyboard knob, by wpctl in a terminal, or by a click in the control centre all flash it. A source
// that is absent simply never gets to flash().
Item {
    id: root


    // The launcher exports the name of the device it resolved. Unset means this machine has no
    // readable panel device: a silent no-op, not an error on every reload.
    readonly property string backlightName: Quickshell.env("CATTINUM_BACKLIGHT") || ""

    property real backlightActual: 0
    property real backlightMax: 0

    // kind -> the last value a card was built from. A missing key is that device's first read, and
    // §6 makes the first read a baseline rather than a change: an OSD that fires at login is the bug.
    property var seen: ({})

    function percent(part, whole) {
        if (!(whole > 0))
            return 0;
        return Math.round(part / whole * 100);
    }

    function flash(kind, detail, value, fraction) {
        // A device that is not there yet has no first read to baseline, so it never reaches the card.
        if (value === undefined)
            return;
        if (root.seen[kind] === undefined) {
            root.seen[kind] = value;
            return;
        }
        // Unchanged value -> no card. This is also what keeps a reload from flashing everything.
        if (root.seen[kind] === value)
            return;
        root.seen[kind] = value;
        // The one call site: T010's row counts it.
        Ui.showOsd(kind, detail, fraction);
        hideTimer.restart();
    }

    function flashSink() {
        const node = Pipewire.defaultAudioSink;
        if (!node || !node.ready)
            return;
        const muted = node.audio.muted;
        root.flash("volume", muted ? "muted" : root.percent(node.audio.volume, 1) + "%",
                   muted ? -1 : node.audio.volume, muted ? 0 : node.audio.volume);
    }

    function flashSource() {
        const node = Pipewire.defaultAudioSource;
        if (!node || !node.ready)
            return;
        const muted = node.audio.muted;
        root.flash("mic", muted ? "muted" : root.percent(node.audio.volume, 1) + "%",
                   muted ? -1 : node.audio.volume, muted ? 0 : node.audio.volume);
    }

    function readBacklight() {
        if (!maxView.loaded || !actualView.loaded)
            return;
        root.backlightMax = Number(maxView.text());
        root.backlightActual = Number(actualView.text());
        const fraction = root.backlightMax > 0 ? root.backlightActual / root.backlightMax : 0;
        root.flash("brightness", root.percent(root.backlightActual, root.backlightMax) + "%", root.backlightActual, fraction);
    }

    function pathFor(attribute) {
        return root.backlightName.length > 0 ? "/sys/class/backlight/" + root.backlightName + "/" + attribute : "";
    }

    // Binding a number to a node property is what makes the watcher: QML re-evaluates it when that
    // property's own notify fires, so keeping it current needs no timer and no D-Bus polling.
    property real sinkVolume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready ? Pipewire.defaultAudioSink.audio.volume : -1
    property bool sinkMuted: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.ready ? Pipewire.defaultAudioSink.audio.muted : false

    onSinkVolumeChanged: root.flashSink()
    onSinkMutedChanged: root.flashSink()

    property real sourceVolume: Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.ready ? Pipewire.defaultAudioSource.audio.volume : -1
    property bool sourceMuted: Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.ready ? Pipewire.defaultAudioSource.audio.muted : false

    onSourceVolumeChanged: root.flashSource()
    onSourceMutedChanged: root.flashSource()

    FileView {
        id: maxView
        path: root.pathFor("max_brightness")
        preload: true
    }

    FileView {
        id: actualView
        path: root.pathFor("actual_brightness")
        watchChanges: true
        preload: true
        onLoaded: root.readBacklight()
        onFileChanged: root.readBacklight()
    }

    Rectangle {
        id: card

        visible: Ui.osdShown
        opacity: visible ? 1 : 0
        width: 220
        height: column.implicitHeight + 24
        radius: 8
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        color: CatPalette.crust
        border.color: CatPalette.border
        border.width: 1

        Behavior on opacity {
            NumberAnimation {
                duration: 180
                easing.type: Easing.OutQuad
            }
        }

        Column {
            id: column
            anchors.centerIn: parent
            spacing: 6
            width: parent.width - 24

            Text {
                text: Ui.osdKind
                color: CatPalette.text
                font.family: CatPalette.uiFont
                font.pointSize: CatPalette.uiFontSize
            }

            Text {
                text: Ui.osdDetail
                color: CatPalette.text_dim
                font.family: CatPalette.monoFont
                font.pointSize: CatPalette.monoFontSize
            }

            Rectangle {
                width: column.width
                height: 4
                radius: 2
                color: CatPalette.surface

                Rectangle {
                    width: column.width * Math.max(0, Math.min(1, Ui.osdFraction))
                    height: parent.height
                    radius: parent.radius
                    color: CatPalette.accent
                }
            }
        }
    }

    Timer {
        id: hideTimer
        // One-shot by requirement: a repeating timer here would be the periodic wake-up §5 bans in
        // QML, and the card has nothing to re-read between two device events.
        interval: 1400
        repeat: false
        onTriggered: Ui.hideOsd()
    }
}
