// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

#[test]
fn license_md_matches_pinned_agpl_sha256() {
    let root = laws::root();
    let v = laws::checks::license_text::violations(&root);
    assert!(v.is_empty(), "LA1 violated: {v:?}");
}
