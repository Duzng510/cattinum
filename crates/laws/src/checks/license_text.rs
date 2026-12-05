// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::Violation;
use std::path::Path;
use std::process::Command;

/// AGPL-3.0-or-later canonical text, pinned as a hash so the check runs on any
/// machine or CI image — `/usr/share/licenses/spdx/` does not exist there (D-011).
pub const AGPL_SHA256: &str = "d8a6cc31abc16b6748c7a21f21611f5a1ec33f67d22ca23d7da1c19b95496bee";

pub fn violations(root: &Path) -> Vec<Violation> {
    let path = root.join("LICENSE.md");
    if !path.exists() {
        return vec![Violation::new("LA1", "LICENSE.md", "missing: no such file")];
    }
    let out = match Command::new("sha256sum").arg(&path).output() {
        Ok(o) if o.status.success() => o,
        Ok(o) => {
            return vec![Violation::new(
                "LA1",
                "LICENSE.md",
                format!("sha256sum failed: {}", String::from_utf8_lossy(&o.stderr)),
            )]
        }
        Err(e) => {
            return vec![Violation::new(
                "LA1",
                "LICENSE.md",
                format!("MISSING sha256sum: {e}"),
            )]
        }
    };
    let got = String::from_utf8_lossy(&out.stdout)
        .split_whitespace()
        .next()
        .unwrap_or_default()
        .to_string();
    if got == AGPL_SHA256 {
        Vec::new()
    } else {
        vec![Violation::new(
            "LA1",
            "LICENSE.md",
            format!("sha256 {got} != pinned {AGPL_SHA256}"),
        )]
    }
}
