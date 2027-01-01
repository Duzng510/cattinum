# 0006. Session entry is generated into `$HOME`, and the one privileged write stays the owner's

Status: accepted (2027-01-02) · decided by the owner in `docs/SPEC.md` §1, §5 and §7 · recorded in T005. This ADR fixes the ownership rule ahead of the script; `scripts/install-session-entry.sh` lands in **T021**.

## Context

A Wayland session is only selectable if something the greeter scans contains an entry for it. cattinum needs that entry to point back at **this repo's** config and **this repo's** binary, which makes it the one artifact that has to be written outside the repository before the shell is otherwise installed.

The hazards are specific:

- The greeter is **chưa chốt / chờ owner** (SDDM, GDM, or something else), and the directory it lists entries from is a fact about the machine, not a constant to guess. A guessed path produces an entry nothing reads and a green row claiming otherwise.
- Some greeters only list entries from a system directory, which needs root.
- A hand-made entry the script later overwrites — or refuses to overwrite — is a silent conflict between two authors of one file.

## Decision

- The script **generates** the entry; it is not a copy helper. Its own previous output is upgraded, and a file it did not write is **refused without writing anything**.
- Every write goes inside `$HOME` and is recorded one source→destination pair per line in the manifest, so `--undo` is exact: it removes what the plan added and nothing else.
- **Dry-run is the default.** `install-session-entry.sh` and `--status` plan and report and change nothing; only `--apply` and `--undo` write, and both are **owner-run** (`docs/SPEC.md` §7's command table).
- **The agent never runs the script's write path, and the script never calls `sudo`.** If the greeter turns out to need a system directory, the script prints the exact `sudo` line for the owner to run themselves. That line is the one privileged write in this design and it stays a human action. A fake `sudo` placed on `PATH` must never be invoked — that fixture is how the rule proves itself.
- The launcher it writes hands off down to `start-hyprland -- --config <path>` pointing at the repo's `hypr/hyprland.lua`. That pass-through is **chưa đo**, so the handoff string is a thing to run once, not to assume.
- The daemon binary is resolved **by name**, with a closed candidate list: `core/target/release/cattinum-core` → `core/target/debug/cattinum-core` → stop and report. Falling back to a path is only for a failed name lookup, and the priority order itself is **chưa chốt / chờ owner**. `cattinum-core` is never installed onto `$PATH`.
- The probe **counts entries before trusting them**: a duplicated entry is a silent error, so "the file exists" is not evidence the session works. Greeter-side observation belongs to the `--live` probes; the gate row is judged in a fabricated `$HOME` (plan inert → apply byte-stable → `--undo` exact).

## Consequences

- The repo can be adopted and removed without root having ever been involved by the tooling. Whatever root action turns out to be necessary is visible as one printed command, and the audit trail for it is the owner's shell history rather than a repo task.
- Until the greeter is measured, the destination stays undecided on purpose, the same way `docs/SPEC.md` §7's plan table leaves `quickshell/` and `terminal/**` with no destination yet; T021 pins it with output, and an entry path written before that measurement would be an invented threshold in a different costume.
- Because a hand-made file is refused rather than merged, an owner who edits the entry by hand has to delete it and let the generator own it again. That is the same single-writer rule `hypr.sig` and the wallpaper candidate files already follow.
- The entry is generated content, so it changes when the binary location changes — one more reason the install is a plan that must stay byte-stable across runs and be reversible in one command.
