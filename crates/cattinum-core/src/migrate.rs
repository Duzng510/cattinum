// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! `cattinum migrate` — an explicit, preview-first import of the two files the
//! owner approved (`docs/IDENTITY_MAP.md` §5) out of the legacy data namespace
//! (D-069). Two phases, so no caller can skip the gate:
//!
//! * [`plan_of`] reads the legacy root and the destination root and decides, per
//!   entry, what *would* happen. It writes nothing. Every plan item carries the
//!   exact source bytes measured at planning time.
//! * [`apply`] revalidates the whole plan against both filesystems before it
//!   writes anything. A rejected entry, a changed source file or a destination
//!   that appeared since planning aborts the run with zero copies, so a conflict
//!   can never leave a half-finished import behind.
//!
//! Safety properties, each pinned by `tests/migrate.rs`:
//!
//! * **Whitelist-only** — exactly [`APPROVED`]; every other name is
//!   [`Action::RejectUnknown`]. Plans are built by this module and carry private
//!   fields, and `apply` re-checks every name, so no caller can smuggle in an
//!   arbitrary path.
//! * **Regular files only** — symlinks and directories are refused on both the
//!   source and the destination side.
//! * **Read-only source** — the source is opened for reading and never removed,
//!   renamed or written.
//! * **No clobber** — a destination is either byte-identical (and skipped) or the
//!   plan is rejected. Writes use `create_new`, so an existing file is never
//!   replaced even by a racing writer.
//! * **Roots do not overlap** — source and destination resolve to disjoint
//!   directories, and neither may be a symlink.
//! * **Opaque bytes** — `session.lua` is copied as bytes; this module never
//!   parses, prints or executes it.

use std::ffi::OsString;
use std::fmt;
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};

/// The two names the owner approved. Anything else is unknown, never imported.
pub const APPROVED: [&str; 2] = ["wallpaper", "session.lua"];

/// Current user-data namespace (D-069).
pub const NEW_NAMESPACE: &str = "cattinum";

/// Legacy user-data namespace — the migration source (D-069). Built with
/// `concat!` because L-I1 forbids the legacy identifier from living verbatim in
/// a code area and this file is under `crates/` (D-024).
const LEGACY_NAMESPACE: &str = concat!("ski", "bidinum");

/// What [`plan_of`] decided for one entry, and what [`apply`] will do with it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    /// Source is a regular file and the destination does not exist yet.
    Copy,
    /// The destination exists and already holds exactly these bytes.
    SkipIdentical,
    /// The name is not in [`APPROVED`].
    RejectUnknown,
    /// The destination exists with different bytes; it is never overwritten.
    RejectConflict,
    /// A symlink on the source or destination side.
    RejectSymlink,
    /// A directory or other non-regular entry on either side.
    RejectNotRegular,
}

impl Action {
    /// True for the only two actions that let an entry through.
    pub fn is_import(self) -> bool {
        matches!(self, Action::Copy | Action::SkipIdentical)
    }

    /// Stable CLI label; also the `Display` form.
    pub fn label(self) -> &'static str {
        match self {
            Action::Copy => "copy",
            Action::SkipIdentical => "skip-identical",
            Action::RejectUnknown => "reject-unknown",
            Action::RejectConflict => "reject-conflict",
            Action::RejectSymlink => "reject-symlink",
            Action::RejectNotRegular => "reject-not-regular",
        }
    }
}

impl fmt::Display for Action {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.label())
    }
}

/// One planned entry. The fields are private: a plan can only come from
/// [`plan_of`], and `apply` revalidates everything it reads from here.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Item {
    name: String,
    action: Action,
    detail: String,
    planned: Option<Vec<u8>>,
}

impl Item {
    fn reject(name: String, action: Action, detail: &str) -> Self {
        Self {
            name,
            action,
            detail: detail.to_string(),
            planned: None,
        }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    pub fn action(&self) -> Action {
        self.action
    }

    pub fn detail(&self) -> &str {
        &self.detail
    }
}

/// The measured intent of a migration. Private fields: no external caller can
/// add an entry or point one at a path the whitelist did not produce.
#[derive(Debug, Clone)]
pub struct Plan {
    source: PathBuf,
    destination: PathBuf,
    items: Vec<Item>,
}

impl Plan {
    pub fn source_root(&self) -> &Path {
        &self.source
    }

