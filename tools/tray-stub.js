// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510
//
// A minimal StatusNotifierItem for the tray evidence. It owns a
// bus name, exports /StatusNotifierItem, and registers with the watcher that
// AstalTray hosts on the private session bus. It stays alive until the harness
// closes it (its pid is recorded in a pidfile), so the tray item is real — the
// frame is credited to a live D-Bus registration, not to a faked image. Run it
// only against the nested run's DBUS_SESSION_BUS_ADDRESS, never the desktop bus.
//
// When `SNI_MENU=1` is in the environment the item also advertises a
// context menu, exactly as a real tray app does — the `Menu` object-path property and
// `ItemIsMenu` on the SNI, plus a live `com.canonical.dbusmenu` tree on the same bus name.
// libastal-tray feeds that path to its `libappmenu-glib-translator` importer
// (`dbus_menu_importer_new`, measured in libastal-tray.so.0.1.0), whose GetLayout reply is what
// becomes `TrayItem.menu_model`. Without the flag the item is byte-for-byte the plain stub, so the
// already-landed tray evidence does not move.

const Gio = imports.gi.Gio;
const GLib = imports.gi.GLib;

// The menu is opt-in: only the tray-menu scene sets SNI_MENU, so every other scene keeps the
// plain click-activates item the evidence measured.
const WANT_MENU = GLib.getenv('SNI_MENU') === '1';

// The SNI interface, declared the way libastal's watcher introspects it: the
// scalar properties it reads to build a TrayItem, plus the three no-arg-effect
// methods a click can reach. No ToolTip/IconPixmap — an item with only these
// still registers and paints, which is all the evidence needs. `Menu` (an object
// path) is advertised only when a menu is wanted, so a client never reads a property we refuse.
const INTROSPECTION =
  '<node>' +
  '<interface name="org.kde.StatusNotifierItem">' +
  '<property name="Category" type="s" access="read"/>' +
  '<property name="Id" type="s" access="read"/>' +
  '<property name="Title" type="s" access="read"/>' +
  '<property name="Status" type="s" access="read"/>' +
  '<property name="IconName" type="s" access="read"/>' +
  '<property name="ItemIsMenu" type="b" access="read"/>' +
  (WANT_MENU ? '<property name="Menu" type="o" access="read"/>' : '') +
  '<method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>' +
  '<method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>' +
  '<method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>' +
  '</interface>' +
  '</node>';

// Values are the harness's own (L6): a fixed Id, a neutral Title, Active status
// (not NeedsAttention, which would add accent pixels and confound the bar band),
// and an icon name the theme carries so the button paints a real glyph.
const PROPS = {
  Category: new GLib.Variant('s', 'Application'),
  Id: new GLib.Variant('s', 'cattinum-evidence-sni'),
  Title: new GLib.Variant('s', 'Cattinum tray stub'),
  Status: new GLib.Variant('s', 'Active'),
  IconName: new GLib.Variant('s', 'audio-x-generic'),
  // With a menu advertised, a left-click is the menu, so the item must say so; the label set below
  // is what the capture proves is populated. Without the flag, `false` keeps the plain behaviour.
  ItemIsMenu: new GLib.Variant('b', WANT_MENU),
};
if (WANT_MENU) PROPS.Menu = new GLib.Variant('o', '/Menu');

const node = Gio.DBusNodeInfo.new_for_xml(INTROSPECTION);
const iface = node.interfaces[0];

const bus = Gio.bus_get_sync(Gio.BusType.SESSION, null);

// register_object routes org.freedesktop.DBus.Properties here when no
// get_property hook is given, so GetAll — the call the watcher makes to read the
// item — is answered from PROPS.
function onMethod(conn, sender, path, ifaceName, method, params, invocation) {
  if (ifaceName === 'org.freedesktop.DBus.Properties') {
    if (method === 'Get') {
      const name = params.get_child_value(1).unpack();
      const v = PROPS[name];
      if (v) invocation.return_value(new GLib.Variant('(v)', [v]));
      else invocation.return_dbus_error('org.freedesktop.DBus.Error.UnknownProperty', name);
      return;
    }
    if (method === 'GetAll') {
      invocation.return_value(new GLib.Variant('(a{sv})', [PROPS]));
      return;
    }
    invocation.return_value(null);
    return;
  }
  // Activate / SecondaryActivate / ContextMenu: no side effect for a stub.
  invocation.return_value(null);
}

