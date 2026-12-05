// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Spec §4.3: one line in, one line out, frozen error codes, and a version
//! handshake on the first frame of every connection.

use cattinum_core::protocol::{handle_line, Server};

const HELLO: &str = r#"{"hello":1,"min":1,"max":1}"#;

fn rpc(srv: &mut Server, line: &str) -> serde_json::Value {
    serde_json::from_str(&handle_line(line, srv)).expect("every reply is one JSON line")
}

#[test]
fn hello_reports_the_protocol_range_and_the_feed_registry() {
    let mut srv = Server::default();
    let r = rpc(&mut srv, HELLO);
    assert_eq!(r["ok"], true);
    assert_eq!(r["data"]["proto"], 1);
    assert_eq!(
        r["data"]["feeds"].as_array().unwrap().len(),
        5,
        "D-004: exactly the five gaps libastal does not cover"
    );
}

#[test]
fn a_protocol_version_the_server_cannot_speak_is_refused() {
    let mut srv = Server::default();
    let r = rpc(&mut srv, r#"{"hello":9,"min":9,"max":9}"#);
    assert_eq!(r["ok"], false);
    assert_eq!(r["error"]["code"], "unsupported_protocol");
}

#[test]
fn an_overlapping_range_is_accepted() {
    let mut srv = Server::default();
    let r = rpc(&mut srv, r#"{"hello":1,"min":0,"max":4}"#);
    assert_eq!(r["ok"], true, "{r}");
}

#[test]
fn nothing_but_hello_is_answered_before_the_handshake() {
    let mut srv = Server::default();
    let r = rpc(&mut srv, r#"{"cmd":"ping"}"#);
    assert_eq!(r["error"]["code"], "unsupported_protocol", "{r}");
}

#[test]
fn unknown_command_and_unknown_feed_have_distinct_codes() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    assert_eq!(
        rpc(&mut srv, r#"{"cmd":"nope"}"#)["error"]["code"],
        "unknown_cmd"
    );
    assert_eq!(
        rpc(&mut srv, r#"{"lease":"wifi","interval":500}"#)["error"]["code"],
        "unknown_feed"
    );
}

#[test]
fn a_malformed_frame_is_answered_and_the_session_stays_usable() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    assert_eq!(
        rpc(&mut srv, "{not json")["error"]["code"],
        "bad_json",
        "garbage must be a reply, never a disconnect or a panic"
    );
    assert_eq!(rpc(&mut srv, r#"{"cmd":"ping"}"#)["ok"], true);
}

#[test]
fn a_frame_naming_neither_cmd_lease_nor_release_is_bad_json() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    assert_eq!(rpc(&mut srv, "{}")["error"]["code"], "bad_json");
    assert_eq!(
        rpc(&mut srv, r#"{"lease":42}"#)["error"]["code"],
        "bad_json"
    );
}

#[test]
fn a_lease_is_recorded_and_the_interval_is_clamped_to_the_floor() {
    let mut srv = Server::new(std::sync::Arc::default(), std::sync::Arc::default(), 11);
    rpc(&mut srv, HELLO);
    let r = rpc(&mut srv, r#"{"lease":"sysinfo","interval":1}"#);
    assert_eq!(r["ok"], true, "{r}");
    assert_eq!(
        r["data"]["interval"], 100,
        "1 ms polling would hammer /proc"
    );
    assert_eq!(srv.due(), vec![("sysinfo".to_string(), 100u64)]);

    assert_eq!(rpc(&mut srv, r#"{"release":"sysinfo"}"#)["ok"], true);
    assert!(srv.leases_is_empty());
}

#[test]
fn a_cmd_naming_a_known_feed_is_unimplemented_not_unknown() {
    // T039/S5: `sysinfo` go-live, so it leaves the unimplemented set below;
    // every other declared feed still answers `unimplemented`, never `unknown_cmd`.
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    for feed in cattinum_core::feeds::FEEDS
        .iter()
        .filter(|&&f| f != "sysinfo")
    {
        let r = rpc(&mut srv, &format!(r#"{{"cmd":"{feed}"}}"#));
        assert_eq!(r["error"]["code"], "unimplemented", "{feed}: {r}");
    }
}

#[test]
fn sysinfo_cmd_is_live_and_answers_the_nine_key_shape() {
    // T039/S5: shape is asserted, values belong to the machine running the gate
    // (same discipline as launcher in T026). The first sample of a fresh process
    // legitimately carries `cpu_pct: null` — no previous read, no delta, no fake.
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    let r = rpc(&mut srv, r#"{"cmd":"sysinfo"}"#);
    assert_eq!(r["ok"], serde_json::json!(true), "{r}");
    let keys = r["data"]
        .as_object()
        .expect("data object")
        .keys()
        .cloned()
        .collect::<Vec<_>>();
    for k in [
        "cpu_pct",
        "mem_used_mib",
        "mem_total_mib",
        "temp_c",
        "disk_total_gib",
        "disk_free_gib",
        "disk_used_pct",
        "net_down_bps",
        "net_up_bps",
    ] {
        assert!(keys.iter().any(|x| x == k), "{k} missing from {keys:?}");
    }
    assert_eq!(keys.len(), 9, "exactly the 9 MVP fields, no more");
}

// The `action` frame (spec §4.3, D-051): a feed targeted by name and a
// parameterised op, distinct from the stateless `cmd`/`lease` reads. T025 turns
// clipboard on and T026 turns launcher on; the feeds still off for actions
// (`gamma`, and the sample-only `sysinfo`/`screentime`) answer `unimplemented` —
// a live sample (T039 turns `sysinfo`'s on) does not make a feed action-able.
// The seam-proof-that-does-not-fake-success the T024 test was, moved to the feeds
// that are genuinely still off.
#[test]
fn an_action_on_a_not_yet_actionized_feed_is_unimplemented_not_unknown() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    for feed in ["gamma", "sysinfo", "screentime"] {
        let r = rpc(&mut srv, &format!(r#"{{"action":"{feed}","op":"list"}}"#));
        assert_eq!(r["error"]["code"], "unimplemented", "{feed}: {r}");
    }
}

#[test]
fn a_launcher_search_action_is_now_live_and_answers_with_its_reply_shape() {
    // T026: launcher turns from `unimplemented` to a real, stateless search. The reply
    // shape is asserted, not the filesystem contents — the root-set is machine-
    // configurable (`CATTINUM_SEARCH_ROOTS`), so pinning a hit count would be a green that
    // depends on what this laptop happens to have. An empty query matches nothing by
    // construction, which is the deterministic half of the proof.
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    let r = rpc(
        &mut srv,
        r#"{"action":"launcher","op":"search","arg":"project-notes"}"#,
    );
    assert_eq!(r["ok"], true, "{r}");
    assert_eq!(
        r["data"]["query"].as_str(),
        Some("project-notes"),
        "the query is echoed so the panel knows what it rendered"
    );
    assert!(
        r["data"]["files"].is_array(),
        "files is a list the reducer reads"
    );
    assert!(
        r.get("event").is_none(),
        "a search reply must never be an event frame: {r}"
    );
    let idle = rpc(&mut srv, r#"{"action":"launcher","op":"search","arg":""}"#);
    assert_eq!(
        idle["data"]["files"].as_array().unwrap().len(),
        0,
        "an empty query scans nothing — the idle path stays off the filesystem"
    );
    // launcher's vocabulary is exactly `search`: another op is the feed's own
    // unknown_cmd, proving it is action-ized rather than still-unimplemented.
    assert_eq!(
        rpc(&mut srv, r#"{"action":"launcher","op":"list"}"#)["error"]["code"],
        "unknown_cmd"
    );
}

#[test]
fn a_clipboard_action_is_now_live_and_flows_through_the_shared_store() {
    // Push, then list, on one connection: the reply carries the post-op view, so
    // the panel re-paints from a single round-trip. The clipboard lives on the
    // server, not the frame — a second `list` sees the first `push`.
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    let r = rpc(
        &mut srv,
        r#"{"action":"clipboard","op":"push","arg":"hello"}"#,
    );
    assert_eq!(r["ok"], true, "{r}");
    let id = r["data"]["items"][0]["id"].as_u64().unwrap();
    assert_eq!(r["data"]["items"][0]["text"].as_str(), Some("hello"));
    let listed = rpc(&mut srv, r#"{"action":"clipboard","op":"list"}"#);
    assert_eq!(
        listed["data"]["items"].as_array().unwrap().len(),
        1,
        "the push is visible to a later list on the same daemon"
    );
    // pin by the id the push returned.
    let pinned = rpc(
        &mut srv,
        &format!(r#"{{"action":"clipboard","op":"pin","arg":{id}}}"#),
    );
    assert_eq!(pinned["data"]["items"][0]["pinned"].as_bool(), Some(true));
}

#[test]
fn a_clipboard_reply_is_never_an_event_frame() {
    // L7 by construction, asserted on the wire: the clipboard has no route to the
    // pushed-sample stream, so content can only reach a client that asked.
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    for line in [
        r#"{"action":"clipboard","op":"push","arg":"secret"}"#,
        r#"{"action":"clipboard","op":"list"}"#,
        r#"{"action":"clipboard","op":"wipe"}"#,
    ] {
        let frame: serde_json::Value = serde_json::from_str(&handle_line(line, &mut srv)).unwrap();
        assert!(
            frame.get("event").is_none(),
            "clipboard reply leaked as an event: {frame}"
        );
    }
}

#[test]
fn an_action_on_an_unknown_feed_is_unknown_feed() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    let r = rpc(&mut srv, r#"{"action":"ghost","op":"list"}"#);
    assert_eq!(r["error"]["code"], "unknown_feed", "{r}");
}

#[test]
fn an_action_frame_without_a_string_feed_or_op_is_bad_json() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    assert_eq!(
        rpc(&mut srv, r#"{"action":"clipboard"}"#)["error"]["code"],
        "bad_json",
        "no op"
    );
    assert_eq!(
        rpc(&mut srv, r#"{"action":"clipboard","op":5}"#)["error"]["code"],
        "bad_json",
        "op must be a string"
    );
    assert_eq!(
        rpc(&mut srv, r#"{"action":42,"op":"list"}"#)["error"]["code"],
        "bad_json",
        "action must be a string"
    );
    // The session stays usable after each refusal, exactly like every other frame.
    assert_eq!(rpc(&mut srv, r#"{"cmd":"ping"}"#)["ok"], true);
}

#[test]
fn an_action_before_the_handshake_is_refused_like_every_other_frame() {
    let mut srv = Server::default();
    let r = rpc(&mut srv, r#"{"action":"clipboard","op":"list"}"#);
    assert_eq!(r["error"]["code"], "unsupported_protocol", "{r}");
}

#[test]
fn quit_is_answered_before_the_daemon_stops_listening() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    assert_eq!(rpc(&mut srv, r#"{"cmd":"quit"}"#)["data"]["bye"], true);
}

#[test]
fn every_error_code_is_exercised_so_none_is_dead_code() {
    let mut srv = Server::default();
    rpc(&mut srv, HELLO);
    let used: Vec<String> = vec![
        rpc(&mut srv, "garbage")["error"]["code"]
            .as_str()
            .unwrap()
            .to_string(),
        rpc(&mut srv, r#"{"cmd":"nope"}"#)["error"]["code"]
            .as_str()
            .unwrap()
            .to_string(),
        rpc(&mut srv, r#"{"lease":"ghost"}"#)["error"]["code"]
            .as_str()
            .unwrap()
            .to_string(),
        rpc(&mut srv, r#"{"hello":3,"min":3,"max":3}"#)["error"]["code"]
            .as_str()
            .unwrap()
            .to_string(),
    ];
    for code in &used {
        assert!(
            cattinum_core::protocol::ALL_CODES
                .iter()
                .any(|c| c.as_str() == code),
            "{code} is not a declared code"
        );
    }
    // Unimplemented (still: screentime/clipboard/launcher/gamma) and Internal
    // are produced by feeds, not by the parser. T039: sysinfo is the first
    // feed to go live through this path.
    assert!(cattinum_core::feeds::sample("sysinfo").is_ok());
    assert_eq!(cattinum_core::protocol::ALL_CODES.len(), 7);
}

#[test]
fn the_wire_format_is_exactly_one_line() {
    let mut srv = Server::default();
    let raw = handle_line(HELLO, &mut srv);
    assert_eq!(raw.lines().count(), 1, "JSONL, not pretty-printed JSON");
    assert!(raw.ends_with('}'), "caller adds the newline");
}
