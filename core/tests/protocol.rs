//! The wire contract: what `parse` accepts, what it refuses, and the exact bytes of every reply.
//!
//! These tests are the second half of `docs/ipc-protocol.md`. A rename of a field or a new spelling
//! of an error code is a protocol change, so the frames are asserted as whole strings, not as
//! reparsed JSON.

use cattinum_core::protocol::{self, Reject, Request, MAX_FRAME_BYTES, PROTOCOL, VERSION};

fn line_of(frame: &Result<Request, protocol::Rejection>) -> Option<&'static str> {
    frame.as_ref().ok().map(Request::kind)
}

#[test]
fn the_two_named_requests_parse() {
    assert_eq!(
        line_of(&protocol::parse(r#"{"type":"hello"}"#)),
        Some("hello")
    );
    assert_eq!(
        line_of(&protocol::parse(r#"{"type":"snapshot"}"#)),
        Some("snapshot")
    );
}

#[test]
fn an_unknown_type_is_refused_with_the_request_id_echoed() {
    let Err(reject) = protocol::parse(r#"{"type":"wallpaper","id":9}"#) else {
        panic!("an unknown type must not parse");
    };
    assert_eq!(reject.reason, Reject::UnknownType);
    assert_eq!(reject.id, Some(serde_json::json!(9)));
}

#[test]
fn a_missing_or_non_string_type_is_refused() {
    for line in [
        r#"{"id":1}"#,
        r#"{"type":null}"#,
        r#"{"type":42}"#,
        r#"{"type":["hello"]}"#,
    ] {
        let Err(reject) = protocol::parse(line) else {
            panic!("{line} must not parse");
        };
        assert_eq!(reject.reason, Reject::UnknownType, "{line}");
    }
}

#[test]
fn anything_that_is_not_a_json_object_is_a_parse_error() {
    for line in ["", "nope", "[1,2]", "42", "\"hello\"", "{"] {
        let Err(reject) = protocol::parse(line) else {
            panic!("{line:?} must not parse");
        };
        assert_eq!(reject.reason, Reject::ParseError, "{line:?}");
        assert_eq!(reject.id, None, "{line:?} has no readable id");
    }
}

#[test]
fn the_id_is_echoed_never_interpreted() {
    for id in [
        r#"{"type":"hello","id":null}"#,
        r#"{"type":"hello","id":"a string"}"#,
        r#"{"type":"hello","id":{"nested":[1,2]}}"#,
    ] {
        let Ok(request) = protocol::parse(id) else {
            panic!("{id} must parse");
        };
        assert!(matches!(request, Request::Hello { .. }));
        assert!(request.id().is_some(), "{id} carries an id");
    }
}

#[test]
fn unknown_fields_on_a_known_request_are_ignored() {
    let Ok(request) = protocol::parse(r#"{"type":"hello","mode":"evil","extra":{"a":1}}"#) else {
        panic!("a known type with extra fields must parse");
    };
    assert_eq!(request.kind(), "hello");
}

#[test]
fn the_reply_frames_are_exact() {
    let id = serde_json::json!(1);
    assert_eq!(
        protocol::hello(Some(&id), "stdio").line().expect("encode"),
        format!(
            "{{\"type\":\"reply\",\"id\":1,\"reply\":{{\"hello\":{{\"protocol\":{PROTOCOL},\"version\":\"{VERSION}\",\"mode\":\"stdio\"}}}}}}\n"
        )
    );

    let frame = protocol::snapshot(None, 4242, "stdio", 7, None, 0);
    assert_eq!(
        frame.line().expect("encode"),
        format!(
            "{{\"type\":\"reply\",\"reply\":{{\"snapshot\":{{\"pid\":4242,\"protocol\":{PROTOCOL},\"version\":\"{VERSION}\",\"mode\":\"stdio\",\"uptime_ms\":7,\"clients\":0}}}}}}\n"
        ),
        "stdio omits the socket field entirely"
    );

    let socket = protocol::snapshot(
        None,
        4242,
        "socket",
        7,
        Some("/run/user/1000/cattinum/core.sock"),
        2,
    );
    assert_eq!(
        socket.line().expect("encode"),
        format!(
            "{{\"type\":\"reply\",\"reply\":{{\"snapshot\":{{\"pid\":4242,\"protocol\":{PROTOCOL},\"version\":\"{VERSION}\",\"mode\":\"socket\",\"uptime_ms\":7,\"socket\":\"/run/user/1000/cattinum/core.sock\",\"clients\":2}}}}}}\n"
        ),
        "the socket field sits between uptime_ms and clients, as documented"
    );
}

#[test]
fn the_error_set_is_closed_and_every_code_is_named_once() {
    let expected = [
        r#"{"type":"error","code":"parse_error","message":"expected a JSON object on one line"}"#,
        r#"{"type":"error","code":"unknown_type","message":"unknown request type, see docs/ipc-protocol.md"}"#,
        r#"{"type":"error","code":"frame_too_long","message":"frame exceeds MAX_FRAME_BYTES"}"#,
    ];
    let mut lines = Vec::new();
    for reason in [
        Reject::ParseError,
        Reject::UnknownType,
        Reject::FrameTooLong,
    ] {
        let text = protocol::reject(None, reason).line().expect("encode");
        assert!(text.ends_with('\n'), "{text}");
        lines.push(text);
    }
    assert_eq!(
        lines,
        expected
            .iter()
            .map(|line| line.to_string() + "\n")
            .collect::<Vec<String>>(),
        "an error frame is part of the contract; changing one is a protocol change"
    );
}

#[test]
fn an_error_carries_the_id_when_the_line_had_one() {
    let id = serde_json::json!("lost");
    assert_eq!(
        protocol::reject(Some(&id), Reject::UnknownType)
            .line()
            .expect("encode"),
        r#"{"type":"error","id":"lost","code":"unknown_type","message":"unknown request type, see docs/ipc-protocol.md"}
"#
    );
}

#[test]
fn the_frame_cap_is_the_documented_size() {
    assert_eq!(MAX_FRAME_BYTES, 64 * 1024);
    assert_eq!(PROTOCOL, 1);
}
