//! Framing: how a byte stream becomes frames, and what each frame earns back.
//!
//! The framer is the only place a client can make the daemon hold unbounded bytes, so the cap and
//! the recovery after it are asserted here, not left to the reader loop.

use cattinum_core::bus::{self, Framer, Inbound};
use cattinum_core::dispatch::{Mode, Status};
use cattinum_core::protocol::{self, Reject, MAX_FRAME_BYTES};
use std::time::Instant;

fn status() -> Status<'static> {
    Status {
        mode: Mode::Stdio,
        started: Instant::now(),
        socket: None,
        clients: 0,
    }
}

fn lines(chunk: &[u8]) -> Vec<Inbound> {
    Framer::new().push(chunk)
}

fn text(frames: Vec<Inbound>) -> Vec<String> {
    frames
        .into_iter()
        .map(|frame| match frame {
            Inbound::Line(text) => format!("line:{text}"),
            Inbound::Refused(reject) => format!("refused:{:?}", reject.reason),
        })
        .collect()
}

#[test]
fn one_read_holding_one_line_yields_one_frame() {
    assert_eq!(
        lines(b"{\"type\":\"hello\"}\n"),
        vec![Inbound::Line(r#"{"type":"hello"}"#.to_owned())]
    );
}

#[test]
fn a_partial_line_waits_for_the_rest_of_it() {
    let mut framer = Framer::new();
    assert!(framer.push(b"{\"type\":\"hel").is_empty());
    assert!(framer.push(b"lo\"}").is_empty());
    assert_eq!(
        framer.push(b"\n"),
        vec![Inbound::Line(r#"{"type":"hello"}"#.to_owned())]
    );
}

#[test]
fn several_lines_in_one_read_keep_their_order() {
    assert_eq!(
        text(lines(b"a\nb\nc\n")),
        vec!["line:a", "line:b", "line:c"]
    );
}

#[test]
fn a_trailing_partial_survives_until_its_newline() {
    let mut framer = Framer::new();
    assert_eq!(text(framer.push(b"a\nb")), vec!["line:a"]);
    assert_eq!(text(framer.push(b"\n")), vec!["line:b"]);
}

#[test]
fn a_line_over_the_cap_is_refused() {
    let mut chunk = vec![b'x'; MAX_FRAME_BYTES + 1];
    chunk.push(b'\n');
    assert_eq!(
        text(lines(&chunk)),
        vec!["refused:FrameTooLong"],
        "an over-cap line is refused once, not answered as a request"
    );
}

#[test]
fn a_run_with_no_newline_stops_growing_and_the_next_line_still_works() {
    let mut framer = Framer::new();
    let flood = vec![b'x'; MAX_FRAME_BYTES + 64];
    assert_eq!(
        text(framer.push(&flood)),
        vec!["refused:FrameTooLong"],
        "the cap is enforced while the run is still open, not only at its newline"
    );
    assert_eq!(
        text(framer.push(b"{\"type\":\"hello\"}\n")),
        vec!["line:{\"type\":\"hello\"}"],
        "the refused flood must not poison the frames after it"
    );
}

#[test]
fn invalid_utf8_is_a_parse_error_not_a_panic() {
    assert_eq!(
        text(lines(&[b'{', 0xff, 0xfe, b'}', b'\n'])),
        vec!["refused:ParseError"]
    );
}

#[test]
fn a_carriage_return_before_the_newline_is_json_whitespace_not_a_refusal() {
    // The framer splits on `\n` alone, so a CRLF client hands `\r` to the parser, and JSON treats it
    // as trailing whitespace. Pinned because it is a tolerance a client may rely on.
    assert_eq!(
        text(lines(b"{\"type\":\"hello\"}\r\n")),
        vec!["line:{\"type\":\"hello\"}\r"]
    );
    let reply = String::from_utf8(
        bus::answer(lines(b"{\"type\":\"hello\"}\r\n"), &status()).expect("answer"),
    )
    .expect("utf8");
    assert!(reply.contains(r#""reply":{"hello""#), "{reply}");
}

#[test]
fn every_frame_of_a_read_earns_exactly_one_reply_line() {
    let frames = lines(b"{\"type\":\"hello\",\"id\":1}\njunk\n{\"type\":\"nope\"}\n");
    let out = bus::answer(frames, &status()).expect("answer");
    let text = String::from_utf8(out).expect("utf8");
    let got: Vec<&str> = text.trim_end().split('\n').collect();
    assert_eq!(got.len(), 3, "{text}");
    assert!(
        got[0].starts_with(r#"{"type":"reply","id":1,"reply":{"hello""#),
        "{}",
        got[0]
    );
    assert!(got[1].contains("\"code\":\"parse_error\""), "{}", got[1]);
    assert!(got[2].contains("\"code\":\"unknown_type\""), "{}", got[2]);
}

#[test]
fn a_refused_frame_answers_without_an_id() {
    let frames = vec![Inbound::Refused(protocol::Rejection {
        id: None,
        reason: Reject::FrameTooLong,
    })];
    let out = String::from_utf8(bus::answer(frames, &status()).expect("answer")).expect("utf8");
    assert_eq!(
        out,
        r#"{"type":"error","code":"frame_too_long","message":"frame exceeds MAX_FRAME_BYTES"}
"#
    );
}
