// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The shell's only colour and metric literals — the same role table the AGS
// stylesheet carried (ui/style/tokens.ts), so a retheme touches one file.
pragma Singleton
import QtQuick
import Quickshell

QtObject {
    readonly property color bg: "#1b1b20"
    readonly property color surfaceSunken: "#141418"
    readonly property color surface: "#26262c"
    readonly property color fg: "#e8e8ea"
    readonly property color accent: "#ff9f0a"
    readonly property color muted: "#7a7a85"
    readonly property color success: "#7fd88f"
    readonly property color danger: "#e06c75"
    readonly property color info: "#7aa2f7"
    readonly property color focusRing: "#ff9f0a"
    readonly property color border: "#3a3a44"

    readonly property int barHeight: 32
    // Gap between the bar's lower edge and a panel card (and the OSD plate).
    readonly property int panelGap: 12
    readonly property int radius: 6
    readonly property int radiusCard: 10
    readonly property int gap: 4
    readonly property int pad: 8
    readonly property int pillInset: 5
    readonly property int iconLabelGap: 4
    readonly property int iconPx: 16
    readonly property int iconLargePx: 20

    // Chart geometry from the AGS tokens (ui/style/tokens.ts): the syspanel's two
    // 240×40 strips with 8 px bars.
    readonly property int chartWidth: 240
    readonly property int chartHeight: 40
    readonly property int chartBarWidth: 8

    readonly property int fontBody: 13
    readonly property int fontTitle: 14
    readonly property int fontMeta: 11

    readonly property real selectDimAlpha: 0.55

    // The overview sheet: how much of the desktop shows through it, and the shortest
    // workspace card the grid draws (a taller one grows with its window chips).
    readonly property real overviewScrim: 0.92
    readonly property int overviewCardHeight: 96

    // Motion knobs mirror the AGS env doors: a reduced-motion preference lands the
    // final frame now, and CATTINUM_EXIT_MS is the capture's exit-duration lever.
    readonly property bool reducedMotion: {
        const v = Quickshell.env("CATTINUM_REDUCED_MOTION");
        return v !== undefined && v !== null && v !== "" && v !== "0";
    }
    readonly property int enterMs: reducedMotion ? 0 : (Number(Quickshell.env("CATTINUM_PANEL_ENTER_MS")) || 140)
    readonly property int exitMs: reducedMotion ? 0 : (Number(Quickshell.env("CATTINUM_EXIT_MS")) || 120)
    readonly property int hoverMs: reducedMotion ? 0 : 120

    // The one authoritative bar refresh period (ui-tick.ts): one variable
    // freezes the whole bar, which the capture controls rely on.
    readonly property int tickMs: {
        const raw = Quickshell.env("CATTINUM_UI_TICK_MS");
        if (!raw || !/^[0-9]+$/.test(raw)) return 1000;
        return Math.max(100, Number(raw));
    }

    readonly property string fontFamily: "Sans"
}
