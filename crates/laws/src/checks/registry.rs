// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

use crate::Violation;
use std::path::Path;
use std::process::Command;

const STATUSES: &[&str] = &["PLANNED", "IN PROGRESS", "DONE", "BLOCKED"];
const MATRIX_STATUSES: &[&str] = &["todo", "doing", "done"];

const TASKS_HEADER: &[&str] = &["ID", "Title", "Status", "Branch", "Landed", "Task doc"];
const MATRIX_HEADER: &[&str] = &[
    "Surface",
    "Upstream path",
    "Module",
    "Stage",
    "Status",
    "Machine AC",
    "Human AC",
];

fn cells(line: &str) -> Vec<String> {
    line.trim()
        .trim_matches('|')
        .split('|')
        .map(|c| c.trim().to_string())
        .collect()
}

fn is_separator(c: &[String]) -> bool {
    !c.is_empty()
        && c.iter()
            .all(|x| x.is_empty() || x.chars().all(|ch| ch == '-'))
}

/// Rows of the single table whose header equals `header`. Registry and parity
/// files carry other tables (conventions, rules); reading their rows as task
/// rows is how a law starts failing on prose.
fn data_rows(md: &str, header: &[&str]) -> Vec<Vec<String>> {
    let mut rows = Vec::new();
    let mut inside = false;
    for line in md.lines() {
        let t = line.trim();
        if !t.starts_with('|') {
            inside = false;
            continue;
        }
        let c = cells(t);
        if c.iter().map(String::as_str).collect::<Vec<&str>>() == header {
            inside = true;
            continue;
        }
        if !inside || is_separator(&c) {
            continue;
        }
        rows.push(c);
    }
    rows
}

fn is_sha(s: &str) -> bool {
    (s.len() == 7 || s.len() == 40) && s.bytes().all(|b| b.is_ascii_hexdigit())
}

fn git(root: &Path, args: &[&str]) -> Result<bool, String> {
    let out = Command::new("git")
        .arg("-C")
        .arg(root)
        .args(args)
        .output()
        .map_err(|e| format!("git unavailable: {e}"))?;
    Ok(out.status.success())
}

/// L-R1 (shape half) — every registry row has a known status, and a DONE row
/// must name a sha rather than prose.
pub fn tasks_violations(tasks_md: &str) -> Vec<Violation> {
    let mut out = Vec::new();
    for c in data_rows(tasks_md, TASKS_HEADER) {
        if c.len() < 6 {
            out.push(Violation::new(
                "L-R1",
                "docs/TASKS.md",
                format!("{}: row has {} cells, expected 6", c[0], c.len()),
            ));
            continue;
        }
        if !STATUSES.contains(&c[2].as_str()) {
            out.push(Violation::new(
                "L-R1",
                "docs/TASKS.md",
                format!("{}: Status `{}` not in {STATUSES:?}", c[0], c[2]),
            ));
        }
        if c[2] == "DONE" && c[4] == "-" {
            out.push(Violation::new(
                "L-R1",
                "docs/TASKS.md",
                format!("{}: DONE but Landed is `-` — cite the merge sha", c[0]),
            ));
        } else if c[2] == "DONE" && !is_sha(&c[4]) {
            out.push(Violation::new(
                "L-R1",
                "docs/TASKS.md",
                format!("{}: Landed `{}` is not a 7 or 40 hex sha", c[0], c[4]),
            ));
        }
    }
    out
}

/// The base history, in the order a checkout can name it: a local `main` when the
/// developer has one, otherwise `origin/main` — which is all a CI checkout of a
/// pull request gets (measured on PR #5, where every DONE row reported "no `main`
/// ref"). Neither existing is still a FAIL, never a skip: the fallback is a ref
/// name, not a loosened rule.
fn base_ref(root: &Path) -> Option<&'static str> {
    ["main", "origin/main"]
        .into_iter()
        .find(|r| git(root, &["rev-parse", "--verify", "--quiet", r]).unwrap_or(false))
}

