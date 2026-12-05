// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use laws::checks::headers::violations;

#[test]
fn accepts_a_plain_source_header() {
    let t = "// SPDX-License-Identifier: AGPL-3.0-or-later\n// Copyright (C) 2026 Duzng510\nfn main() {}\n";
    assert!(violations(t, "x.rs").is_empty());
}

#[test]
fn accepts_a_ported_file_with_provenance() {
    let t = "// SPDX-License-Identifier: AGPL-3.0-or-later\n\
             // Copyright (C) 2026 Duzng510\n\
             // Derived from serpantinum: src/scripts/weather.sh @ \
             0000000000000000000000000000000000000000\n";
    assert!(
        violations(t, "y.rs").is_empty(),
        "{:?}",
        violations(t, "y.rs")
    );
}

#[test]
fn rejects_missing_copyright() {
    let t = "// SPDX-License-Identifier: AGPL-3.0-or-later\nfn main() {}\n";
    let v = violations(t, "z.rs");
    assert_eq!(v.len(), 1);
    assert_eq!(v[0].law, "LA2");
    assert!(v[0].detail.contains("Copyright"));
}

#[test]
fn rejects_a_foreign_license_id() {
    let t = "// SPDX-License-Identifier: MIT\n// Copyright (C) 2026 Duzng510\n";
    assert_eq!(violations(t, "w.rs").len(), 1);
}

#[test]
fn rejects_a_truncated_provenance_sha() {
    let t = "// SPDX-License-Identifier: AGPL-3.0-or-later\n// Copyright (C) 2026 Duzng510\n\
             // Derived from serpantinum: a/b.sh @ deadbeef\n";
    assert_eq!(violations(t, "v.rs").len(), 1);
}

#[test]
fn every_tracked_source_file_carries_the_header() {
    let root = laws::root();
    let mut bad = Vec::new();
    for f in laws::tracked_files(&root).expect("git ls-files must work") {
        let rel = f.to_string_lossy().to_string();
        let ext = f
            .extension()
            .map(|e| e.to_string_lossy().to_string())
            .unwrap_or_default();
        if !matches!(
            ext.as_str(),
            "rs" | "ts" | "tsx" | "css" | "conf" | "html" | "qml" | "mjs"
        ) {
            continue;
        }
        let text = laws::read(&root, &f).expect("tracked file readable");
        bad.extend(violations(&text, &rel));
    }
    assert!(bad.is_empty(), "LA2 violated: {bad:#?}");
}
