# T005 — architecture map, Vietnamese keybinding reference, ADR 0001–0003 + 0006

## Delivered

- `docs/architecture.md` — the process model (Hyprland / daemon / shell / scripts and what each is forbidden to do), the tree with on-disk and planned files separated, the closed generated-vs-hand-written table, the state-file writer map, the terminal-trio direction, the daemon shutdown order, the module split with the crate-name safeguard, the install table, and the aesthetic boundary. Every section cites the `docs/SPEC.md` § it comes from.
- `docs/adr/0001-desktop-shell-foundation.md` — four processes, `std`-only daemon, zero polling as the rule that keeps the split honest; rejects the two single-process shapes and says what the split forces later (IPC before widgets).
- `docs/adr/0002-hyprland-lua-config.md` — the Lua tree, no `.conf` in `hypr/`, authorship-by-file as the reason the split exists, and what is measured about `--verify-config`.
- `docs/adr/0003-dbus-reads-live-in-the-shell.md` — desktop-bus reads live in the shell, `/proc` telemetry in the daemon, notifications yield to an existing name, and **`core/src/sources.rs` gets its definition now**: daemon-side fd-bound sources only, no D-Bus, file absent until a row puts a real source in it.
- `docs/adr/0006-session-entry-generated-one-privileged-write.md` — generated entry, `$HOME`-only writes, dry-run default, refused foreign content, closed binary-resolution list, and the `sudo` line printed for the owner as the one privileged write.
- `docs/keybinds.md` — Vietnamese user reference for the whole `docs/SPEC.md` §0 binding set.
- `README.md` — the docs pointer line and one clause in Status saying no key is bound on disk yet.
- `docs/TASKS.md` — T004 rolled to `DONE` on the owner's instruction to carry the flip into this PR; T005 `TODO` → `DOING`.

## The trap this row is judged on

`docs/SPEC.md` §6 line for T005: *"docs chép lại spec thì mỗi đoạn phải cite § nguồn; ADR viết sau quyết định chỉ là biên bản"*. So two rules were applied while writing:

- **Every paragraph carries its `§`.** `docs/architecture.md` cites §0/§2/§3/§5/§7/§8 where a claim comes from the spec, and `docs/adr/*` and the task docs where a claim comes from a measurement or another row.
- **An ADR has to contain something the decision does not.** Each of the four names the alternative that was rejected and the obligation it creates, rather than restating the outcome: 0001 lists the two single-process shapes and why each fails (config cannot hold a bar; a polling UI process pays the iGPU; a bus-proxy daemon needs a crate the manifest forbids); 0002 explains why a mixed authorship file is ungradeable; 0003 exists to stop "the daemon owns all facts" from being re-litigated at T008, and it pays for that by pinning `sources.rs` before the file exists; 0006 is written as a constraint on a script that does not exist yet, with the greeter deliberately unpinned.

## Measured while writing

Host facts re-read for this row rather than copied: `rustc 1.101.0` / `cargo 1.101.0`, `Hyprland 0.57.2`, `Quickshell 0.3.2 (distributed by Arch Linux)`, `Ghostty 1.4.0-arch2`, `starship 1.28.1`, `fastfetch 2.74.0`.

`hyprland --verify-config --config <entry>` in a sandbox under `tools/out/` (isolated `XDG_STATE_HOME`/`XDG_RUNTIME_DIR`), for ADR 0002's wording:

```
clean tree            rc=0, last line "config ok"
planted unknown key   rc=1, "…hypr/config/appearance.lua:27: unknown config key 'total_nonsense_key'"
both runs             stderr also carries "Couldn't bind the Hyprland Socket 2. (3)"
```

That last line is why the row asserts the literal `config ok` and not "stderr is empty": the verifier prints an unrelated socket error even when the config is fine, and a stricter assertion would have reddened a green tree.

## Open in the spec, left open here

- `docs/SPEC.md` §0's key row lists `F`/`SHIFT+F`/`P` and `J`/`G` against **four** actions (float⇄tile, pseudo, dwindle split, window group) — three keys for four jobs. `docs/keybinds.md` carries that group with the assignment marked as fixed in `hypr/config/keybinds.lua` (T015) instead of inventing one.
- No screen locker appears anywhere in the pinned tool list (§1 step 5, §2), so `SUPER+CTRL+Delete → L` is written as "cách khoá: chưa chốt".
- The flat colour behind `SUPER+SHIFT+W`, the terminal destinations, gesture support: still `chưa chốt` / `chưa đo`, verbatim.
- QuickShell's member set is untouched. ADR 0003 records that listing installed type info is a new external read source, so T008 must add its row to `docs/isolation-and-testing.md` in the same PR that first reads it.

