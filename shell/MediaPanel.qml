// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The media card (ui/widget/Media.tsx): primary Mpris player, progress, honest
// time label, and controls gated on the player's own capabilities. Quickshell's
// MprisPlayer reports seconds; `lib/media.mjs` works in microseconds, so the
// adapter multiplies at this one boundary.
import QtQuick
import Quickshell
import Quickshell.Services.Mpris

import "lib/media.mjs" as Media

PanelFrame {
    id: mediaPanel
    panelName: "media"
    panelWidth: 320
    panelHeight: 148

    property var players: Mpris.players.values
    property var mprisPrimary: {
        const list = players;
        if (!list || list.length === 0) return null;
        for (const p of list) if (p.isPlaying) return p;
        return list[0];
    }

    function plain(p) {
        return {
            identity: p.identity,
            title: p.trackTitle,
            artist: p.trackArtist,
            album: p.trackAlbum,
            playbackStatus: p.isPlaying ? "Playing" : "Paused",
            position: (p.position ?? 0) * 1e6,
            length: (p.length ?? 0) * 1e6,
            canPlay: p.canPlay,
            canPause: p.canPause,
            canGoNext: p.canGoNext,
        };
    }

    property var card: mprisPrimary ? Media.cardFromPlayer(plain(mprisPrimary)) : null

    Column {
        width: parent.width
        spacing: 6

        Text {
            width: parent.width
            text: mediaPanel.card ? mediaPanel.card.title : "Nothing playing"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontTitle
            font.bold: true
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            text: mediaPanel.card ? (mediaPanel.card.artist + (mediaPanel.card.album ? " — " + mediaPanel.card.album : "")) : ""
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
            elide: Text.ElideRight
        }

        Rectangle {
            width: parent.width
            height: 4
            radius: 2
            color: Theme.surfaceSunken

            Rectangle {
                height: parent.height
                radius: 2
                width: parent.width * (mediaPanel.card ? mediaPanel.card.progress : 0)
                color: Theme.accent
            }
        }
        Text {
            text: Media.mediaTimeLabel(mediaPanel.card)
            color: Theme.muted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontMeta
        }

        Row {
            spacing: 8
            Rectangle {
                width: 34
                height: 26
                radius: Theme.radius
                color: playArea.containsMouse ? Theme.surfaceSunken : "transparent"
                border.width: 1
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: Media.playGlyph(mediaPanel.card)
                    color: Media.canTogglePlayback(mediaPanel.card) ? Theme.fg : Theme.muted
                    font.pixelSize: Theme.fontBody
                }
                MouseArea {
                    id: playArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: Media.canTogglePlayback(mediaPanel.card)
                    onEntered: ShellState.showTipAt(playArea, Media.playTooltip(mediaPanel.card), mediaPanel.targetScreen)
                    onExited: ShellState.hideTip()
                    onClicked: if (mediaPanel.mprisPrimary) mediaPanel.mprisPrimary.togglePlaying()
                }
            }
            Rectangle {
                width: 34
                height: 26
                radius: Theme.radius
                color: nextArea.containsMouse ? Theme.surfaceSunken : "transparent"
                border.width: 1
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: "⏭"
                    color: Media.canGoNextAction(mediaPanel.card) ? Theme.fg : Theme.muted
                    font.pixelSize: Theme.fontBody
                }
                MouseArea {
                    id: nextArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    enabled: Media.canGoNextAction(mediaPanel.card)
                    onEntered: ShellState.showTipAt(nextArea, Media.nextTooltip(mediaPanel.card), mediaPanel.targetScreen)
                    onExited: ShellState.hideTip()
                    onClicked: if (mediaPanel.mprisPrimary) mediaPanel.mprisPrimary.next()
                }
            }
        }
    }
}
