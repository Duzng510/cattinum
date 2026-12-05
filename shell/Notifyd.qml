// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

// The shell's single notification daemon. It must exist exactly once for the
// whole session (one org.freedesktop.Notifications owner), so it lives in a
// singleton rather than in each per-screen stack. `cards` is the newest-first
// plain list the surfaces paint.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Notifications

NotificationServer {
    id: notifyd

    property var cards: []

    function refresh() {
        const list = notifyd.trackedNotifications.values.slice();
        list.sort((a, b) => b.id - a.id);
        notifyd.cards = list;
    }

    onTrackedNotificationsChanged: refresh()
    Component.onCompleted: refresh()
}