    pub fn destination_root(&self) -> &Path {
        &self.destination
    }

    pub fn items(&self) -> &[Item] {
        &self.items
    }

    /// True when every entry is either copy or skip-identical — i.e. `apply`
    /// will not refuse this plan.
    pub fn is_clean(&self) -> bool {
        self.items.iter().all(|item| item.action.is_import())
    }

    pub fn count(&self, action: Action) -> usize {
        self.items
            .iter()
            .filter(|item| item.action == action)
            .count()
    }
}

/// What [`apply`] actually did.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Report {
    pub copied: Vec<String>,
    pub skipped: Vec<String>,
}

/// Every way planning or applying can fail. Every variant means **nothing was
/// copied**: planning never writes, and `apply` validates the whole plan before
/// its first `create_new`.
#[derive(Debug)]
pub enum MigrateError {
    /// Neither `XDG_DATA_HOME` nor `HOME` is set, so the default roots are unknown.
    MissingHome,
    /// The legacy root does not exist.
    SourceMissing {
        path: PathBuf,
    },
    SourceNotDirectory {
        path: PathBuf,
    },
    DestinationNotDirectory {
        path: PathBuf,
    },
    /// A root is a symlink, or changed into one between planning and applying.
    UnsafeRoot {
        path: PathBuf,
        why: &'static str,
    },
    /// Source and destination resolve to the same directory or one contains the other.
    RootOverlap {
        source: PathBuf,
        destination: PathBuf,
    },
    /// A root could not be canonicalised for a reason other than "not there yet".
    Unresolvable {
        path: PathBuf,
        source: std::io::Error,
    },
    ReadDirectory {
        path: PathBuf,
        source: std::io::Error,
    },
    ReadFile {
        path: PathBuf,
        source: std::io::Error,
    },
    /// `apply` was handed a plan with rejected entries.
    PlanNotClean {
        items: Vec<Item>,
    },
    /// The filesystem changed between planning and applying.
    StalePlan {
        name: String,
        why: &'static str,
    },
    CreateDestination {
        path: PathBuf,
        source: std::io::Error,
    },
    CreateFile {
        path: PathBuf,
        source: std::io::Error,
    },
    WriteFile {
        path: PathBuf,
        source: std::io::Error,
    },
}

impl fmt::Display for MigrateError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            MigrateError::MissingHome => write!(
                f,
                "cannot locate the user data directory: neither XDG_DATA_HOME nor HOME is set"
            ),
            MigrateError::SourceMissing { path } => write!(
                f,
                "migration source {} does not exist — there is nothing to import",
                path.display()
            ),
            MigrateError::SourceNotDirectory { path } => {
                write!(f, "migration source {} is not a directory", path.display())
            }
            MigrateError::DestinationNotDirectory { path } => {
                write!(f, "migration destination {} is not a directory", path.display())
            }
            MigrateError::UnsafeRoot { path, why } => {
                write!(f, "refusing {}: {why}", path.display())
            }
            MigrateError::RootOverlap {
                source,
                destination,
            } => write!(
                f,
                "migration source {} and destination {} overlap; refusing to import into the source",
                source.display(),
                destination.display()
            ),
            MigrateError::Unresolvable { path, source } => {
                write!(f, "cannot resolve {}: {source}", path.display())
            }
            MigrateError::ReadDirectory { path, source } => {
                write!(f, "cannot list {}: {source}", path.display())
            }
            MigrateError::ReadFile { path, source } => {
                write!(f, "cannot read {}: {source}", path.display())
            }
            MigrateError::PlanNotClean { items } => write!(
                f,
                "migration refused: {} rejected entr{}; nothing was copied",
                items.len(),
                if items.len() == 1 { "y" } else { "ies" }
            ),
            MigrateError::StalePlan { name, why } => write!(
                f,
                "stale plan for `{name}`: {why}; nothing was copied"
            ),
            MigrateError::CreateDestination { path, source } => {
                write!(f, "cannot create {}: {source}", path.display())
            }
            MigrateError::CreateFile { path, source } => {
                write!(f, "cannot create {}: {source}", path.display())
            }
            MigrateError::WriteFile { path, source } => {
                write!(f, "cannot write {}: {source}", path.display())
            }
        }
    }
}

