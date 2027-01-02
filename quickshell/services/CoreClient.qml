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
    // Set instead of thrown: a daemon on another revision is a fact the bar displays, not a reason for
    // the shell to stop.
    property bool protocolMismatch: false
    // The snapshot reply is kept as the object the daemon answered with rather than copied into
    // per-field properties: a field joins the contract in the same PR that produces it, so a
    // client that only reads the fields it asks about never has to change when one appears.
    property var snapshot: ({})

    property int requestId: 0

    // docs/ipc-protocol.md's Versioning section bumps this and protocol::PROTOCOL together, and the
    // IPC client row requires the two numbers to be equal. It is pinned rather than read from the
    // reply because a client that trusts whatever version it is answered has nothing to check.
    readonly property int expectedProtocol: 1

    readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "") + "/cattinum/core.sock"

    // Ids this client asked the daemon to echo and has not been answered for. An answer whose id was
    // never sent is a torn or foreign line, and it must not be able to declare the daemon alive.
    property var waiting: ({})

    function send(obj) {
        if (!root.bus.connected)
            return false;
        root.requestId += 1;
        root.waiting[root.requestId] = true;
        root.bus.write(JSON.stringify({ "id": root.requestId, "type": obj.type }) + "\n");
        return true;
    }

    function hello() {
        return root.send({ "type": "hello" });
    }

    function refresh() {
        // A daemon that died and came back leaves this client holding a closed socket, and the only
        // way to notice without a wake-up on a clock is to ask when something else already woke the
        // shell: `connected` is writable in QuickShell.Io, so this line is a connect request rather
        // than a poll. Whether a live session recovers is a --live observation, not a claim here.
        if (!root.bus.connected) {
            root.bus.connected = true;
            return false;
        }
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
        if (frame.type !== "reply" && frame.type !== "error")
            return;
        // The release comes before the dispatch, not after it: a refusal carries an echoed `id` too, and
        // an id left waiting for an answer that will never be re-sent is a request this client stops
        // believing in forever.
        if (!root.waiting[frame.id])
            return;
        delete root.waiting[frame.id];
        if (frame.type !== "reply" || !frame.reply)
            return;
        if (frame.reply.hello) {
            root.protocol = frame.reply.hello.protocol;
            root.protocolMismatch = frame.reply.hello.protocol !== root.expectedProtocol;
            // Nothing from a daemon this client does not share a revision with is interpreted, so the
            // snapshot branch below stays shut until a matching hello answers.
            root.daemonAlive = !root.protocolMismatch;
        }
        if (frame.reply.snapshot && !root.protocolMismatch) {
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