## Yellow-light choices

- **architecture.md does not restate the gate contract.** Exit codes, law index and the closed SKIP list stay in `README.md` and §5; the last section of the doc says so and points there, because two copies of a contract are two sources of truth.
- **The known profile-route gap** (§3: keys call the script, the intended shape is `set_profile` over the bus) lands where the spec says it must — one line in `docs/architecture.md`, to be recorded in the T009 task doc when that row opens — and not in `AGENTS.md`.
- **`docs/keybinds.md` leads with "nothing is bound yet".** A reference that reads as current behaviour would be the most user-visible lie available to this row.
- **README and AGENTS got one line each, not a rewrite.** They already describe the tree; only the new doc pointers were missing.

## Evidence

Red before green, from the registry flip commit alone (T005 `DOING`, before any doc existed):

```
FAIL | Hygiene | docs map | missing due docs: docs/architecture.md (T005) docs/keybinds.md (T005) docs/adr/0001-* (T005) docs/adr/0002-* (T005) docs/adr/0003-* (T005) docs/adr/0006-* (T005)
GATE: FAIL (1 check(s) failed, 19 pass, 12 skip)   exit 1
```

The row named exactly the six T005 artifacts and left `ipc-protocol.md`, `benchmarks.md` and `0005-*` deferred, which is the skip direction still working after the flip.

After the docs landed, `bash tools/verify.sh` twice on the committed tree, second run byte-equal to the first:

```
PASS | Hygiene | no-machine-paths | 40 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
PASS | Hygiene | docs map | docs map ok: 7 present, 3 deferred to later rows
…
GATE: PASS (20 pass, 12 skip)
```

Exit `0`. `docs map` is the only row that changed state, and the three security scanners went from 34 to 40 files because the new docs are now in the index — they scan the index, not the worktree, so the first green run of this row did not yet cover its own files.

`--break` proof for the row (`tools/out/break/docs-map-sandbox`, an empty tree with every owning row treated as done):

```
FAIL | Hygiene | docs map | missing due docs: docs/architecture.md (T005) docs/keybinds.md (T005) docs/ipc-protocol.md (T006) docs/benchmarks.md (T016) docs/adr/0001-* (T005) … docs/adr/0006-* (T005)
GATE: FAIL (1 check(s) failed, 19 pass, 12 skip)   exit 1
```

What the gate does **not** check here, stated rather than implied: the `docs map` row grades existence and the registry status, not content, and no row grades the English/Vietnamese split. That the claims in these seven files are correct, and that `docs/keybinds.md` is Vietnamese while everything else is English, is review (L08 · L09, `docs/SPEC.md` §5: prose and markdown get no red probe under vibe).

## For the owner

- Merge this row and flip T005 → `DONE`: M2 ("đổi một màu = sửa một file, regenerate") is met on disk already, and this PR is the part that makes it readable.
- Two decisions that are cheap now and expensive at T015: which key takes float⇄tile versus pseudo versus dwindle split versus grouping, and what `L` runs to lock the screen.
- Carried from T003/T004 and still open: MSRV `1.85` is declared but never compiled against, `toml = "0.8"` sits a major below the registry, a cargo cache step and `--locked` in `gate.yml`.
- `docs/SPEC.md` is your verbatim copy, so §3's terminal fork and the §0 key table still read as open in the spec even though this PR documents the direction the repo took. The reworded clauses travel to your spec source separately.

## Rollback

Reverting this PR's merge commit removes eight files' worth of content: `docs/architecture.md`, `docs/keybinds.md`, the four ADRs, this task doc, and the two README lines. `docs map` then reads `FAIL | … missing due docs: … (T005)` while the row stays `DOING`, or `SKIP (T005 chưa DONE)` if the registry cell is rolled back with it; nothing else moves, because no gate row reads doc content. Nothing outside the repo is touched — the `--verify-config` and break fixtures ran only under `tools/out/`, and the T004 → `DONE` flip rides in the first commit of this branch, so a revert reopens a row whose PR is merged and that cell has to be restored by hand or landed separately.
