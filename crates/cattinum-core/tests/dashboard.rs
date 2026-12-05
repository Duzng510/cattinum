// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Spec S5 §6: bind `127.0.0.1:0` (a system-issued port), no foreign host,
//! no real network. The server stops by its own flag — never by killing a
//! stranger's pid (L1).

use cattinum_core::{dashboard, sysinfo};
use std::io::{Read, Write};
use std::net::TcpStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

#[test]
fn stats_answers_the_nine_key_json_shape() {
    let head = dashboard::respond("GET /stats HTTP/1.1\r\n", &mut || sysinfo::Sysinfo {
        net_up_bps: Some(7),
        ..Default::default()
    });
    assert!(head.starts_with("HTTP/1.1 200 OK"), "{head}");
    assert!(head.contains("content-type: application/json"), "{head}");
    assert!(head.contains("connection: close"), "{head}");
    let body = head.split("\r\n\r\n").nth(1).expect("body");
    let v: serde_json::Value = serde_json::from_str(body).expect("real JSON");
    let o = v.as_object().unwrap();
    assert_eq!(o.len(), 9, "exactly the 9 MVP keys: {o:?}");
    assert_eq!(
        o["net_up_bps"],
        serde_json::json!(7),
        "the number is the machine's, not a mock"
    );
}

#[test]
fn unavailable_sensors_stay_null_not_zero() {
    let head = dashboard::respond("GET /stats HTTP/1.1\r\n", &mut || Default::default());
    let body = head.split("\r\n\r\n").nth(1).unwrap();
    let v: serde_json::Value = serde_json::from_str(body).unwrap();
    let o = v.as_object().unwrap();
    assert_eq!(o.len(), 9);
    assert!(o.values().all(|x| x.is_null()), "no reading, no number");
}

#[test]
fn root_answers_the_embedded_html() {
    let head = dashboard::respond("GET / HTTP/1.1\r\n", &mut || Default::default());
    assert!(head.starts_with("HTTP/1.1 200 OK"), "{head}");
    assert!(head.contains("content-type: text/html"), "{head}");
    let body = head.split("\r\n\r\n").nth(1).unwrap();
    assert!(body.to_lowercase().contains("<!doctype html>"), "{body}");
}

#[test]
fn mutation_and_unknown_targets_are_404_not_a_secret_endpoint() {
    // The dashboard has nothing to mutate, so anything else is "not found" —
    // a 405 would imply a route waiting behind the method check.
    for head in [
        "POST /stats HTTP/1.1\r\n",
        "PUT / HTTP/1.1\r\n",
        "BANANAS /stats HTTP/1.1\r\n",
        "GET /nope HTTP/1.1\r\n",
        "GET /../../etc/passwd HTTP/1.1\r\n",
    ] {
        let r = dashboard::respond(head, &mut || Default::default());
        assert!(r.starts_with("HTTP/1.1 404"), "{head} -> {r}");
    }
}

#[test]
fn malformed_request_head_is_400_not_a_panic() {
    for head in ["", "GET /", "GET / HTTP/1.1 extra\r\n"] {
        let r = dashboard::respond(head, &mut || Default::default());
        assert!(r.starts_with("HTTP/1.1 400"), "{head:?} -> {r}");
    }
}

