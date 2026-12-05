// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// Port of ui/widget/presentation/notifications.ts: the Freedesktop timeout
// semantics the notification stack must get right, plus the urgency → CSS role
// map. QML's NotificationServer owns the daemon and its clock; this module only
// decides what a card says and when it is gone.

/** `expire_timeout < 0` never, `0` defers to the server default, else that many ms. */
export function effectiveTimeout(n, defaultTimeout) {
  if (n.expireTimeout < 0) return -1
  if (n.expireTimeout > 0) return n.expireTimeout
  return defaultTimeout
}

export function isExpired(n, now, defaultTimeout) {
  const t = effectiveTimeout(n, defaultTimeout)
  if (t < 0) return false
  return n.time + t <= now
}

/** Newest first by id (the daemon's monotonic key), expired ones dropped. */
export function stack(notifs, now, defaultTimeout) {
  return notifs
    .filter(n => !isExpired(n, now, defaultTimeout))
    .slice()
    .sort((a, b) => b.id - a.id)
}

export function cardModel(n) {
  return {
    title: n.summary,
    body: n.body,
    source: n.appName ?? "",
    urgency: n.urgency,
    actions: n.actions,
  }
}

/** 0 low, 1 normal, 2 critical — the class names are literals in the QML sheet. */
export function urgencyClass(urgency) {
  if (urgency >= 2) return "urg-critical"
  if (urgency <= 0) return "urg-low"
  return "urg-normal"
}

/** Every field a card paints, for the keyed repeater. */
export function cardKey(n) {
  return `${n.id}:${n.urgency}:${n.summary}:${n.body}`
}
