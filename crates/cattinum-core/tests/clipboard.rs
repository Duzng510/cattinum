// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! D-053 / L7: the clipboard store's laws, proven on the pure struct and on the
//! `action` dispatcher with no Wayland and no daemon — the watcher is a separate
//! concern (`tests/protocol.rs` drives the wire; the nested harness drives the van).

use cattinum_core::clipboard::{dispatch, Clipboard, CLIPBOARD_CAP};
use cattinum_core::protocol::Code;
use std::sync::{Arc, Mutex};

fn clip() -> Arc<Mutex<Clipboard>> {
    Arc::new(Mutex::new(Clipboard::new()))
}

fn ids(c: &Clipboard) -> Vec<u64> {
    c.view()["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["id"].as_u64().unwrap())
        .collect()
}

#[test]
fn a_push_lands_at_the_head_and_keeps_the_order_newest_first() {
    let mut c = Clipboard::new();
    let first = c.push("one").expect("non-empty push allocates");
    let second = c.push("two").expect("non-empty push allocates");
    assert_eq!(ids(&c), vec![second, first], "newest at index 0");
}

#[test]
fn ids_are_stable_across_a_neighbour_eviction() {
    // pin/delete/copy key on id, so an eviction that shifts indices must not
    // renumber the survivors.
    let mut c = Clipboard::with_cap(2);
    let a = c.push("a").unwrap();
    let b = c.push("b").unwrap();
    let d = c.push("d").unwrap();
    assert_eq!(
        ids(&c),
        vec![d, b],
        "oldest unpinned (a) evicted, ids unchanged"
    );
    assert_eq!(c.copy_text(b).as_deref(), Some("b"));
    assert_eq!(c.copy_text(a), None, "the evicted id is gone, not reused");
}

#[test]
fn re_copying_the_head_is_a_no_op_and_empty_text_is_ignored() {
    let mut c = Clipboard::new();
    let a = c.push("dup").unwrap();
    let again = c.push("dup");
    assert_eq!(
        again,
        Some(a),
        "an unchanged top row keeps its id, adds nothing"
    );
    assert_eq!(c.view()["count"].as_u64(), Some(1));
    assert_eq!(c.push(""), None, "empty is not history");
    assert_eq!(c.view()["count"].as_u64(), Some(1));
}

#[test]
fn the_cap_evicts_oldest_unpinned_but_never_a_pinned_entry() {
    let mut c = Clipboard::with_cap(2);
    let a = c.push("a").unwrap();
    c.toggle_pin(a);
    c.push("b");
    c.push("c");
    c.push("d");
    let items = c.view()["items"].as_array().unwrap().clone();
    let pinned: Vec<u64> = items
        .iter()
        .filter(|e| e["pinned"].as_bool().unwrap())
        .map(|e| e["id"].as_u64().unwrap())
        .collect();
    let unpinned = items
        .iter()
        .filter(|e| !e["pinned"].as_bool().unwrap())
        .count();
    assert_eq!(pinned, vec![a], "the pinned entry survived every eviction");
    assert_eq!(unpinned, 2, "exactly cap unpinned remain");
    // cap is a floor, not a ceiling, when pins exceed it: 1 pinned + 2 unpinned.
    assert_eq!(c.view()["count"].as_u64(), Some(3));
}

#[test]
fn the_default_cap_is_the_pinned_constant_not_a_restated_number() {
    // The law reads the constant, so widening CLIPBOARD_CAP is one honest edit
    // rather than a value that has to be tracked across a test (no invented
    // threshold the store is merely tuned to satisfy).
    let c = Clipboard::new();
    assert_eq!(c.view()["cap"].as_u64(), Some(CLIPBOARD_CAP as u64));
}

#[test]
fn delete_removes_one_item_and_wipe_clears_pinned_too() {
    let mut c = Clipboard::new();
    let a = c.push("a").unwrap();
    let b = c.push("b").unwrap();
    c.toggle_pin(b);
    assert!(c.delete(a));
    assert!(!c.delete(a), "deleting a gone id is false, not a panic");
    assert_eq!(
        c.wipe(),
        1,
        "the pinned item was still there for wipe to clear"
    );
    assert_eq!(c.view()["count"].as_u64(), Some(0));
}

#[test]
fn toggle_pin_flips_both_ways_and_ignores_a_stale_id() {
    let mut c = Clipboard::new();
    let a = c.push("a").unwrap();
    assert!(c.toggle_pin(a));
    assert!(c.view()["items"][0]["pinned"].as_bool().unwrap());
    assert!(c.toggle_pin(a));
    assert!(!c.view()["items"][0]["pinned"].as_bool().unwrap());
    assert!(
        !c.toggle_pin(999),
        "an id that was evicted is not pinned in place"
    );
}

#[test]
fn dispatch_returns_only_replies_never_an_event_frame() {
    // L7 by construction: the clipboard is pull-only. Every op is answered with a
    // reply object (`ok`/`data` shape comes from the protocol layer); the store
    // itself has no route to a top-level `event`, so content can't leak the way a
    // pushed sample would.
    let c = clip();
    let pushed = dispatch(&c, "push", serde_json::json!("secret")).unwrap();
    assert!(pushed["items"].is_array());
    assert_eq!(pushed["items"][0]["text"].as_str(), Some("secret"));
    assert!(pushed.get("event").is_none());
    let listed = dispatch(&c, "list", serde_json::Value::Null).unwrap();
    assert!(listed.get("event").is_none());
}

#[test]
fn dispatch_maps_bad_frames_to_the_existing_codes() {
    let c = clip();
    // No new codes: a mis-typed argument is bad_json, an op the feed does not
    // speak is unknown_cmd — both already declared and exercised by protocol.rs.
    assert_eq!(
        dispatch(&c, "push", serde_json::json!(5)).unwrap_err(),
        Code::BadJson
    );
    assert_eq!(
        dispatch(&c, "pin", serde_json::Value::Null).unwrap_err(),
        Code::BadJson
    );
    assert_eq!(
        dispatch(&c, "frobnicate", serde_json::Value::Null).unwrap_err(),
        Code::UnknownCmd
    );
}

#[test]
fn copy_never_touches_the_real_clipboard_while_the_van_is_off() {
    // The unit test must not overwrite the developer's session clipboard: with the
    // van off (the default), `copy` reports it did not copy and spawns no wl-copy.
    let c = clip();
    dispatch(&c, "push", serde_json::json!("x")).unwrap();
    let id = c.lock().unwrap().view()["items"][0]["id"].as_u64().unwrap();
    let r = dispatch(&c, "copy", serde_json::json!(id)).unwrap();
    assert_eq!(
        r["copied"].as_bool(),
        Some(false),
        "van off must not wl-copy"
    );
}