bus.register_object('/StatusNotifierItem', iface, onMethod, null, null);

// ---------------------------------------------------------------------------
// com.canonical.dbusmenu — the menu tree the importer turns into menu_model.
// ---------------------------------------------------------------------------

// The layout the translator will walk: a root submenu carrying three entries, one a separator. This
// is a fixed, harness-owned set (L6 — no real app, no home path): enough structure that a frame can
// prove the model arrived populated and non-empty, not a single synthetic row.
const MENU = {
  id: 0,
  props: { type: 'standard', visible: true, enabled: true, 'children-display': 'submenu' },
  children: [
    { id: 1, props: { type: 'standard', visible: true, enabled: true, label: 'Show window' }, children: [] },
    { id: 2, props: { type: 'separator', visible: true, enabled: true }, children: [] },
    { id: 3, props: { type: 'standard', visible: true, enabled: true, label: 'Quit' }, children: [] },
  ],
};

// (ia{sv}av): item id, its property dict, and its children each wrapped as a variant of this same
// type. Built recursively so the tree shape the client expects is exact — a malformed nesting is the
// failure the translator's own error string warns about ("layout ... should be '(ia{sv}av)'").
function propsVariant(props) {
  const out = {};
  for (const key of Object.keys(props)) {
    const v = props[key];
    out[key] = typeof v === 'boolean'
      ? new GLib.Variant('b', v)
      : new GLib.Variant('s', String(v));
  }
  return new GLib.Variant('a{sv}', out);
}
function layoutVariant(item) {
  const kids = item.children.map(layoutVariant);
  const childArr = new GLib.Variant('av', kids);
  return new GLib.Variant('(ia{sv}av)', [item.id, propsVariant(item.props), childArr]);
}
function collectProps(item, acc) {
  acc.push([item.id, new GLib.Variant('as', []), propsVariant(item.props)]);
  for (const c of item.children) collectProps(c, acc);
  return acc;
}

const DBUSMENU_INTROSPECTION =
  '<node>' +
  '<interface name="com.canonical.dbusmenu">' +
  '<property name="Version" type="i" access="read"/>' +
  '<property name="TextDirection" type="s" access="read"/>' +
  '<property name="Status" type="s" access="read"/>' +
  '<property name="IconThemePath" type="as" access="read"/>' +
  '<method name="GetLayout">' +
  '<arg type="i" name="parentId" direction="in"/>' +
  '<arg type="i" name="recursionDepth" direction="in"/>' +
  '<arg type="as" name="propertyNames" direction="in"/>' +
  '<arg type="u" name="revision" direction="out"/>' +
  '<arg type="(ia{sv}av)" name="layout" direction="out"/>' +
  '</method>' +
  '<method name="GetGroupProperties">' +
  '<arg type="ai" name="ids" direction="in"/>' +
  '<arg type="as" name="propertyNames" direction="in"/>' +
  '<arg type="a(isva{sv})" name="properties" direction="out"/>' +
  '</method>' +
  '<method name="GetProperty">' +
  '<arg type="i" name="id" direction="in"/>' +
  '<arg type="s" name="name" direction="in"/>' +
  '<arg type="v" name="value" direction="out"/>' +
  '</method>' +
  '<method name="AboutToShow">' +
  '<arg type="i" name="id" direction="in"/>' +
  '<arg type="b" name="needUpdate" direction="out"/>' +
  '</method>' +
  '<method name="AboutToShowGroup">' +
  '<arg type="ai" name="ids" direction="in"/>' +
  '<arg type="ai" name="updateErrors" direction="out"/>' +
  '</method>' +
  '<method name="Event">' +
  '<arg type="i" name="id" direction="in"/>' +
  '<arg type="s" name="eventId" direction="in"/>' +
  '<arg type="s" name="groupId" direction="in"/>' +
  '<arg type="v" name="data" direction="in"/>' +
  '<arg type="b" name="needUpdate" direction="out"/>' +
  '</method>' +
  '<method name="EventGroup">' +
  '<arg type="a(isvu)" name="events" direction="in"/>' +
  '<arg type="ai" name="idErrors" direction="out"/>' +
  '</method>' +
  '<signal name="ItemsPropertiesUpdated">' +
  '<arg type="a(isv)" name="items" direction="out"/>' +
  '<arg type="aiasv" name="removedProps" direction="out"/>' +
  '</signal>' +
  '<signal name="LayoutUpdated">' +
  '<arg type="u" name="revision" direction="out"/>' +
  '<arg type="i" name="parent" direction="out"/>' +
  '</signal>' +
  '</interface>' +
  '</node>';

