pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The shell's one connection to cattinum-core. Frame names and shapes come from
// docs/ipc-protocol.md; nothing is invented here, and no Reserved name (`subscribe`,
// `set_profile`) is written or read before the row that produces it.
QtObject {
    id: root

    property int protocol: 0
    property bool daemonAlive: false
    // The snapshot reply is kept as the object the daemon answered with rather than copied into
    // per-field properties: a field joins the contract in the same PR that produces it, so a
    // client that only reads the fields it asks about never has to change when one appears.
    property var snapshot: ({})

    property int requestId: 0

    readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "") + "/cattinum/core.sock"

    function send(obj) {
        if (!root.bus.connected)
            return false;
        root.requestId += 1;
        root.bus.write(JSON.stringify({ "id": root.requestId, "type": obj.type }) + "\n");
        return true;
    }

    function hello() {
        return root.send({ "type": "hello" });
    }

    function refresh() {
        return root.send({ "type": "snapshot" });
    }

    function onLine(line) {
        if (line.length === 0)
            return;
        let frame = null;
        try {
            frame = JSON.parse(line);
        } catch (e) {
            // An unparsable line is the daemon's parse_error answer or a torn write. Neither is a
            // reason to stop reading: the connection stays open across both.
            return;
        }
        if (frame.type !== "reply" || !frame.reply)
            return;
        if (frame.reply.hello) {
            root.protocol = frame.reply.hello.protocol;
            root.daemonAlive = true;
        }
        if (frame.reply.snapshot) {
            root.snapshot = frame.reply.snapshot;
            root.daemonAlive = true;
        }
    }

    // QtObject has no default property, so the stream and its parser are held as typed properties
    // rather than declared as children. Assigning to a property keeps both objects alive.
    property SplitParser lines: SplitParser {
        splitMarker: "\n"
        // The handler parameter is named here instead of left as the implicit `data` so the body
        // says which buffer it means.
        onRead: (frameLine) => root.onLine(frameLine)
    }

    property Socket bus: Socket {
        path: root.socketPath
        parser: root.lines
        onConnectionStateChanged: if (connected)
            root.hello();
    }
}
