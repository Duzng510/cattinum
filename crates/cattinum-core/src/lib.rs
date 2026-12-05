// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! `cattinum-core` — one daemon, one socket, leased feeds (spec §4, D-005).

pub mod clipboard;
pub mod dashboard;
pub mod feeds;
pub mod leases;
pub mod migrate;
pub mod protocol;
pub mod search;
pub mod sysinfo;
pub mod transport;
