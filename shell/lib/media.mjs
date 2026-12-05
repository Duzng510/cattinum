// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/media.ts. AGS/Astal Mpris reports position and
// length in microseconds; Quickshell's MprisPlayer exposes seconds (its own
// conversion), so `cardFromPlayer` takes microseconds and the QML adapter
// multiplies by 1e6 — the one place the unit is reconciled, and the test pins it.

export function cardFromPlayer(p) {
  const progress = p.length > 0 ? Math.min(1, Math.max(0, p.position / p.length)) : 0
  return {
    identity: p.identity,
    title: p.title,
    artist: p.artist,
    album: p.album,
    playing: p.playbackStatus === "Playing",
    progress,
    canGoNext: p.canGoNext,
    canToggle: p.canPlay || p.canPause,
    elapsedUs: p.position,
    durationUs: p.length,
    durationKnown: p.length > 0,
  }
}

/** The card shows the playing player, else the first, else nothing. */
export function primaryPlayer(players) {
  return players.find(p => p.playbackStatus === "Playing") ?? players[0] ?? null
}

/** Microseconds → "m:ss"; unknown or negative renders "--:--", never a made-up time. */
export function formatClock(microseconds) {
  if (!Number.isFinite(microseconds) || microseconds < 0) return "--:--"
  const totalSeconds = Math.floor(microseconds / 1_000_000)
  const minutes = Math.floor(totalSeconds / 60)
  const seconds = totalSeconds % 60
  return `${minutes}:${String(seconds).padStart(2, "0")}`
}

export function mediaTimeLabel(card) {
  if (!card) return "--:-- / --:--"
  const elapsed = formatClock(card.elapsedUs)
  const duration = card.durationKnown ? formatClock(card.durationUs) : "--:--"
  return `${elapsed} / ${duration}`
}

export function canTogglePlayback(card) {
  return card !== null && card.canToggle
}

export function canGoNextAction(card) {
  return card !== null && card.canGoNext
}

export function playGlyph(card) {
  return card?.playing ? "⏸" : "▶"
}

export function playTooltip(card) {
  if (!card) return "No media player"
  if (!card.canToggle) return "This player cannot play or pause"
  return card.playing ? "Pause playback" : "Play playback"
}

export function nextTooltip(card) {
  if (!card) return "No media player"
  if (!card.canGoNext) return "This player cannot go to the next track"
  return "Next track"
}
