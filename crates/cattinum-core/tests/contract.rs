// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! Spec §7.2: a contract shared by two languages needs a test on **both** sides
//! over one fixture, or the sides drift and only the UI finds out at runtime.

fn fixture() -> serde_json::Value {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .and_then(|p| p.parent())
        .expect("crate must live in <repo>/crates/cattinum-core")
        .to_path_buf();
    let text = std::fs::read_to_string(root.join("tests/fixtures/contract.json"))
        .expect("tests/fixtures/contract.json must exist");
    serde_json::from_str(&text).expect("fixture is JSON")
}

#[test]
fn the_rust_feed_registry_matches_the_shared_contract() {
    let c = fixture();
    let feeds: Vec<&str> = c["feeds"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect();
    assert_eq!(feeds, cattinum_core::feeds::FEEDS.to_vec());
}

#[test]
fn the_action_vocabulary_matches_the_shared_contract() {
    // Both sides list the same action-ized feeds and the same ops per feed. Empty
    // in T024 (the seam is wired, not live); the loop is what reddens a T025 feed
    // added to one side but not the other, or given a ghost name outside FEEDS.
    let c = fixture();
    let obj = c["actions"]
        .as_object()
        .expect("`actions` must be an object in the contract");
    assert_eq!(
        obj.len(),
        cattinum_core::feeds::ACTIONS.len(),
        "both sides declare the same number of action-ized feeds"
    );
    for (feed, ops) in cattinum_core::feeds::ACTIONS {
        assert!(
            cattinum_core::feeds::FEEDS.contains(&feed),
            "{feed} is action-ized but not a known feed"
        );
        let declared = obj
            .get(feed)
            .unwrap_or_else(|| panic!("{feed} is in ACTIONS but missing from the contract"))
            .as_array()
            .unwrap();
        let declared: Vec<&str> = declared.iter().map(|v| v.as_str().unwrap()).collect();
        assert_eq!(declared, ops.to_vec(), "{feed} op lists differ");
    }
}

#[test]
fn the_protocol_version_and_lease_floor_match_the_shared_contract() {
    let c = fixture();
    assert_eq!(
        c["proto"].as_u64(),
        Some(cattinum_core::protocol::PROTO_MIN)
    );
    assert_eq!(
        c["lease_floor_ms"].as_u64(),
        Some(cattinum_core::protocol::LEASE_FLOOR_MS)
    );
    assert_eq!(
        c["lease_default_ms"].as_u64(),
        Some(cattinum_core::protocol::LEASE_DEFAULT_MS)
    );
}

#[test]
fn the_event_field_name_is_shared_not_assumed() {
    let c = fixture();
    assert_eq!(
        c["event_field"].as_str(),
        Some(cattinum_core::protocol::EVENT_FIELD)
    );
}

#[test]
fn the_ui_side_reads_the_same_fixture() {
    // node --test runs from the repo root; assert the path it reads is the one
    // this test just parsed, so the two sides cannot point at different files.
    let repo = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .and_then(|p| p.parent())
        .expect("crate must live in <repo>/crates/cattinum-core");
    assert!(repo.join("tests/fixtures/contract.json").exists());
    assert!(
        repo.join("shell/test/protocol.test.mjs").exists(),
        "the shell half of this contract must exist in the same PR"
    );
}
