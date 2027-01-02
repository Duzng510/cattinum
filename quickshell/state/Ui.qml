pragma Singleton

import QtQuick

// Shell-wide UI state. The card itself lives in osd/Osd.qml: this object only records that a card
// was asked for, so a widget that is not the OSD can dim or reflow without reading a device.
QtObject {
    id: root

    property bool osdShown: false
    property string osdKind: ""
    // The human-readable half (a percentage, "muted") and the 0..1 half, kept apart so a bar width
    // is never a string parse of what a label shows.
    property string osdDetail: ""
    property real osdFraction: 0

    function showOsd(kind, detail, fraction) {
        root.osdKind = kind;
        root.osdDetail = detail;
        root.osdFraction = fraction;
        root.osdShown = true;
    }

    function hideOsd() {
        root.osdShown = false;
    }
}
