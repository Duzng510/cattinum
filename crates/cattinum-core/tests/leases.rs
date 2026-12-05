// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! D-005: the daemon samples a feed only while a client holds a lease.

use cattinum_core::leases::LeaseTable;

#[test]
fn shortest_interval_wins_while_any_lease_is_held() {
    let mut t = LeaseTable::new();
    t.acquire("sysinfo", 1, 2000);
    t.acquire("sysinfo", 2, 500);
    assert_eq!(t.due(), vec![("sysinfo", 500u64)]);

    t.release("sysinfo", 2);
    assert_eq!(t.due(), vec![("sysinfo", 2000u64)]);

    t.release("sysinfo", 1);
    assert!(
        t.is_empty(),
        "sampling must stop when the last lease is gone"
    );
    assert_eq!(t.due(), vec![]);
}

#[test]
fn releasing_a_lease_twice_is_not_an_error() {
    let mut t = LeaseTable::new();
    t.acquire("clipboard", 7, 1000);
    t.release("clipboard", 7);
    t.release("clipboard", 7);
    assert!(t.is_empty());
}

#[test]
fn dropping_a_client_drops_every_lease_it_held() {
    let mut t = LeaseTable::new();
    t.acquire("sysinfo", 3, 1000);
    t.acquire("screentime", 3, 500);
    t.acquire("sysinfo", 4, 3000);
    t.release_client(3);
    assert_eq!(t.due(), vec![("sysinfo", 3000u64)], "other clients survive");
}

#[test]
fn two_feeds_are_due_independently_in_a_stable_order() {
    let mut t = LeaseTable::new();
    t.acquire("screentime", 1, 700);
    t.acquire("sysinfo", 2, 300);
    assert_eq!(t.due(), vec![("screentime", 700u64), ("sysinfo", 300u64)]);
}
