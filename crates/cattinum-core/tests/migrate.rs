// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Duzng510

//! The migration importer (T047, D-069) is preview-first and non-destructive.
//! Each test owns an isolated temporary tree and removes it on drop, so a panic
//! cannot leak fixtures into the next run.

use cattinum_core::migrate::{apply, plan_of, Action, MigrateError};
use std::fs;
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};

const WALLPAPER: &[u8] = b"/pictures/wall.png\n";
const SESSION: &[u8] = b"-- session fixture; opaque to the importer\n";

struct Scrub {
    root: PathBuf,
}

impl Scrub {
    fn new(tag: &str) -> Self {
        let root =
            std::env::temp_dir().join(format!("cattinum-migrate-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).expect("scratch root");
        Self { root }
    }

    fn path(&self, rel: &str) -> PathBuf {
        self.root.join(rel)
    }

    fn legacy(&self) -> PathBuf {
        self.path("legacy")
    }

    fn destination(&self) -> PathBuf {
        self.path("data/cattinum")
    }
}

impl Drop for Scrub {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn write(dir: &Path, name: &str, bytes: &[u8]) {
    fs::create_dir_all(dir).expect("fixture dir");
    fs::write(dir.join(name), bytes).expect("fixture file");
}

fn legacy_with_approved(tag: &str) -> Scrub {
    let scrub = Scrub::new(tag);
    write(&scrub.legacy(), "wallpaper", WALLPAPER);
    write(&scrub.legacy(), "session.lua", SESSION);
    scrub
}

fn actions(plan: &cattinum_core::migrate::Plan) -> Vec<(String, Action)> {
    plan.items()
        .iter()
        .map(|item| (item.name().to_string(), item.action()))
        .collect()
}

#[test]
fn preview_lists_approved_files_and_creates_nothing() {
    let scrub = legacy_with_approved("preview");
    let destination = scrub.destination();

    let plan = plan_of(&scrub.legacy(), &destination).expect("plan");

    assert_eq!(
        actions(&plan),
        vec![
            ("session.lua".to_string(), Action::Copy),
            ("wallpaper".to_string(), Action::Copy),
        ]
    );
    assert!(plan.is_clean());
    assert!(
        !destination.exists(),
        "planning must not create the destination"
    );
}

#[test]
fn only_wallpaper_and_session_lua_are_accepted() {
    assert_eq!(
        cattinum_core::migrate::APPROVED,
        ["wallpaper", "session.lua"]
    );

    let scrub = legacy_with_approved("approved");
    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    for (name, action) in actions(&plan) {
        assert_eq!(action, Action::Copy, "{name} must be approved");
    }
    assert_eq!(plan.items().len(), 2);
}

#[test]
fn dock_and_settings_json_are_rejected_as_unknown() {
    let scrub = legacy_with_approved("dock-settings");
    write(&scrub.legacy(), "dock", b"firefox\n");
    write(&scrub.legacy(), "settings.json", b"{\"theme\":\"dark\"}\n");

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");

    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "dock")
            .map(|item| item.action()),
        Some(Action::RejectUnknown)
    );
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "settings.json")
            .map(|item| item.action()),
        Some(Action::RejectUnknown)
    );
    assert!(!plan.is_clean());
}

#[test]
fn unknown_files_are_rejected() {
    let scrub = legacy_with_approved("unknown");
    write(&scrub.legacy(), "notes.txt", b"keep me out\n");

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");

    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "notes.txt")
            .map(|item| item.action()),
        Some(Action::RejectUnknown)
    );
}

#[test]
fn apply_copies_approved_files_byte_for_byte() {
    let scrub = legacy_with_approved("copy");

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    let report = apply(&plan).expect("apply");

    assert_eq!(report.copied, vec!["session.lua", "wallpaper"]);
    assert!(report.skipped.is_empty());
    assert_eq!(
        fs::read(scrub.destination().join("wallpaper")).expect("wallpaper"),
        WALLPAPER
    );
    assert_eq!(
        fs::read(scrub.destination().join("session.lua")).expect("session.lua"),
        SESSION
    );
}

