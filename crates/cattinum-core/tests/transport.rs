// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The socket half of D-005. These tests use a real `AF_UNIX` socket but no
//! background timer thread: the event-push tests drive `sampler_tick` by hand, so
//! the fan-out is observed without racing a 200 ms loop. Each connection's own
//! writer thread is the sole socket writer, so an ack always lands before any
//! later pushed frame — the ordering is FIFO, not a sleep.

use cattinum_core::transport::{self, Shared};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

fn scratch(tag: &str) -> (PathBuf, PathBuf) {
    let dir = std::env::temp_dir().join(format!("cattinum-core-{tag}-{}", std::process::id()));
    std::fs::remove_dir_all(&dir).ok();
    std::fs::create_dir_all(&dir).expect("tmp dir");
    let sock = dir.join("core.sock");
    (dir, sock)
}

fn talk(sock: &PathBuf, lines: &[&str]) -> Vec<String> {
    let mut stream = UnixStream::connect(sock).expect("connect");
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut out = Vec::new();
    for line in lines {
        stream.write_all(line.as_bytes()).unwrap();
        stream.write_all(b"\n").unwrap();
        stream.flush().unwrap();
        let mut reply = String::new();
        reader.read_line(&mut reply).expect("read reply");
        out.push(reply);
    }
    drop(stream);
    out
}