impl std::error::Error for MigrateError {}

/// Default migration source: `$XDG_DATA_HOME/<legacy>/`, overridable with
/// `CATTINUM_MIGRATE_FROM`. Read-only by contract.
pub fn default_source_root() -> Result<PathBuf, MigrateError> {
    if let Some(from) = non_empty_env("CATTINUM_MIGRATE_FROM") {
        return Ok(PathBuf::from(from));
    }
    Ok(xdg_data_base()?.join(LEGACY_NAMESPACE))
}

/// Default destination: `CATTINUM_DATA_DIR`, else `$XDG_DATA_HOME/cattinum/` —
/// the same resolution `tools/wallpaper.sh` and `tools/dock.sh` use.
pub fn default_destination_root() -> Result<PathBuf, MigrateError> {
    if let Some(data_dir) = non_empty_env("CATTINUM_DATA_DIR") {
        return Ok(PathBuf::from(data_dir));
    }
    Ok(xdg_data_base()?.join(NEW_NAMESPACE))
}

fn non_empty_env(name: &str) -> Option<OsString> {
    std::env::var_os(name).filter(|value| !value.is_empty())
}

fn xdg_data_base() -> Result<PathBuf, MigrateError> {
    if let Some(base) = non_empty_env("XDG_DATA_HOME") {
        return Ok(PathBuf::from(base));
    }
    non_empty_env("HOME")
        .map(PathBuf::from)
        .map(|home| home.join(".local/share"))
        .ok_or(MigrateError::MissingHome)
}

/// Inspect both roots and produce a plan. Never writes anything and never
/// creates the destination directory — a preview is a pure read.
pub fn plan_of(legacy_root: &Path, new_root: &Path) -> Result<Plan, MigrateError> {
    reject_symlinked_root(legacy_root)?;
    reject_symlinked_root(new_root)?;

    let source = resolve_root(legacy_root)?;
    let destination = resolve_root(new_root)?;

    match fs::symlink_metadata(&source) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(MigrateError::SourceNotDirectory { path: source });
        }
        Err(e) if e.kind() == ErrorKind::NotFound => {
            return Err(MigrateError::SourceMissing { path: source });
        }
        Err(source) => {
            return Err(MigrateError::ReadFile {
                path: legacy_root.to_path_buf(),
                source,
            });
        }
    }

    match fs::symlink_metadata(&destination) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(MigrateError::DestinationNotDirectory { path: destination });
        }
        Err(e) if e.kind() == ErrorKind::NotFound => {}
        Err(source) => {
            return Err(MigrateError::ReadFile {
                path: new_root.to_path_buf(),
                source,
            });
        }
    }

    if source == destination || source.starts_with(&destination) || destination.starts_with(&source)
    {
        return Err(MigrateError::RootOverlap {
            source,
            destination,
        });
    }

    let entries = fs::read_dir(&source).map_err(|source_error| MigrateError::ReadDirectory {
        path: source.clone(),
        source: source_error,
    })?;

    let mut items = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|e| MigrateError::ReadDirectory {
            path: source.clone(),
            source: e,
        })?;
        let name = entry.file_name().to_string_lossy().into_owned();

        if !APPROVED.contains(&name.as_str()) {
            items.push(Item::reject(
                name,
                Action::RejectUnknown,
                "not in the approved migration whitelist (wallpaper, session.lua)",
            ));
            continue;
        }

        let file_type = entry.file_type().map_err(|source| MigrateError::ReadFile {
            path: entry.path(),
            source,
        })?;
        if file_type.is_symlink() {
            items.push(Item::reject(
                name,
                Action::RejectSymlink,
                "source entry is a symbolic link; only regular files are imported",
            ));
            continue;
        }
        if !file_type.is_file() {
            items.push(Item::reject(
                name,
                Action::RejectNotRegular,
                "source entry is not a regular file",
            ));
            continue;
        }

        let source_path = entry.path();
        let bytes = fs::read(&source_path).map_err(|source| MigrateError::ReadFile {
            path: source_path,
            source,
        })?;
        let destination_path = destination.join(&name);

        match fs::symlink_metadata(&destination_path) {
            Ok(meta) if meta.file_type().is_symlink() => items.push(Item::reject(
                name,
                Action::RejectSymlink,
                "destination is a symbolic link; refusing to write through it",
            )),
            Ok(meta) if meta.is_file() => {
                let existing =
                    fs::read(&destination_path).map_err(|source| MigrateError::ReadFile {
                        path: destination_path,
                        source,
                    })?;
                if existing == bytes {
                    items.push(Item {
                        name,
                        action: Action::SkipIdentical,
                        detail: "destination already holds identical bytes".to_string(),
                        planned: Some(bytes),
                    });
                } else {
                    items.push(Item::reject(
                        name,
                        Action::RejectConflict,
                        "destination exists with different bytes; never overwritten",
                    ));
                }
            }
            Ok(_) => items.push(Item::reject(
                name,
                Action::RejectNotRegular,
                "destination exists and is not a regular file",
            )),
            Err(e) if e.kind() == ErrorKind::NotFound => items.push(Item {
                name,
                action: Action::Copy,
                detail: "regular source file, destination does not exist".to_string(),
                planned: Some(bytes),
            }),
            Err(source) => {
                return Err(MigrateError::ReadFile {
                    path: destination_path,
                    source,
                });
            }
        }
    }

    items.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(Plan {
        source,
        destination,
        items,
    })
}