#[test]
fn apply_never_modifies_the_source() {
    let scrub = legacy_with_approved("source-untouched");
    let legacy = scrub.legacy();
    let before: Vec<_> = fs::read_dir(&legacy)
        .expect("list")
        .map(|entry| entry.expect("entry").file_name())
        .collect();

    let plan = plan_of(&legacy, &scrub.destination()).expect("plan");
    apply(&plan).expect("apply");

    assert_eq!(
        fs::read(legacy.join("wallpaper")).expect("wallpaper"),
        WALLPAPER
    );
    assert_eq!(
        fs::read(legacy.join("session.lua")).expect("session.lua"),
        SESSION
    );
    let after: Vec<_> = fs::read_dir(&legacy)
        .expect("list")
        .map(|entry| entry.expect("entry").file_name())
        .collect();
    assert_eq!(before, after, "the source directory changed");
}

#[test]
fn an_identical_destination_is_skipped() {
    let scrub = legacy_with_approved("identical");
    write(&scrub.destination(), "wallpaper", WALLPAPER);

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "wallpaper")
            .map(|item| item.action()),
        Some(Action::SkipIdentical)
    );

    let report = apply(&plan).expect("apply");
    assert_eq!(report.copied, vec!["session.lua"]);
    assert_eq!(report.skipped, vec!["wallpaper"]);
    assert_eq!(
        fs::read(scrub.destination().join("wallpaper")).expect("wallpaper"),
        WALLPAPER
    );
}

#[test]
fn a_conflicting_destination_is_never_overwritten_and_aborts_the_whole_plan() {
    let scrub = legacy_with_approved("conflict");
    write(
        &scrub.destination(),
        "session.lua",
        b"a different session\n",
    );

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "session.lua")
            .map(|item| item.action()),
        Some(Action::RejectConflict)
    );

    let error = apply(&plan).expect_err("conflict must refuse the plan");
    assert!(
        matches!(error, MigrateError::PlanNotClean { .. }),
        "{error:?}"
    );
    assert_eq!(
        fs::read(scrub.destination().join("session.lua")).expect("session.lua"),
        b"a different session\n",
        "the conflicting destination was modified"
    );
    assert!(
        !scrub.destination().join("wallpaper").exists(),
        "a clean entry must not be copied when another entry conflicts"
    );
}

#[test]
fn a_symlinked_source_entry_is_rejected() {
    let scrub = Scrub::new("source-symlink");
    let target = scrub.path("elsewhere.png");
    fs::write(&target, WALLPAPER).expect("target");
    fs::create_dir_all(scrub.legacy()).expect("legacy dir");
    symlink(&target, scrub.legacy().join("wallpaper")).expect("symlink");
    write(&scrub.legacy(), "session.lua", SESSION);

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "wallpaper")
            .map(|item| item.action()),
        Some(Action::RejectSymlink)
    );
    assert!(matches!(
        apply(&plan),
        Err(MigrateError::PlanNotClean { .. })
    ));
    assert!(!scrub.destination().exists());
}

#[test]
fn a_symlinked_destination_entry_is_rejected() {
    let scrub = legacy_with_approved("destination-symlink");
    let target = scrub.path("existing.png");
    fs::write(&target, WALLPAPER).expect("target");
    fs::create_dir_all(scrub.destination()).expect("destination");
    symlink(&target, scrub.destination().join("wallpaper")).expect("symlink");

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "wallpaper")
            .map(|item| item.action()),
        Some(Action::RejectSymlink)
    );
    assert!(matches!(
        apply(&plan),
        Err(MigrateError::PlanNotClean { .. })
    ));
    assert_eq!(fs::read(&target).expect("target"), WALLPAPER);
}

#[test]
fn a_directory_named_like_a_whitelisted_file_is_rejected() {
    let scrub = Scrub::new("source-directory");
    fs::create_dir_all(scrub.legacy().join("wallpaper")).expect("directory fixture");
    write(&scrub.legacy(), "session.lua", SESSION);

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert_eq!(
        plan.items()
            .iter()
            .find(|item| item.name() == "wallpaper")
            .map(|item| item.action()),
        Some(Action::RejectNotRegular)
    );
    assert!(matches!(
        apply(&plan),
        Err(MigrateError::PlanNotClean { .. })
    ));
}

#[test]
fn repeated_apply_is_idempotent() {
    let scrub = legacy_with_approved("idempotent");
    let destination = scrub.destination();

    let first = plan_of(&scrub.legacy(), &destination).expect("first plan");
    apply(&first).expect("first apply");

    let second = plan_of(&scrub.legacy(), &destination).expect("second plan");
    assert!(second.is_clean());
    assert_eq!(second.count(Action::Copy), 0);
    assert_eq!(second.count(Action::SkipIdentical), 2);

    let report = apply(&second).expect("second apply");
    assert!(report.copied.is_empty());
    assert_eq!(report.skipped, vec!["session.lua", "wallpaper"]);
    assert_eq!(
        fs::read(destination.join("wallpaper")).expect("wallpaper"),
        WALLPAPER
    );
}