/// L-R1 (git half) — the cited sha must exist and be reachable from the base
/// history. A DONE row naming a commit that only lives on a branch is not landed.
/// A missing base ref is a violation, never a skip.
pub fn landed_violations(root: &Path, tasks_md: &str) -> Vec<Violation> {
    let mut out = Vec::new();
    let base = base_ref(root);
    for c in data_rows(tasks_md, TASKS_HEADER) {
        if c.len() < 6 || c[2] != "DONE" || !is_sha(&c[4]) {
            continue;
        }
        let sha = &c[4];
        let v = match base {
            None => Some(Violation::new(
                "L-R1",
                "docs/TASKS.md",
                format!(
                    "{}: no `main` or `origin/main` ref to check `{sha}` against",
                    c[0]
                ),
            )),
            Some(r) => match (
                git(root, &["cat-file", "-e", &format!("{sha}^{{commit}}")]),
                git(root, &["merge-base", "--is-ancestor", sha, r]),
            ) {
                (Err(e), _) | (_, Err(e)) => Some(Violation::new("L-R1", "docs/TASKS.md", e)),
                (Ok(false), _) => Some(Violation::new(
                    "L-R1",
                    "docs/TASKS.md",
                    format!(
                        "{}: Landed `{sha}` is not a commit in this repository",
                        c[0]
                    ),
                )),
                (Ok(true), Ok(false)) => Some(Violation::new(
                    "L-R1",
                    "docs/TASKS.md",
                    format!(
                        "{}: Landed `{sha}` exists but is not an ancestor of {r}",
                        c[0]
                    ),
                )),
                (Ok(true), Ok(true)) => None,
            },
        };
        out.extend(v);
    }
    out
}

/// L-R2 — a `done` parity row must name a module that exists on disk, else the
/// ledger claims work that was never written.
pub fn matrix_violations(matrix_md: &str, root: &Path) -> Vec<Violation> {
    let mut out = Vec::new();
    for c in data_rows(matrix_md, MATRIX_HEADER) {
        if c.len() < 7 {
            out.push(Violation::new(
                "L-R2",
                "docs/FEATURE_MATRIX.md",
                format!("{}: row has {} cells, expected 7", c[0], c.len()),
            ));
            continue;
        }
        if !MATRIX_STATUSES.contains(&c[4].as_str()) {
            out.push(Violation::new(
                "L-R2",
                "docs/FEATURE_MATRIX.md",
                format!("{}: Status `{}` not in {MATRIX_STATUSES:?}", c[0], c[4]),
            ));
        }
        if c[4] == "done" && (c[2] == "-" || !root.join(&c[2]).exists()) {
            out.push(Violation::new(
                "L-R2",
                "docs/FEATURE_MATRIX.md",
                format!("{}: done but module `{}` does not exist", c[0], c[2]),
            ));
        }
    }
    out
}

/// L-R3 — every repository path the parity ledger cites must resolve on disk.
/// Two shapes are legal and both are checked:
/// - a `Module` cell names a file or directory that exists, whatever the row's
///   status (a `todo` row naming its future file claims a path the tree does not
///   have; the convention is `-` until it lands);
/// - a path in backticks anywhere else is a citation: it resolves exactly, or by
///   the stem convention this ledger uses (`docs/evidence/STEM` standing for
///   `STEM.png` / `STEM.txt`), with `{a,b}` expanded and `*` as a wildcard.
///
/// Tokens with `<...>` placeholders explain the naming scheme and are not paths.
pub fn matrix_path_violations(matrix_md: &str, root: &Path) -> Vec<Violation> {
    let mut out = Vec::new();
    for c in data_rows(matrix_md, MATRIX_HEADER) {
        if c.len() < 7 || c[2] == "-" {
            continue; // L-R2 reports a malformed row; a dash defers the module
        }
        for tok in repo_paths(&c[2]) {
            if !one_resolves(root, &tok) {
                out.push(Violation::new(
                    "L-R3",
                    "docs/FEATURE_MATRIX.md",
                    format!("{}: module `{tok}` does not exist", c[0]),
                ));
            }
        }
    }
    for tok in backticked_paths(matrix_md) {
        for cand in expand_braces(&tok) {
            if !one_resolves(root, &cand) {
                out.push(Violation::new(
                    "L-R3",
                    "docs/FEATURE_MATRIX.md",
                    format!("cited path `{cand}` does not resolve"),
                ));
            }
        }
    }
    out
}