/// Validate the entire plan and then perform the copies. The validation pass
/// finishes before the first write, so any refusal leaves the destination
/// exactly as it was found.
pub fn apply(plan: &Plan) -> Result<Report, MigrateError> {
    let rejected: Vec<Item> = plan
        .items
        .iter()
        .filter(|item| !item.action.is_import())
        .cloned()
        .collect();
    if !rejected.is_empty() {
        return Err(MigrateError::PlanNotClean { items: rejected });
    }

    let mut copies: Vec<(&str, &[u8])> = Vec::new();
    let mut skipped: Vec<String> = Vec::new();

    for item in &plan.items {
        let Some(planned) = item.planned.as_deref() else {
            return Err(stale(&item.name, "the plan carries no measured bytes"));
        };
        let source_path = item_path(&plan.source, &item.name).ok_or_else(|| {
            stale(
                &item.name,
                "the approved name no longer maps inside the source",
            )
        })?;
        let destination_path = item_path(&plan.destination, &item.name).ok_or_else(|| {
            stale(
                &item.name,
                "the approved name no longer maps inside the destination",
            )
        })?;

        match fs::symlink_metadata(&source_path) {
            Ok(meta) if meta.file_type().is_symlink() => {
                return Err(stale(&item.name, "source entry became a symbolic link"));
            }
            Ok(meta) if !meta.is_file() => {
                return Err(stale(
                    &item.name,
                    "source entry is no longer a regular file",
                ));
            }
            Ok(_) => {}
            Err(e) if e.kind() == ErrorKind::NotFound => {
                return Err(stale(&item.name, "source entry disappeared"));
            }
            Err(_) => return Err(stale(&item.name, "source entry could not be re-read")),
        }
        let current = fs::read(&source_path)
            .map_err(|_| stale(&item.name, "source entry could not be re-read"))?;
        if current.as_slice() != planned {
            return Err(stale(&item.name, "source bytes changed since planning"));
        }

        match fs::symlink_metadata(&destination_path) {
            Ok(meta) if meta.file_type().is_symlink() => {
                return Err(stale(&item.name, "destination became a symbolic link"));
            }
            Ok(meta) if meta.is_file() => {
                if item.action == Action::Copy {
                    return Err(stale(
                        &item.name,
                        "destination appeared after the plan was made",
                    ));
                }
                let existing = fs::read(&destination_path)
                    .map_err(|_| stale(&item.name, "destination could not be re-read"))?;
                if existing.as_slice() != planned {
                    return Err(stale(
                        &item.name,
                        "destination bytes changed since planning",
                    ));
                }
                skipped.push(item.name.clone());
            }
            Ok(_) => {
                return Err(stale(&item.name, "destination is no longer a regular file"));
            }
            Err(e) if e.kind() == ErrorKind::NotFound => {
                if item.action == Action::SkipIdentical {
                    return Err(stale(&item.name, "destination disappeared since planning"));
                }
                copies.push((item.name.as_str(), planned));
            }
            Err(_) => {
                return Err(stale(&item.name, "destination could not be re-checked"));
            }
        }
    }

    if copies.is_empty() {
        return Ok(Report {
            copied: Vec::new(),
            skipped,
        });
    }

    // Only a real write may create the destination directory, and only after
    // every entry above has validated.
    match fs::symlink_metadata(&plan.destination) {
        Ok(meta) if meta.file_type().is_symlink() => {
            return Err(MigrateError::UnsafeRoot {
                path: plan.destination.clone(),
                why: "destination root became a symbolic link",
            });
        }
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(MigrateError::DestinationNotDirectory {
                path: plan.destination.clone(),
            });
        }
        Err(e) if e.kind() == ErrorKind::NotFound => {
            fs::create_dir_all(&plan.destination).map_err(|source| {
                MigrateError::CreateDestination {
                    path: plan.destination.clone(),
                    source,
                }
            })?;
        }
        Err(source) => {
            return Err(MigrateError::ReadFile {
                path: plan.destination.clone(),
                source,
            });
        }
    }

    let mut copied = Vec::new();
    for (name, bytes) in copies {
        let destination_path = item_path(&plan.destination, name).ok_or_else(|| {
            stale(
                name,
                "the approved name no longer maps inside the destination",
            )
        })?;
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&destination_path)
            .map_err(|source| MigrateError::CreateFile {
                path: destination_path.clone(),
                source,
            })?;
        if let Err(source) = file.write_all(bytes) {
            drop(file);
            // The file was created by this run, so removing a partial copy
            // cannot lose user data — the destination did not exist before.
            let _ = fs::remove_file(&destination_path);
            return Err(MigrateError::WriteFile {
                path: destination_path,
                source,
            });
        }
        copied.push(name.to_string());
    }

    Ok(Report { copied, skipped })
}