#[test]
fn a_frame_over_the_socket_comes_back_as_one_json_reply() {
    let (_dir, sock) = scratch("roundtrip");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let listener = transport::bind(&sock).unwrap();
    let (sh, st) = (Arc::clone(&shared), Arc::clone(&stop));
    let server = std::thread::spawn(move || transport::serve(&listener, &sh, &st));

    let replies = talk(
        &sock,
        &[r#"{"hello":1,"min":1,"max":1}"#, r#"{"cmd":"ping"}"#],
    );
    assert_eq!(replies.len(), 2);
    assert!(replies[0].contains("\"proto\":1"), "{}", replies[0]);
    assert!(replies[1].contains("\"pong\":true"), "{}", replies[1]);

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn a_disconnected_client_leaves_no_lease_behind() {
    let (_dir, sock) = scratch("lease-cleanup");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let listener = transport::bind(&sock).unwrap();
    let (sh, st) = (Arc::clone(&shared), Arc::clone(&stop));
    let server = std::thread::spawn(move || transport::serve(&listener, &sh, &st));

    // Hold the connection open while asserting the lease is live; the previous
    // draft closed it first, which made this race instead of prove.
    let mut stream = UnixStream::connect(&sock).unwrap();
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut reply = String::new();
    for frame in [
        r#"{"hello":1,"min":1,"max":1}"#,
        r#"{"lease":"sysinfo","interval":500}"#,
    ] {
        stream.write_all(frame.as_bytes()).unwrap();
        stream.write_all(b"\n").unwrap();
        stream.flush().unwrap();
        reply.clear();
        reader.read_line(&mut reply).unwrap();
    }
    assert!(reply.contains("\"leased\""), "{reply}");
    assert_eq!(
        shared.leases.lock().unwrap().due(),
        vec![("sysinfo", 500u64)],
        "lease is live while the client holds the socket"
    );

    drop(reader);
    drop(stream); // the client vanishes without saying release
                  // The daemon notices EOF on its own; bounded wait, not a sleep guess.
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2);
    while !shared.leases.lock().unwrap().is_empty() && std::time::Instant::now() < deadline {
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert!(
        shared.leases.lock().unwrap().is_empty(),
        "D-005: a vanished client must stop the sampling"
    );

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn quit_answers_then_stops_the_daemon() {
    let (_dir, sock) = scratch("quit");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let listener = transport::bind(&sock).unwrap();
    let (sh, st) = (Arc::clone(&shared), Arc::clone(&stop));
    let server = std::thread::spawn(move || transport::serve(&listener, &sh, &st));

    let replies = talk(
        &sock,
        &[r#"{"hello":1,"min":1,"max":1}"#, r#"{"cmd":"quit"}"#],
    );
    assert!(replies[1].contains("\"bye\":true"));
    while !stop.load(Ordering::SeqCst) && std::time::Instant::now().elapsed().as_secs() < 2 {
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert!(stop.load(Ordering::SeqCst), "quit must request shutdown");
    server.join().unwrap().unwrap();
}

#[test]
fn the_sampler_only_visits_feeds_somebody_leased() {
    let shared = Shared::new();
    assert_eq!(
        transport::sampler_tick(&shared),
        0,
        "nobody watching = no work"
    );

    {
        let mut table = shared.leases.lock().unwrap();
        table.acquire("sysinfo", 1, 500);
    }
    assert_eq!(transport::sampler_tick(&shared), 1);

    {
        let mut table = shared.leases.lock().unwrap();
        table.acquire("clipboard", 2, 500);
    }
    assert_eq!(
        transport::sampler_tick(&shared),
        2,
        "two feeds, two samples"
    );

    {
        let mut table = shared.leases.lock().unwrap();
        table.release("sysinfo", 1);
        table.release("clipboard", 2);
    }
    assert_eq!(transport::sampler_tick(&shared), 0);
}

#[test]
fn bind_replaces_a_stale_socket_from_a_crashed_run() {
    let (_dir, sock) = scratch("stale");
    // A dangling socket file from a dead daemon must not block a restart.
    std::fs::write(&sock, b"").expect("stale socket file");
    let listener = transport::bind(&sock).expect("bind over stale socket");
    drop(listener);
}

// ---- the pushed-event path (T048) ------------------------------------------

/// Connect, handshake, and optionally lease a feed, reading the ack for every
/// frame sent. The sink is registered at the head of `handle`, before the first
/// line is read, so by the time the ack is back the sampler can already route a
/// sample to this connection. A bounded read timeout lets a test assert a frame
/// was *not* pushed rather than block forever.
fn open_client(sock: &PathBuf, lease: Option<&str>) -> (UnixStream, BufReader<UnixStream>) {
    let stream = UnixStream::connect(sock).expect("connect");
    stream
        .set_read_timeout(Some(Duration::from_millis(1500)))
        .unwrap();
    let mut reader = BufReader::new(stream.try_clone().unwrap());
    let mut writer = stream.try_clone().unwrap();

    let mut send = |frame: &str| {
        writer.write_all(frame.as_bytes()).unwrap();
        writer.write_all(b"\n").unwrap();
        writer.flush().unwrap();
    };

    send(r#"{"hello":1,"min":1,"max":1}"#);
    let mut ack = String::new();
    reader.read_line(&mut ack).expect("hello ack");
    if let Some(feed) = lease {
        send(&format!(r#"{{"lease":"{feed}","interval":500}}"#));
        let mut l = String::new();
        reader.read_line(&mut l).expect("lease ack");
        assert!(l.contains("\"leased\""), "lease ack: {l}");
    }
    (stream, reader)
}

/// Read one pushed frame, or `None` when the read window closes with nothing in
/// it — the shape a negative assertion needs (proving a frame was NOT emitted).
fn read_frame(reader: &mut BufReader<UnixStream>) -> Option<String> {
    let mut line = String::new();
    match reader.read_line(&mut line) {
        Ok(0) => None,
        Ok(_) => Some(line),
        Err(_) => None,
    }
}

fn wait_until(deadline_secs: u64, mut done: impl FnMut() -> bool) -> bool {
    let end = Instant::now() + Duration::from_secs(deadline_secs);
    while Instant::now() < end {
        if done() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    false
}

fn spawn_server(
    sock: &std::path::Path,
    shared: &Arc<Shared>,
    stop: &Arc<AtomicBool>,
) -> std::thread::JoinHandle<std::io::Result<()>> {
    let listener = transport::bind(sock).unwrap();
    let sh = Arc::clone(shared);
    let st = Arc::clone(stop);
    std::thread::spawn(move || transport::serve(&listener, &sh, &st))
}

#[test]
fn a_leased_feed_pushes_a_real_sample_to_the_connected_client() {
    // Live integration, not a fixture: a real daemon read of /proc, pushed over
    // the socket as an event frame. mem_total_mib is always readable on the gate
    // machine (the same claim the sysinfo smoke makes), so a number here is a
    // reading that crossed the wire rather than a canned value.
    let (_dir, sock) = scratch("push-live");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let server = spawn_server(&sock, &shared, &stop);

    let (_c, mut reader) = open_client(&sock, Some("sysinfo"));
    assert_eq!(
        transport::sampler_tick(&shared),
        1,
        "one leased feed is visited"
    );

    let frame = read_frame(&mut reader).expect("a leasing client must receive a push");
    let v: serde_json::Value = serde_json::from_str(&frame).expect("pushed frame is one JSON line");
    assert_eq!(v["event"], "sysinfo", "the frame names its feed: {v}");
    let data = v["data"].as_object().expect("sample data is an object");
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
        assert!(data.contains_key(k), "{k} missing from pushed sample: {v}");
    }
    assert_eq!(data.len(), 9, "exactly the nine MVP fields on the wire");
    assert!(
        data["mem_total_mib"].as_u64().is_some_and(|m| m > 0),
        "a real /proc/meminfo reading crossed the wire: {v}"
    );

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn one_sample_fans_out_to_every_client_leased_on_the_feed() {
    // Two panels leasing the same feed must share one sample (the daemon does
    // not read /proc once per viewer) and each must receive its own frame.
    let (_dir, sock) = scratch("fan-out");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let server = spawn_server(&sock, &shared, &stop);

    let (_a, mut ra) = open_client(&sock, Some("sysinfo"));
    let (_b, mut rb) = open_client(&sock, Some("sysinfo"));

    // One leased feed regardless of two subscribers → one visit, one sample.
    assert_eq!(transport::sampler_tick(&shared), 1);

    let fa: serde_json::Value =
        serde_json::from_str(&read_frame(&mut ra).expect("client A")).expect("A frame JSON");
    let fb: serde_json::Value =
        serde_json::from_str(&read_frame(&mut rb).expect("client B")).expect("B frame JSON");
    assert_eq!(fa["event"], "sysinfo");
    assert_eq!(fb["event"], "sysinfo");
    assert_eq!(
        fa["data"].as_object().unwrap().len(),
        9,
        "A got the full sample"
    );
    assert_eq!(
        fb["data"].as_object().unwrap().len(),
        9,
        "B got the full sample"
    );

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn an_unimplemented_feed_is_visited_but_never_pushes_an_event_frame() {
    // L7 by construction: clipboard is pull-only, so leasing it visits (counts)
    // but `sample()` errs and NOTHING lands on the event stream.
    let (_dir, sock) = scratch("pull-only");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let server = spawn_server(&sock, &shared, &stop);

    let (_c, mut reader) = open_client(&sock, Some("clipboard"));
    assert_eq!(
        transport::sampler_tick(&shared),
        1,
        "the leased feed is visited even though it is not sample-able"
    );
    assert!(
        read_frame(&mut reader).is_none(),
        "a pull-only feed must never push an event frame"
    );

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn a_release_stops_the_push() {
    let (_dir, sock) = scratch("release-stop");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let server = spawn_server(&sock, &shared, &stop);

    let (mut stream, mut reader) = open_client(&sock, Some("sysinfo"));
    stream.write_all(b"{\"release\":\"sysinfo\"}\n").unwrap();
    stream.flush().unwrap();
    let mut ack = String::new();
    reader.read_line(&mut ack).expect("release ack");
    assert!(ack.contains("\"released\""), "{ack}");

    assert_eq!(
        transport::sampler_tick(&shared),
        0,
        "no lease left → nothing sampled, nothing pushed"
    );
    assert!(read_frame(&mut reader).is_none(), "no event after release");

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}

#[test]
fn a_disconnected_client_leaves_no_sink_and_no_event() {
    // The connection thread's writer drains and then both the lease and the sink
    // die with it; a later tick has nothing to route to and panics on no write
    // (the send to a dead sink is simply ignored).
    let (_dir, sock) = scratch("disconnect-sink");
    let shared = Arc::new(Shared::new());
    let stop = Arc::new(AtomicBool::new(false));
    let server = spawn_server(&sock, &shared, &stop);

    let (c, reader) = open_client(&sock, Some("sysinfo"));
    drop(reader);
    drop(c); // vanish without releasing

    let both_gone = wait_until(2, || {
        let no_leases = shared.leases.lock().unwrap().is_empty();
        let no_sinks = shared.sinks.lock().unwrap().is_empty();
        no_leases && no_sinks
    });
    assert!(
        both_gone,
        "D-005: a vanished client stops sampling and unregisters its sink"
    );
    assert_eq!(
        transport::sampler_tick(&shared),
        0,
        "no route to a dead client"
    );

    stop.store(true, Ordering::SeqCst);
    server.join().unwrap().unwrap();
}
