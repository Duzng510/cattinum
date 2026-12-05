// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The runner (ui/widget/Runner.tsx, T073): an allowlist door, not a shell. The
// verdict and the status line come from `lib/runner.mjs`; a run is dispatched as
// `hl.dsp.exec_cmd(…)` through the same door every other click uses (D-037), so
// nothing here is built from a string the allowlist did not pass first. Divergence:
// the AGS runner floated centered; this one reuses the shell's right-anchored frame
// so Escape/focus/one-open-panel behave exactly like the other popups.
import QtQuick
import Quickshell
import Quickshell.Hyprland

import "lib/runner.mjs" as Runner
import "lib/dispatch.mjs" as Door

PanelFrame {
    id: runnerPanel
    panelName: "runner"
    centered: true
    panelWidth: 360
    panelHeight: 220

    property string query: ""
    property string status: Runner.PROMPT
    readonly property var suggestions: Runner.suggestFor(query, () => true)

    onVisibleChanged: {
        if (visible) {
            input.text = "";
            query = "";
            status = Runner.PROMPT;
            input.forceActiveFocus();
        }
    }

    function submitText(text) {
        const verdict = Runner.resolve(text);
        let sent = false;
        if (verdict.kind === "run") {
            const request = Door.execRequest(verdict.command);
            sent = request ? Hyprland.dispatch(request) : false;
        }
        status = Runner.statusText(verdict, sent);
        if (verdict.kind === "run") {
            input.text = "";
            query = "";
            ShellState.closePanel();
        }
        return verdict.kind === "run" && sent ? "dispatched" : "blocked";
    }

    function submit() {
        runnerPanel.submitText(input.text);
    }

    // Capture seam (nested.sh T029): answer with the allowlist verdict, never a
    // process status — `dispatched` means the compositor took the request.
    Component.onCompleted: ShellState.runnerHook = function (text) {
        return runnerPanel.submitText(text);
    }

    Column {
        width: parent.width
        spacing: 6

        Text {
            text: "Run"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            font.bold: true
        }

        Rectangle {
            width: parent.width
            height: 32
            radius: Theme.radius
            color: Theme.surfaceSunken
            border.width: 1
            border.color: input.activeFocus ? Theme.focusRing : Theme.border

            TextInput {
                id: input
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.fg
                selectionColor: Theme.accent
                selectedTextColor: Theme.bg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontBody
                focus: true
                onTextChanged: runnerPanel.query = text
                onAccepted: runnerPanel.submit()
                Keys.onEscapePressed: ShellState.closePanel()
            }
        }

        Text {
            width: parent.width
            text: runnerPanel.status
            color: runnerPanel.status.startsWith("blocked") ? Theme.danger : Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            elide: Text.ElideRight
        }

        Repeater {
            model: runnerPanel.suggestions
            delegate: Rectangle {
                required property var modelData
                width: runnerPanel.width
                height: 26
                radius: Theme.radius
                color: rowArea.containsMouse ? Theme.surfaceSunken : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.hoverMs } }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name + (modelData.available ? "" : "  (missing)")
                    color: modelData.available ? Theme.fg : Theme.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontBody
                }
                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        input.text = modelData.name;
                        input.forceActiveFocus();
                    }
                }
            }
        }
    }
}