/// Repository-relative paths as this ledger writes them: one of the four trees
/// the repo owns. `src/` is deliberately absent — it names upstream v2.5.4.
/// A token ends at whitespace or punctuation, but `,` and `|` only outside
/// `{a,b}` so brace alternatives stay one token.
fn repo_paths(s: &str) -> Vec<String> {
    const ROOTS: [&str; 5] = ["shell/", "ui/", "crates/", "tools/", "docs/"];
    let mut out = Vec::new();
    let mut i = 0;
    while i < s.len() {
        let Some((start, _)) = ROOTS
            .iter()
            .filter_map(|p| s[i..].find(p).map(|x| (i + x, p.len())))
            .min_by_key(|(x, _)| *x)
        else {
            break;
        };
        let mut depth = 0i32;
        let mut end = s.len();
        for (j, ch) in s[start..].char_indices() {
            match ch {
                '{' => depth += 1,
                '}' => depth -= 1,
                ch if depth == 0
                    && (ch.is_whitespace()
                        || matches!(ch, '`' | ')' | ']' | ',' | ';' | '|' | '+')) =>
                {
                    end = start + j;
                    break;
                }
                _ => {}
            }
        }
        out.push(s[start..end].trim_end_matches('.').to_string());
        i = end;
    }
    out
}

/// Paths inside backticks. Prose outside them talks about paths in passing;
/// a citation is the backticked form, so only that is judged.
fn backticked_paths(md: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = md;
    while let Some(open) = rest.find('`') {
        let after = &rest[open + 1..];
        let Some(close) = after.find('`') else { break };
        let span = &after[..close];
        if !span.contains('<') {
            out.extend(repo_paths(span));
        }
        rest = &after[close + 1..];
    }
    out
}

/// `{a,b}` → one candidate per alternative.
fn expand_braces(tok: &str) -> Vec<String> {
    let mut out = vec![tok.to_string()];
    loop {
        let Some(i) = out.iter().position(|s| s.contains('{') && s.contains('}')) else {
            return out;
        };
        let s = out.swap_remove(i);
        let open = s.find('{').unwrap();
        let close = s.find('}').unwrap();
        for v in s[open + 1..close].split(',') {
            out.push(format!("{}{}{}", &s[..open], v, &s[close + 1..]));
        }
    }
}

/// Exact path, an existing directory, or the ledger's stem convention: at least
/// one entry in the same directory whose name matches `prefix*suffix`.
fn one_resolves(root: &Path, cand: &str) -> bool {
    let cand = cand.trim_end_matches('/');
    if root.join(cand).exists() {
        return true;
    }
    let (Some(parent), Some(name)) = (
        root.join(cand).parent().map(|p| p.to_path_buf()),
        root.join(cand)
            .file_name()
            .and_then(|n| n.to_str())
            .map(str::to_string),
    ) else {
        return false;
    };
    let (prefix, suffix) = match name.split_once('*') {
        Some((a, b)) => (a, b),
        None => (name.as_str(), ""),
    };
    if prefix.is_empty() && suffix.is_empty() {
        return false;
    }
    std::fs::read_dir(parent).is_ok_and(|mut rd| {
        rd.any(|e| {
            e.is_ok_and(|e| {
                let n = e.file_name().to_string_lossy().to_string();
                n.starts_with(prefix) && n.ends_with(suffix)
            })
        })
    })
}
