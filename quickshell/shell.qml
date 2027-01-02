import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "bar"
import "notifications"
import "osd"
import "services"
import "state"

// The config entry. Nothing here is installed into $XDG_CONFIG_HOME: the shell runs this file by
// path, and the row that launches it (T018, T021) owns that argv.
ShellRoot {
    PanelWindow {
        // `anchors` is a value type with four bools (left/right/top/bottom), not a list: a string list
        // silently anchors nothing and the compositor then centres an unanchored surface.
        anchors.top: true
        anchors.left: true
        anchors.right: true
        visible: true
        focusable: false
        color: "transparent"
        // A window sizes from its implicit size, so both have to be written here: implicitWidth 0 with
        // both horizontal anchors is the full-width strip, and the height is the bar's own content
        // height. Left unset, the window keeps its default 100x100 and clips the bar to three pills.
        implicitWidth: 0
        implicitHeight: bar.implicitHeight
        exclusiveZone: bar.implicitHeight
        WlrLayershell.namespace: "cattinum-bar"

        Bar {
            id: bar
            anchors.fill: parent
        }
    }

    FloatingWindow {
        // The card owns its own hide deadline; this window only follows the state object.
        visible: Ui.osdShown
        // QuickShell 0.3.2 sizes a window from its implicit size and warns on `width`/`height` here.
        implicitWidth: 240
        implicitHeight: 96
        color: "transparent"
        // No `WlrLayershell` attachment here: a FloatingWindow has no layer-shell surface behind it, and
        // writing one aborts the config cascade without printing an error, killing every object created
        // after it. The row `window geometry` keeps this off the tree.

        Osd {
            anchors.fill: parent
        }
    }

    // The notification surface owns its window, its bus guard and its own visibility, because all three
    // depend on an answer that arrives after the config loads.
    Notifications {
        // Cards hang below the bar rather than under it, and the gap is the bar's own height instead of
        // a second constant that can drift from it.
        topMargin: bar.implicitHeight
    }

    // One refresh per workspace switch, asked for by a compositor event. The alternative §5 forbids
    // is a timer that re-asks on a schedule; `subscribe` would be the third way and stays Reserved
    // until the daemon row that emits it lands.
    Connections {
        target: Hyprland

        function onFocusedWorkspaceChanged() {
            CoreClient.refresh();
        }
    }
}
