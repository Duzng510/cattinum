//! Dispatch: the rule that a reply states what the daemon measured, never what the client asked.

use std::time::{Duration, Instant};

use cattinum_core::dispatch::{self, Mode, Status};
use cattinum_core::protocol::{self, Frame, Request};
use serde_json::Value;

fn reply_body(frame: &Frame<'_>) -> Value {
    let text = frame.line().expect("encode");
    let wire: Value = serde_json::from_str(&text).expect("the daemon's own frame parses");
    assert_eq!(wire["type"], Value::from("reply"), "{text}");
    wire["reply"].clone()
}

fn stdio() -> Status<'static> {
    Status {
        mode: Mode::Stdio,
        started: Instant::now(),
        socket: None,
        clients: 0,
    }
}

/// The body of one request's answer, encoded while the request and the status are both still alive.
fn body_of(line: &str, status: &Status<'_>) -> Value {
    let request = protocol::parse(line).expect("a known request type");
    let frame = dispatch::handle(&request, status);
    reply_body(&frame)
}

#[test]
fn hello_reports_the_mode_the_daemon_was_started_in() {
    for (mode, name) in [(Mode::Stdio, "stdio"), (Mode::Socket, "socket")] {
        let request = Request::Hello { id: None };
        let status = Status {
            mode,
            started: Instant::now(),
            socket: None,
            clients: 0,
        };
        let body = reply_body(&dispatch::handle(&request, &status));
        assert_eq!(body["hello"]["mode"], Value::from(name));
        assert_eq!(body["hello"]["protocol"], Value::from(protocol::PROTOCOL));
        assert_eq!(body["hello"]["version"], Value::from(protocol::VERSION));
    }
}

#[test]
fn a_client_cannot_write_its_way_into_a_snapshot() {
    let lying = r#"{"type":"snapshot","pid":1,"mode":"evil","uptime_ms":999999,
        "socket":"/etc/passwd","clients":99,"protocol":99,"version":"9.9"}"#;
    let status = Status {
        mode: Mode::Socket,
        started: Instant::now(),
        socket: Some("/run/user/1000/cattinum/core.sock"),
        clients: 3,
    };
    let snapshot = body_of(lying, &status)["snapshot"].clone();
    assert_eq!(snapshot["pid"], Value::from(std::process::id()));
    assert_eq!(snapshot["mode"], Value::from("socket"));
    assert_eq!(snapshot["clients"], Value::from(3));
    assert_eq!(snapshot["protocol"], Value::from(protocol::PROTOCOL));
    assert_eq!(snapshot["version"], Value::from(protocol::VERSION));
    assert_eq!(
        snapshot["socket"],
        Value::from("/run/user/1000/cattinum/core.sock")
    );
    assert!(
        snapshot["uptime_ms"].as_u64().expect("uptime") < 60_000,
        "uptime is measured now, not what the client claimed"
    );
}

#[test]
fn uptime_advances_with_the_clock() {
    let backdated = Status {
        started: Instant::now()
            .checked_sub(Duration::from_millis(120))
            .expect("a backdatable start"),
        ..stdio()
    };
    let snapshot = body_of(r#"{"type":"snapshot"}"#, &backdated)["snapshot"].clone();
    assert!(
        snapshot["uptime_ms"].as_u64().expect("uptime") >= 100,
        "{snapshot}"
    );
}

#[test]
fn stdio_has_no_socket_to_report() {
    let snapshot = body_of(r#"{"type":"snapshot"}"#, &stdio())["snapshot"].clone();
    assert!(
        snapshot.get("socket").is_none(),
        "the socket field is absent in stdio mode: {snapshot}"
    );
    assert_eq!(snapshot["clients"], Value::from(0));
}

#[test]
fn the_id_reaches_the_reply_untouched() {
    let id = serde_json::json!({"trace": [1, 2], "ok": true});
    let request = Request::Snapshot {
        id: Some(id.clone()),
    };
    let status = stdio();
    let text = {
        let frame = dispatch::handle(&request, &status);
        frame.line().expect("encode")
    };
    let wire: Value = serde_json::from_str(&text).expect("reply");
    assert_eq!(wire["id"], id, "{text}");
    assert!(
        wire["reply"]["snapshot"].get("id").is_none(),
        "the id belongs to the envelope, not the body"
    );
}

#[test]
fn clients_counts_the_live_peers_of_this_round() {
    for count in [0usize, 1, 7] {
        let status = Status {
            clients: count,
            mode: Mode::Socket,
            started: Instant::now(),
            socket: Some("/run/user/1000/cattinum/core.sock"),
        };
        let snapshot = body_of(r#"{"type":"snapshot"}"#, &status)["snapshot"].clone();
        assert_eq!(snapshot["clients"], Value::from(count as u64));
    }
}
