// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::Violation;

const SPDX_ID: &str = "SPDX-License-Identifier: ";
const SPDX_OK: &str = "SPDX-License-Identifier: AGPL-3.0-or-later";
const COPY: &str = "Copyright (C) 2026 Duzng510";
const DERIVED: &str = "Derived from serpantinum: ";

fn is_hex40(s: &str) -> bool {
    s.len() == 40 && s.bytes().all(|b| b.is_ascii_hexdigit())
}

/// LA2 — header rules for one file, judged on its first five lines only, so a
/// license word buried in a docstring cannot satisfy the law.
pub fn violations(text: &str, path: &str) -> Vec<Violation> {
    let head: Vec<&str> = text.lines().take(5).collect();
    let has = |needle: &str| head.iter().any(|l| l.contains(needle));
    let mut out = Vec::new();

    if !has(SPDX_OK) {
        out.push(Violation::new(
            "LA2",
            path,
            if has(SPDX_ID) {
                String::from("SPDX id present but not `AGPL-3.0-or-later`")
            } else {
                "missing `SPDX-License-Identifier: AGPL-3.0-or-later`".into()
            },
        ));
    }
    if !has(COPY) {
        out.push(Violation::new(
            "LA2",
            path,
            "missing `Copyright (C) 2026 Duzng510`",
        ));
    }

    for line in head.iter().filter(|l| l.contains(DERIVED)) {
        let after = line.split(DERIVED).nth(1).unwrap_or("");
        match after.split_once('@') {
            None => out.push(Violation::new(
                "LA2",
                path,
                "provenance line has no `@ <40-hex>` upstream commit",
            )),
            Some((upstream_path, sha)) => {
                let sha = sha.trim();
                let upstream_path = upstream_path.trim();
                if upstream_path.is_empty() {
                    out.push(Violation::new(
                        "LA2",
                        path,
                        "provenance line has no upstream path",
                    ));
                }
                if !is_hex40(sha) {
                    out.push(Violation::new(
                        "LA2",
                        path,
                        format!("provenance sha `{sha}` is not 40 hex chars"),
                    ));
                }
            }
        }
    }
    out
}