#[test]
fn a_live_loopback_server_answers_and_survives_a_hung_client() {
    let (listener, port) = dashboard::bind_loopback(0).expect("bind 127.0.0.1:0");
    let sampler = Arc::new(Mutex::new(sysinfo::Sampler::new()));
    let stop = Arc::new(AtomicBool::new(false));
    let (l, s, st) = (
        Arc::clone(&listener),
        Arc::clone(&sampler),
        Arc::clone(&stop),
    );
    let server = std::thread::spawn(move || dashboard::serve(&l, &s, &st));

    let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
    c.write_all(b"GET /stats HTTP/1.1\r\nHost: x\r\n\r\n")
        .unwrap();
    let mut buf = String::new();
    c.read_to_string(&mut buf).unwrap();
    assert!(buf.starts_with("HTTP/1.1 200"), "{buf}");
    let body = buf.split("\r\n\r\n").nth(1).unwrap();
    let v: serde_json::Value = serde_json::from_str(body).unwrap();
    assert_eq!(v.as_object().unwrap().len(), 9, "live shape over TCP: {v}");

    // A client that connects and says nothing: the 2 s read timeout must cut
    // it, and the next client must still be served (owner rule: no client
    // holds the server forever).
    let zombie = TcpStream::connect(("127.0.0.1", port)).unwrap();
    zombie.set_nodelay(true).ok(); // connects, says nothing — the read timeout must cut it
    std::thread::sleep(std::time::Duration::from_millis(2300));
    let mut c2 = TcpStream::connect(("127.0.0.1", port)).unwrap();
    c2.write_all(b"GET / HTTP/1.1\r\n\r\n").unwrap();
    let mut b2 = String::new();
    c2.read_to_string(&mut b2).unwrap();
    assert!(
        b2.starts_with("HTTP/1.1 200"),
        "the hung client took the server: {b2}"
    );

    // 100 requests without an fd leak (spec §7): count this process's fds.
    let fd_before = std::fs::read_dir("/proc/self/fd")
        .map(|d| d.count())
        .unwrap();
    for _ in 0..100 {
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.write_all(b"GET /stats HTTP/1.1\r\n\r\n").unwrap();
        let mut b = String::new();
        c.read_to_string(&mut b).unwrap();
        assert!(b.starts_with("HTTP/1.1 200"));
    }
    let fd_after = std::fs::read_dir("/proc/self/fd")
        .map(|d| d.count())
        .unwrap();
    assert!(
        fd_after <= fd_before + 2,
        "fd leak: {fd_before} -> {fd_after}"
    );

    stop.store(true, Ordering::SeqCst);
    let handle = std::thread::spawn(move || server.join());
    handle.join().unwrap().expect("serve").expect("serve ok");
}

#[test]
fn the_live_connection_cap_turns_a_flood_away_with_503() {
    let (listener, port) = dashboard::bind_loopback(0).unwrap();
    let sampler = Arc::new(Mutex::new(sysinfo::Sampler::new()));
    let stop = Arc::new(AtomicBool::new(false));
    let (l, s, st) = (
        Arc::clone(&listener),
        Arc::clone(&sampler),
        Arc::clone(&stop),
    );
    let server = std::thread::spawn(move || dashboard::serve_with_cap(&l, &s, &st, 2));

    // Two silent clients hold both slots for the 2 s head timeout.
    let _a = TcpStream::connect(("127.0.0.1", port)).unwrap();
    let _b = TcpStream::connect(("127.0.0.1", port)).unwrap();
    std::thread::sleep(std::time::Duration::from_millis(150));
    let mut over = TcpStream::connect(("127.0.0.1", port)).unwrap();
    let mut resp = String::new();
    over.read_to_string(&mut resp).unwrap();
    assert!(
        resp.starts_with("HTTP/1.1 503"),
        "over-cap client was not turned away: {resp:?}"
    );

    // The head timeout releases both slots; a later request is served.
    std::thread::sleep(std::time::Duration::from_millis(2300));
    let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
    c.write_all(b"GET / HTTP/1.1\r\n\r\n").unwrap();
    let mut ok = String::new();
    c.read_to_string(&mut ok).unwrap();
    assert!(
        ok.starts_with("HTTP/1.1 200"),
        "slots never released: {ok:?}"
    );

    stop.store(true, Ordering::SeqCst);
    let handle = std::thread::spawn(move || server.join());
    handle.join().unwrap().expect("serve").expect("serve ok");
}

#[test]
fn an_overlong_request_head_is_cut_at_the_cap() {
    let (listener, port) = dashboard::bind_loopback(0).unwrap();
    let sampler = Arc::new(Mutex::new(sysinfo::Sampler::new()));
    let stop = Arc::new(AtomicBool::new(false));
    let (l, s, st) = (
        Arc::clone(&listener),
        Arc::clone(&sampler),
        Arc::clone(&stop),
    );
    let server = std::thread::spawn(move || dashboard::serve(&l, &s, &st));

    let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
    let junk = vec![b'x'; 16 * 1024]; // > MAX_HEAD_BYTES, no newline at all
    c.write_all(&junk).unwrap();
    let mut resp = Vec::new();
    c.read_to_end(&mut resp).unwrap();
    assert!(
        String::from_utf8_lossy(&resp).starts_with("HTTP/1.1 400"),
        "the size cap was bypassed"
    );
    drop(c);

    stop.store(true, Ordering::SeqCst);
    let handle = std::thread::spawn(move || server.join());
    handle.join().unwrap().expect("serve").expect("serve ok");
}