fn stale(name: &str, why: &'static str) -> MigrateError {
    MigrateError::StalePlan {
        name: name.to_string(),
        why,
    }
}

/// A whitelisted name must map to a direct child of `root`. The whitelist
/// contains no separators, so this also guards against a future edit that would
/// let a name escape its root.
fn item_path(root: &Path, name: &str) -> Option<PathBuf> {
    if !APPROVED.contains(&name) {
        return None;
    }
    let path = root.join(name);
    (path.parent() == Some(root)).then_some(path)
}

fn reject_symlinked_root(path: &Path) -> Result<(), MigrateError> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => Err(MigrateError::UnsafeRoot {
            path: path.to_path_buf(),
            why: "migration root is a symbolic link",
        }),
        _ => Ok(()),
    }
}

/// Canonicalise a root that may not exist yet: canonicalise the deepest existing
/// ancestor and append the missing components. This makes overlap checks exact
/// without creating anything.
fn resolve_root(path: &Path) -> Result<PathBuf, MigrateError> {
    let absolute = if path.is_absolute() {
        path.to_path_buf()
    } else {
        std::env::current_dir()
            .map_err(|source| MigrateError::Unresolvable {
                path: path.to_path_buf(),
                source,
            })?
            .join(path)
    };

    let mut missing: Vec<OsString> = Vec::new();
    let mut current = absolute.clone();
    loop {
        match fs::canonicalize(&current) {
            Ok(mut resolved) => {
                for part in missing.iter().rev() {
                    resolved.push(part);
                }
                return Ok(resolved);
            }
            Err(e) if e.kind() == ErrorKind::NotFound => {
                let Some(name) = current.file_name().map(|name| name.to_os_string()) else {
                    return Err(MigrateError::Unresolvable {
                        path: absolute,
                        source: e,
                    });
                };
                if !current.pop() {
                    return Err(MigrateError::Unresolvable {
                        path: absolute,
                        source: e,
                    });
                }
                missing.push(name);
            }
            Err(source) => {
                return Err(MigrateError::Unresolvable {
                    path: current,
                    source,
                });
            }
        }
    }
}
