pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Wayland
import "../theme"

// The notification surface, plus the one guard that decides whether this shell may hold the bus name at
// all. QuickShell's NotificationServer takes the name for as long as the object lives, so yielding to
// another server is a *construction* order rather than a flag on the server: the object stays uncreated
// until the ask below has answered that nobody else holds the name (§214).
PanelWindow {
    id: root

    // shell.qml passes the bar's own height so a card never hides under the bar it shares the top edge
    // with; zero is the value that leaves the window in the corner on its own.
    property real topMargin: 0

    // `anchors` is a value type of four bools (left/right/top/bottom), not a string list: the list form
    // anchors nothing and the compositor centres the surface. A window with no implicit size keeps its
    // default 100x100, which is why the stack below is what sizes this window.
    anchors.top: true
    anchors.right: true
    implicitWidth: stack.implicitWidth
    implicitHeight: stack.implicitHeight
    exclusiveZone: 0
    focusable: false
    color: "transparent"
    WlrLayershell.namespace: "cattinum-notifications"

    // A card is the only reason this window exists, so an empty bus leaves no surface on any monitor.
    visible: root.live > 0

    // The interface the shell would claim, in one literal that the ask, the decision and the log line
    // all read. §245 requires this name to be greppable, and docs/tasks/T011-notifications.md cites it.
    readonly property string iface: "org.freedesktop.Notifications"

    // Three states instead of two: an ask that never answered is not an answer that the name is free,
    // and a shell that claims on a failed ask is the replace-owner §214 forbids.
    property bool asked: false
    property bool ownerTaken: false
    property bool mayClaim: false

    // The server, once the guard has allowed it to exist. Null is the deferred state.
    property NotificationServer server: null
    property int live: 0

    // busctl answers an `as` reply as space-separated quoted tokens, so an owned name is only ever
    // present as one whole quoted token. Comparing whole tokens is what stops this guard from deferring
    // to a longer name that merely starts with the same text.
    function holdsName(reply, name) {
        const token = '"' + name + '"';
        for (const word of reply.split(/\s+/)) {
            if (word === token)
                return true;
        }
        return false;
    }

    function answer(reply) {
        root.asked = true;
        if (root.holdsName(reply, root.iface)) {
            // Yield, and say so: §214 asks for a deferral that leaves a trace, not a silent branch.
            root.ownerTaken = true;
            console.warn("cattinum: " + root.iface + " already has an owner, so the shell leaves it alone");
            return;
        }
        root.mayClaim = true;
    }

    // Typed so the linter checks the members against the installed type info instead of passing a `var`
    // straight through: `closed` is what makes the count follow the bus rather than a clock.
    function arrive(incoming: Notification) {
        // Without this the notification is delivered and forgotten: `trackedNotifications` only lists the
        // ones an owner marked, so an untracked arrival leaves the repeater empty and the window collapses
        // to its own padding (the 16x50 sliver measured in docs/tasks/T011-notifications.md).
        incoming.tracked = true;
        root.live += 1;
        incoming.closed.connect(() => {
            if (root.live > 0)
                root.live -= 1;
        });
    }

    function dismiss(note) {
        if (note)
            note.dismiss();
    }

    Component {
        id: serverComponent

        // Constructing this object is the claim, so it exists only under the guard below.
        NotificationServer {
            id: serverObject

            // A reload that kept the previous server would leave one process holding the name twice, so
            // the object is rebuilt along with the rest of the config.
            keepOnReload: false

            Component.onCompleted: root.server = serverObject
            onNotification: (incoming) => root.arrive(incoming)
        }
    }

    Loader {
        id: serverLoader
        visible: false
        active: root.mayClaim
        sourceComponent: serverComponent
    }

    // The ask runs once, when the config loads, and its exit is what wakes the decision. Re-asking on a
    // timer is the periodic wake-up §5 bans in QML, and a name that changes hands mid-session is a
    // reload's business, not a poll's.
    Process {
        id: probe

        // By name, so the compositor's PATH decides which busctl ran, exactly like the autostart
        // registrations §214 pins to a name rather than a path.
        command: ["busctl", "--user", "--no-pager", "call", "org.freedesktop.DBus",
                  "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames"]
        stdout: StdioCollector {
            id: probeOut
        }
        onExited: (code, status) => root.answer(code === 0 ? probeOut.text : "")
    }

    Component.onCompleted: probe.running = true

    Column {
        id: stack
        spacing: 6
        padding: 8
        // The bar gap is padding rather than the window's `margins`: QuickShell exports `Margins` as an
        // opaque value type, so a `margins.top` binding is invisible to qmllint and would sit outside the
        // member law that grades this tree, while padding is part of the stack's own implicit height.
        topPadding: root.topMargin + 8

        // The rows come from the server's own model, so a notification the bus drops leaves the list
        // without anything in the shell having to re-read it.
        Repeater {
            model: root.server ? root.server.trackedNotifications : null

            delegate: Rectangle {
                id: card

                // `var` on purpose: a delegate whose required property does not materialise aborts the
                // whole config load, which is a black screen rather than a missing card.
                required property var modelData

                // The window sizes from this delegate's *implicit* size, and a Rectangle's implicit size
                // ignores its own `width`/`height`: written without these two the stack collapses to its
                // padding and the card is clipped to a 16x50 sliver.
                implicitWidth: 320
                implicitHeight: body.implicitHeight + 20
                width: implicitWidth
                height: implicitHeight
                radius: 8

                // QuickShell 0.3.2 delivers `expireTimeout` and then never acts on it: a card asked to die
                // in 3s sat there for 12s, tracked and untracked alike. A negative value is the freedesktop
                // "server decides" sentinel a client leaves out, which is what 5000 stands for here, while
                // 0 is an explicit request to stay and `resident` is one to survive any deadline.
                readonly property int deadline: card.modelData && !card.modelData.resident ?
                    (card.modelData.expireTimeout < 0 ? 5000 : card.modelData.expireTimeout) : 0

                // One-shot, and it reads nothing when it fires: §208 bans the periodic wake-up, not the
                // countdown of an event the bus already handed over. Both bindings follow the row, so a
                // client that replaces the card re-arms it with the new timeout or disarms it with a zero.
                Timer {
                    id: expiry
                    interval: card.deadline
                    running: card.deadline > 0
                    repeat: false
                    onTriggered: {
                        if (card.modelData)
                            card.modelData.expire()
                    }
                }

                color: CatPalette.crust
                border.color: CatPalette.border
                border.width: 1

                Column {
                    id: body
                    x: 10
                    y: 10
                    width: card.width - 20
                    spacing: 3

                    Text {
                        width: body.width
                        elide: Text.ElideRight
                        text: card.modelData.summary
                        color: CatPalette.text
                        font.family: CatPalette.uiFont
                        font.pointSize: CatPalette.uiFontSize
                    }

                    // Wrapped rather than elided: the message body is the payload, so a long one grows the
                    // card instead of losing its tail.
                    Text {
                        width: body.width
                        wrapMode: Text.Wrap
                        text: card.modelData.body
                        color: CatPalette.text_dim
                        font.family: CatPalette.uiFont
                        font.pointSize: CatPalette.uiFontSize
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.dismiss(card.modelData)
                }
            }
        }
    }
}