const dbusmenuNode = Gio.DBusNodeInfo.new_for_xml(DBUSMENU_INTROSPECTION);
const dbusmenuIface = dbusmenuNode.interfaces[0];

function onDBusMenu(conn, sender, path, ifaceName, method, params, invocation) {
  if (ifaceName === 'org.freedesktop.DBus.Properties') {
    if (method === 'Get') {
      const name = params.get_child_value(1).unpack();
      const v = {
        Version: new GLib.Variant('i', 3),
        TextDirection: new GLib.Variant('s', 'ltr'),
        Status: new GLib.Variant('s', 'normal'),
        IconThemePath: new GLib.Variant('as', []),
      }[name];
      if (v) invocation.return_value(new GLib.Variant('(v)', [v]));
      else invocation.return_dbus_error('org.freedesktop.DBus.Error.UnknownProperty', name);
      return;
    }
    if (method === 'GetAll') {
      invocation.return_value(new GLib.Variant('(a{sv})', [{
        Version: new GLib.Variant('i', 3),
        TextDirection: new GLib.Variant('s', 'ltr'),
        Status: new GLib.Variant('s', 'normal'),
        IconThemePath: new GLib.Variant('as', []),
      }]));
      return;
    }
    invocation.return_value(null);
    return;
  }
  switch (method) {
    case 'GetLayout':
      invocation.return_value(new GLib.Variant('(u(ia{sv}av))', [0, layoutVariant(MENU)]));
      return;
    case 'GetGroupProperties': {
      const rows = collectProps(MENU, []).map(r => [r[0], r[1], r[2]]);
      invocation.return_value(new GLib.Variant('a(isva{sv})', rows));
      return;
    }
    case 'AboutToShow':
      invocation.return_value(new GLib.Variant('(b)', [false]));
      return;
    case 'AboutToShowGroup':
      invocation.return_value(new GLib.Variant('(ai)', [[]]));
      return;
    case 'Event':
      invocation.return_value(new GLib.Variant('(b)', [false]));
      return;
    case 'EventGroup':
      invocation.return_value(new GLib.Variant('(ai)', [[]]));
      return;
    case 'GetProperty':
      invocation.return_value(new GLib.Variant('(v)', [new GLib.Variant('s', '')]));
      return;
    default:
      invocation.return_value(null);
      return;
  }
}

if (WANT_MENU) {
  bus.register_object('/Menu', dbusmenuIface, onDBusMenu, null, null);
}

const busName = 'org.kde.StatusNotifierItem-' + GLib.getenv('SNI_TOKEN');

Gio.bus_own_name(
  Gio.BusType.SESSION,
  busName,
  Gio.BusNameOwnerFlags.NONE,
  null,
  function (conn, name) {
    // Only once the name is ours can the watcher resolve it; register now,
    // synchronously — call_sync takes the nine arguments the async call would
    // extend with a callback we do not need here.
    try {
      conn.call_sync(
        'org.kde.StatusNotifierWatcher',
        '/StatusNotifierWatcher',
        'org.kde.StatusNotifierWatcher',
        'RegisterStatusNotifierItem',
        new GLib.Variant('(s)', [name]),
        null,
        Gio.DBusCallFlags.NONE,
        -1,
        null,
      );
    } catch (e) {
      logError(e, 'tray-stub: RegisterStatusNotifierItem failed');
      imports.system.exit(1);
    }
  },
  null,
);

// Stay resident until the harness closes this pid; the item is live only while
// this loop runs. The harness unregisters us from the watcher (the same call a
// real tray app makes on quit) before it sends SIGTERM, so the removal reaches
// items_model deterministically — an in-loop call_sync from a signal handler
// would race the very main context that must deliver its reply.
new GLib.MainLoop(null, false).run();
