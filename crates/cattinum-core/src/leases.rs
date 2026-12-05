// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

/// Lease bookkeeping, deliberately free of threads and clocks so the D-005 rule
/// ("a feed is sampled only while somebody is watching it") is a unit test
/// rather than a timing test.
use std::collections::HashMap;

#[derive(Default)]
pub struct LeaseTable {
    /// feed → (client id → requested interval, ms)
    by_feed: HashMap<String, HashMap<u64, u64>>,
}

impl LeaseTable {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn acquire(&mut self, feed: &str, client: u64, interval_ms: u64) {
        self.by_feed
            .entry(feed.to_string())
            .or_default()
            .insert(client, interval_ms);
    }

    pub fn release(&mut self, feed: &str, client: u64) {
        if let Some(clients) = self.by_feed.get_mut(feed) {
            clients.remove(&client);
            if clients.is_empty() {
                self.by_feed.remove(feed);
            }
        }
    }

    /// A client that vanished (socket closed) must not leave sampling behind.
    pub fn release_client(&mut self, client: u64) {
        for clients in self.by_feed.values_mut() {
            clients.remove(&client);
        }
        self.by_feed.retain(|_, clients| !clients.is_empty());
    }

    /// (feed, shortest interval among its current leases), sorted by feed name.
    pub fn due(&self) -> Vec<(&str, u64)> {
        let mut out: Vec<(&str, u64)> = self
            .by_feed
            .iter()
            .map(|(feed, clients)| (feed.as_str(), *clients.values().min().unwrap()))
            .collect();
        out.sort();
        out
    }

    /// (feed, the client ids currently holding a lease on it), sorted by feed
    /// name — the fan-out route the sampler thread pushes a sample along. A
    /// feed nobody leased is absent, so nothing is sampled or pushed for it
    /// (D-005); a feed several clients share lists them all so each gets its
    /// own copy of the one sample the daemon took.
    pub fn recipients(&self) -> Vec<(&str, Vec<u64>)> {
        let mut out: Vec<(&str, Vec<u64>)> = self
            .by_feed
            .iter()
            .map(|(feed, clients)| (feed.as_str(), clients.keys().copied().collect()))
            .collect();
        out.sort();
        out
    }

    pub fn is_empty(&self) -> bool {
        self.by_feed.is_empty()
    }
}