#[test]
fn a_stale_source_plan_is_rejected() {
    let scrub = legacy_with_approved("stale-source");
    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");

    fs::write(scrub.legacy().join("wallpaper"), b"/pictures/other.png\n").expect("change source");

    let error = apply(&plan).expect_err("stale source must abort");
    assert!(
        matches!(&error, MigrateError::StalePlan { name, .. } if name == "wallpaper"),
        "{error:?}"
    );
    assert!(
        !scrub.destination().exists(),
        "nothing may be copied from a stale plan"
    );
}

#[test]
fn a_stale_destination_plan_is_rejected() {
    let scrub = legacy_with_approved("stale-destination");
    let destination = scrub.destination();
    let plan = plan_of(&scrub.legacy(), &destination).expect("plan");

    write(&destination, "wallpaper", b"/pictures/appeared.png\n");

    let error = apply(&plan).expect_err("destination drift must abort");
    assert!(matches!(error, MigrateError::StalePlan { .. }), "{error:?}");
    assert_eq!(
        fs::read(destination.join("wallpaper")).expect("wallpaper"),
        b"/pictures/appeared.png\n",
        "the file that appeared was not overwritten"
    );
    assert!(
        !destination.join("session.lua").exists(),
        "no partial import"
    );
}

#[test]
fn a_missing_source_is_an_explicit_error() {
    let scrub = Scrub::new("missing-source");
    let legacy = scrub.legacy();

    let error = plan_of(&legacy, &scrub.destination()).expect_err("missing source");
    assert!(
        matches!(error, MigrateError::SourceMissing { .. }),
        "{error:?}"
    );
    assert!(error.to_string().contains("does not exist"), "{error}");
    assert!(!scrub.destination().exists());
}

#[test]
fn overlapping_roots_are_refused() {
    let scrub = legacy_with_approved("overlap");

    let same = plan_of(&scrub.legacy(), &scrub.legacy()).expect_err("same root");
    assert!(matches!(same, MigrateError::RootOverlap { .. }), "{same:?}");

    let nested = plan_of(&scrub.legacy(), &scrub.legacy().join("data"))
        .expect_err("destination inside source");
    assert!(
        matches!(nested, MigrateError::RootOverlap { .. }),
        "{nested:?}"
    );
}

#[test]
fn a_missing_legacy_dir_preview_creates_no_runtime_state() {
    // A preview of an absent source is an error, and the error itself must not
    // create the destination or any directory next to it.
    let scrub = Scrub::new("no-op");
    let _ = plan_of(&scrub.legacy(), &scrub.destination()).expect_err("missing");
    assert!(!scrub.path("data").exists());
}

#[test]
fn session_lua_is_copied_as_opaque_bytes_and_never_executed() {
    let scrub = Scrub::new("opaque-session");
    let marker = scrub.path("executed-marker");
    let content = format!(
        "-- fixture: would leave a marker if anything executed it\nos.execute(\"touch {}\")\n",
        marker.display()
    );
    write(&scrub.legacy(), "session.lua", content.as_bytes());
    write(&scrub.legacy(), "wallpaper", WALLPAPER);

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    apply(&plan).expect("apply");

    assert!(!marker.exists(), "session.lua must never be executed");
    assert_eq!(
        fs::read(scrub.destination().join("session.lua")).expect("session.lua"),
        content.as_bytes(),
        "the file is imported as opaque bytes"
    );
}

#[test]
fn an_empty_legacy_dir_is_a_clean_no_op() {
    let scrub = Scrub::new("empty");
    fs::create_dir_all(scrub.legacy()).expect("legacy dir");

    let plan = plan_of(&scrub.legacy(), &scrub.destination()).expect("plan");
    assert!(plan.items().is_empty());
    assert!(plan.is_clean());

    let report = apply(&plan).expect("apply");
    assert!(report.copied.is_empty());
    assert!(report.skipped.is_empty());
    assert!(
        !scrub.destination().exists(),
        "a no-op must not create the destination"
    );
}
