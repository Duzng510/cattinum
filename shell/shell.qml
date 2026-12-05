// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Entry point: `qs -p shell`. One Core (the daemon client) shared by one bar per
// screen; Variants adds or removes every surface on monitor hotplug. Panels are
// created per screen and only the matching (ShellState.panel, ShellState.panelScreen) pair
// is visible, so a monitor change can never strand an open popup.
import QtQuick
import Quickshell
import Quickshell.Io

import "lib/osd.mjs" as OsdM

ShellRoot {
    id: root

    Core { id: coreClient }
    Component.onCompleted: ShellState.core = coreClient

    // The notification surface claims org.freedesktop.Notifications, so like the
    // AGS van it exists only when the owner opts in for a nested run;
    // a plain session must never steal the bus name from the real daemon.
    readonly property bool notifdEnabled: (Quickshell.env("CATTINUM_NOTIFD") ?? "") === "1"

    Variants {
        model: Quickshell.screens
        Bar {
            required property var modelData
            targetScreen: modelData
            core: coreClient
        }
    }

    // Under every panel card: receives the click that lands outside an open
    // panel and closes it (creation order stacks panels above this sheet).
    Variants {
        model: Quickshell.screens
        ClickAway {
            required property var modelData
            targetScreen: modelData
        }
    }
    // Above the click-away sheet: the overview is a fullscreen surface of its own, so
    // it takes the clicks the smaller panels would hand to that sheet.
    Variants {
        model: Quickshell.screens
        WorkspaceOverview {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: root.notifdEnabled ? Quickshell.screens : []
        Notifications {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        Tooltip {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        Osd {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        MediaPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        NetworkPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        CalendarPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        LauncherPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        ClipboardPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        ScreenshotOverlay {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        SysPanel {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        QuickActions {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        Runner {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        Dock {
            required property var modelData
            targetScreen: modelData
        }
    }
    Variants {
        model: Quickshell.screens
        Wallpaper {
            required property var modelData
            targetScreen: modelData
        }
    }

    // External doors, the Quickshell equivalent of the AGS request handler:
    //   qs ipc call cattinum togglePanel calendar
    //   qs ipc call cattinum osd volume
    // A QML function with no declared return type is exposed as `void` (measured through
    // `qs ipc show`), and the ipc client then prints nothing for it — so a door whose verdict the
    // harness reads out of the reply must say `: string` or the scene classifies an empty answer.
    IpcHandler {
        target: "cattinum"

        function togglePanel(name: string) {
            ShellState.togglePanel(name, Quickshell.screens.length > 0 ? Quickshell.screens[0] : null);
        }
        function close() {
            ShellState.closePanel();
        }
        function panels(): string {
            return ShellState.panelNames.join(",");
        }
        function launcher(query: string): string {
            return ShellState.requestLauncher(query);
        }
        function calendar(delta: string): string {
            return ShellState.requestCalendar(delta);
        }
        function runner(input: string): string {
            return ShellState.requestRunner(input);
        }
        function screenshot(argv: string): string {
            return ShellState.requestScreenshot(argv);
        }
        function trayMenu(id: string): string {
            return ShellState.requestTrayMenu(id);
        }
        function osd(channel: string) {
            const view = OsdM.osdPreviewView(channel);
            if (view) ShellState.showOsd(view);
            return view ? "shown " + channel + " on " + Quickshell.screens.length + " monitor(s)"
                        : "no osd for \"" + channel + "\"";
        }
        function hideOsd() {
            ShellState.hideOsdNow();
            return "hidden on " + Quickshell.screens.length + " monitor(s)";
        }
        function tooltip(text: string) {
            ShellState.showTip(text, 120, Theme.barHeight, Quickshell.screens.length > 0 ? Quickshell.screens[0] : null);
        }
    }
}
