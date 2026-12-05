// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! L-I1 (T046, R1) — once T045 renamed the product identity to `cattinum`, the
//! legacy brand must not sneak back into the shipped code.
//!
//! The law reads every line of the six **code areas** listed in [`CODE_AREAS`].
//! Everything under `docs/` — evidence, task logs, specs and plans — is
//! deliberately **outside** those areas: those files record the rename *as
//! history*, and rewriting them would break the provenance the registry, `L-E1`
//! and `L-R1` point at.
//!
//! Unlike L9/L10 this law does **not** skip comment lines. What it forbids is a
//! *name*, and a name in a comment is the identifier back in code just as much
//! as one in a call. It therefore leans on the repo's needle rule (D-024): this
//! file builds each needle with `concat!`, and the integration test builds each
//! fixture the same way, so the checker and its own test — both under `crates/`,
//! inside a code area — pass the law they enforce.
//!
//! The three needles match the three shapes the census measured: the lowercase
//! token (binary, crate path, instance, env root, log prefix), the `ENV_`
//! prefix, and the capitalised product/type name.

use crate::Violation;

/// The directories a legacy identifier may not live in. Everything the repo
/// ships as history (docs, evidence, this crate's own test fixtures) is out of
/// scope by construction, not by a named exception.
pub const CODE_AREAS: &[&str] = &["crates/", "shell/", "tools/", "bin/", "hypr/", ".github/"];

/// Legacy needles, built with `concat!` (D-024) so this source does not hold the
/// strings it hunts for. Each covers one casing the census measured.
const NEEDLES: &[&str] = &[
    concat!("ski", "bi"),  // binary, crate path, instance, env root, log prefix
    concat!("SKI", "BI_"), // environment-variable prefix
    concat!("Ski", "bi"),  // product / type name
];

/// Is `rel` inside one of the code areas the law guards?
pub fn in_code_area(rel: &str) -> bool {
    CODE_AREAS.iter().any(|area| rel.starts_with(area))
}

/// L-I1 violations for one file: every line of a code-area file that carries a
/// legacy identifier. A file outside [`CODE_AREAS`] always returns clean.
pub fn legacy_violations(rel: &str, text: &str) -> Vec<Violation> {
    if !in_code_area(rel) {
        return Vec::new();
    }
    let mut out = Vec::new();
    for (n, line) in text.lines().enumerate() {
        if let Some(hit) = NEEDLES.iter().find(|needle| line.contains(**needle)) {
            out.push(Violation::new(
                "L-I1",
                rel,
                format!(
                    "line {}: legacy identifier `{hit}` is back in a code area — the rename \
                     to cattinum is settled",
                    n + 1
                ),
            ));
        }
    }
    out
}
