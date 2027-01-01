# T004 — terminal trio generated from the theme source, Vietnamese font coverage

## Delivered

- `theme/catppuccin-mocha.toml` — gains `[terminal]` (`padding_x`, `padding_y`) and `[terminal.ansi]` (the 16 slots, each pointing at a palette entry). The header comment now names the terminal files the source owns. No colour decision for a terminal lives anywhere else.
- `core/src/theme.rs` — `ANSI_SLOTS` (the order a terminal numbers 0..15), a `Terminal` table with `deny_unknown_fields`, and four validation rules: the slot set must be exactly 16, a named slot cannot be missing or renamed, every slot must point at a declared palette entry, padding cannot be negative.
- `core/src/render.rs` — five more owned paths, so `theme render` now writes 10 files: `terminal/ghostty/config`, `terminal/ghostty/profiles/beauty.conf`, `terminal/ghostty/profiles/eco.conf`, `terminal/starship.toml`, `terminal/fastfetch/cattinum.jsonc`. The orphan scan in `stale()` widened from `hypr/config/profiles/*.lua` to `terminal/ghostty/profiles/*.conf` as well, so a hand-made third profile is drift too.
- `core/tests/render.rs` — 13 → 19 tests: slot order and one `palette =` line per slot, a profile conf carrying nothing but its own opacity, starship spelling out every semantic role and referencing nothing outside the role set, no generated terminal file carrying a hex the source does not declare, fastfetch binding its colours to roles, an unowned terminal profile file reported stale, plus four new schema mutations (bad slot target, dropped slot, renamed slot, negative padding).
- `tools/verify.sh` — the two `Rust · theme · host tools` rows owned by T004 measure instead of calling `check_unimplemented`, each with a `--break` fixture; `GENERATED_FILES` went 5 → 10 paths.
- `README.md`, `AGENTS.md` — the generated-file list and the layout line for `terminal/`; `docs/isolation-and-testing.md` — the three host-tool probes and the fontconfig read source.
- `docs/TASKS.md` — T003 rolled to `DONE` on the owner's instruction to carry the flip into this PR; T004 `TODO` → `DOING`.

## The fork spec §137 left open, settled by measurement

Spec §137 says the generator does not emit `terminal/` and offers two ways out, to be chosen by this task: **(a)** the trio joins `theme render`'s generated targets, or **(b)** the tools read `theme/catppuccin-mocha.toml` at run time through a gate-blessed indirection. **This PR takes (a).** Measured against the three tools on this host (`Ghostty 1.4.0-arch2`, `starship 1.28.1`, `fastfetch 2.74.0`), (b) has no place to attach:

- **starship** cannot read the theme. It takes one TOML file (`STARSHIP_CONFIG`), has no include mechanism, and its colours come either from inline hex or from a `[palettes.<name>]` block. It does ship `starship preset catppuccin-powerline` — measured, 182 `#rrggbb` literals in the emitted config, six palettes baked in, plus a powerline prompt format and Nerd Font icons. That is the opposite of "one colour source": a theme change would not reach it, and 182 inline hexes in a tracked file is what the spec's own gate forbids (§0 "đổi một màu = sửa một file"). This is a correction to an earlier assumption of mine recorded while scoping the task: the preset exists, it is simply not usable here.
- **fastfetch** has `-c/--config` and a preset search path (`--list-data-paths`: the user's data dir first, then `/usr/share/fastfetch/`), and `--list-presets` carries no catppuccin entry. A run-time indirection would mean installing a generated file into the live `$XDG_CONFIG_HOME/fastfetch/` — a write outside the repo into the rice currently in use, which §Isolation forbids until the destination question is settled.
- **ghostty** reads `$XDG_CONFIG_HOME/ghostty/config` and layers extra files through the `config-file` key (documented in `+show-config --default --docs`: a nested `config-file` is loaded after the file that names it). Nothing in it can resolve a palette reference; either the repo owns a config file with the hexes written out, or the palette lives in the user's own ghostty config, outside this repo.

So the only route that keeps one source is: the renderer emits the trio, and drift is caught by `theme check` (exit `4`) plus `generated-in-sync`. The consequence the owner should note is that this **extends the closed generated list** from spec §137's five files to ten, and the same list now appears in `README.md`, `AGENTS.md`, `core/tests/render.rs` and the gate's `GENERATED_FILES`.

**Still not decided here:** the spec table that lists `terminal/ghostty/ · terminal/starship.toml · terminal/fastfetch/` with destination "—" (`chưa chốt / chờ owner`) stays open. This task generates repo-side files; where they are installed and by what mechanism is `bootstrap.sh`'s plan (T012), and launching ghostty with the profile layer is `scripts/terminal.sh` (T014). Measured and handed to T014: `ghostty +validate-config --config-file=<base> --config-file=<profile>` reads **both** files and the later one wins, which is the shape a launch command needs.

## Gate slice registered at T004

| Row | What it actually measures |
| --- | --- |
| `terminal trio` | every generated terminal file exists and is non-empty; `ghostty +validate-config` on the base config and both profile confs; `starship module directory` with `STARSHIP_CONFIG` aimed at the repo file; `fastfetch --config <repo file>` runs, **and** each module the config declares is present in `fastfetch --list-modules` |
| `fonts-vietnamese` | the two families named in `[font]` of the theme source: each must be known to fontconfig, and `fc-list :lang=vi` must report a face of that family |

Both probes run through `env -i` with a fabricated `HOME` and all four `XDG_*` variables under `tools/out/`, so no `STARSHIP_CONFIG`, `FASTFETCH_CONFIG` or user config of any tool is inherited and the rice in daily use is never read.

The exit code is not the claim, and for these three tools that is the whole design:

- ghostty prints `…:29:total_nonsense_key: unknown field` and still **exits 0** → the row requires rc 0 **and** empty combined output.
- starship **exits 0 whatever the config holds** and writes its complaint to stderr → the row greps for `Unable to parse` and `Could not find color palette`. Dropping `[palettes.cattinum]` from a copy produced `WARN … Could not find color palette: cattinum` at rc 0.
- fastfetch **silently drops** a module name it does not know: rc 0, no warning, and the module's output line simply absent. Hence the `--list-modules` cross-check instead of trusting a successful run.

SKIP follows the spec's closed table (`ghostty validate / starship parse / fastfetch modules | từng tool tương ứng có trên PATH`, `fonts cover tiếng Việt | có fc-list và có family installed`). All three tools missing → `SKIP (no terminal host tool on PATH (ghostty, starship, fastfetch))`; some missing → `SKIP (measured ghostty fastfetch; not measured: starship absent from PATH)`; a missing font family → `SKIP (font family not installed: …)`, because installing a font is an owner-run system change. A rejection the tools do report is `FAIL`, never a skip.

## Yellow-light choices

- **The ANSI ramp is a theme table, not a renderer opinion.** `[terminal.ansi]` maps each slot to a palette entry; the greys ride the surface ramp (`black = surface1`, `white = subtext0`, `bright_black = surface2`) and the accent hues repeat in the bright row, so one palette edit reaches the terminal the way it reaches the bar. Emitted today: slots 0–15 = `#45475a #f38ba8 #a6e3a1 #f9e2af #89b4fa #cba6f7 #94e2d5 #a6adc8 #585b70 #f38ba8 #a6e3a1 #f9e2af #89b4fa #cba6f7 #94e2d5 #bac2de`.
- **Padding sits with the terminal.** `padding_x`/`padding_y` are `[terminal]` keys, not `[appearance]`, because only a ghostty window uses them; `theme::Terminal` has `deny_unknown_fields` so a stray key is refused rather than ignored.
- **starship reads roles, never hex.** `[palettes.cattinum]` is `[semantic]` spelled out by the generator and every style in the prompt is `fg:cattinum.<role>`; the test asserts no reference exists outside the role set, so a new prompt segment cannot invent a colour.
- **ASCII markers in the prompt** (`symbol = "git"`, `[>]` for the character). A private-use Nerd Font glyph cannot be verified headlessly: `fc-list ":family=Iosevka Nerd Font:charset=e0a0"` returns **zero** faces even though the font ships that glyph, so the query cannot distinguish covered from uncovered and asserting on it would be an invented threshold. Basic Latin coverage is assertable, so the prompt uses it.
- **The profile confs carry exactly one setting each** (`background-opacity`), which is the whole beauty/eco difference a terminal can show; blur and shadow already live in the Hyprland profile modules. A test pins that nothing else creeps in.
- **ghostty's validator is partial, so the bounds stay in the schema.** Measured: `background-opacity = 2.5` and `font-size = -3` both pass `+validate-config` with rc 0 and no output. The Rust theme validator refuses an opacity outside 0.0–1.0 and a non-positive size, and the file on disk is byte-checked against it, so an out-of-range value cannot reach a generated config through the source.
- **The git symbol lost its colon.** Writing the marker as `git:` inside a Rust string literal puts a quote escape straight after the colon, which is the letter–colon–backslash shape the machine-path scanner's drive-letter arm matches. Rather than exclude a source file or narrow a scanner (a governance change), the emitted marker is `symbol = "git"`. The generated file never matched — only the escaped literal in the emitter did.

## Evidence

Normal run with everything from this PR staged:

```
PASS | Hygiene | tooling-audit | 12 required binaries present
PASS | Hygiene | no-machine-paths | 28 tracked files scanned (excluded: docs/SPEC.md docs/HOUSE_RULES.md tools/verify.sh)
…
PASS | Rust · theme · host tools | cargo-fmt | rustfmt clean over core
PASS | Rust · theme · host tools | cargo-clippy | clippy --all-targets -D warnings clean over core
PASS | Rust · theme · host tools | cargo-test | cargo test: 4 target(s), 19 passed, 0 failed
PASS | Rust · theme · host tools | render byte-stable | 10 generated files written twice, byte-identical
PASS | Rust · theme · host tools | generated-in-sync | generated tree under . matches the theme source
PASS | Rust · theme · host tools | theme check | theme check exits 0 in sync, 4 on drift (edited, deleted, unowned profile), 1 on a broken source
PASS | Rust · theme · host tools | hyprland-verify-config | hyprland --verify-config prints config ok for beauty and eco in an isolated XDG_RUNTIME_DIR
PASS | Rust · theme · host tools | terminal trio | ghostty validates the base config and both profiles, starship parses its config, fastfetch runs and knows every declared module
PASS | Rust · theme · host tools | fonts-vietnamese | fontconfig reports Vietnamese coverage for Noto Sans Iosevka Nerd Font
…
GATE: PASS (19 pass, 13 skip)
```

Exit `0`, twice in a row on the same tree, so the verdict does not depend on what a previous run left behind.

Red-first, one planted fault per measured tool in the same fixture (each exit `1`, tracked files untouched):

```
FAIL | Rust · theme · host tools | terminal trio | ghostty rejected terminal/ghostty/config: tools/out/break/trio-tree/terminal/ghostty/config:29:total_nonsense_key: unknown field ; starship refused terminal/starship.toml: [WARN] - (starship::config): Could not find color palette: cattinum ; fastfetch has no module "disk_nonexistent" that terminal/fastfetch/cattinum.jsonc declares
FAIL | Rust · theme · host tools | fonts-vietnamese | planted family without Vietnamese coverage: Bitstream Vera Sans ; font family installed without Vietnamese coverage: Bitstream Vera Sans
```

The font fixture does not name a font: it asks fontconfig for the installed families, subtracts the ones `:lang=vi` answers for, and plants the first remainder, so the fault is a real host fact instead of a hard-coded guess. On a host where nothing lacks Vietnamese coverage — or where `fc-list` is absent — the fixture says so and exits non-zero rather than reporting a green break.

`break_clone_crate` had to learn about `terminal/`: the cargo fixtures run the real crate's tests inside a throwaway copy, and a copy without the generated terminal tree makes `the_repo_tree_is_in_sync_with_its_theme_source` fail on its own, so the planted fault would no longer be the only failure. Measured after the change: the clone with `theme hypr quickshell terminal` copied reports 19 passed, 0 failed.

That fixture earned its keep on the first run. The initial fastfetch plant renamed `kernel` to `kernel_nonexistent` and the row stayed silent about it: the extractor's `\([a-z]*\)` stopped at the underscore, re-checked the valid module `disk`/`kernel` and passed. The pattern is now `\([^"]*\)` and the fixture plants one fault per tool, so a sub-assertion that has gone blind shows up as a **missing line** in the detail instead of hiding behind the other two.

The SKIP branches were proven by running the whole gate through a stub `PATH` holding every executable except `ghostty`, `starship`, `fastfetch` and `fc-list`:

```
SKIP (no terminal host tool on PATH (ghostty, starship, fastfetch)) | Rust · theme · host tools | terminal trio
SKIP (fc-list is not on PATH) | Rust · theme · host tools | fonts-vietnamese
GATE: PASS (17 pass, 15 skip)
```

`hyprland-verify-config` stayed `PASS` in that run, which is the point of the closed list: hiding the terminal tools must not turn a `PASS` row into a claim it did not measure.

One gate bug surfaced while writing these rows and is fixed here: `render byte-stable` reported `theme source is not valid toml` on a run where the theme parses fine in the repo. The seed helper trusted a `tools/out/render-a/theme/…` copy left by an earlier run, so the row's verdict depended on scratch state. `check_render_byte_stable` now clears both sandboxes before measuring, and the seed helper's comment states why a caller may pre-plant a source (the break fixture mutates one on purpose). The `--break "render byte-stable"` proof was re-run after that change and still prints `FAIL`.

After all of the above gate edits, the whole `--break` set was re-run — all 20 rows the gate accepts a fixture for, hygiene and cargo included. Each printed `FAIL` for its own row with `GATE: FAIL` and exit `1`; the sweep log lived in `tools/out/` scratch and is not tracked.

Measured outside the gate, in `tools/out` sandboxes only (the shape the row encodes):

```
ghostty +validate-config config                 rc=0  silent
ghostty +validate-config beauty.conf / eco.conf rc=0  silent
ghostty +validate-config + unknown key          rc=0  prints "unknown field"   <- exit code lies
ghostty +validate-config + palette = 99=#zzzzzz rc=1  prints "invalid value"
ghostty +validate-config + opacity 2.5 / size -3 rc=0 silent                    <- validator is partial
ghostty +validate-config base + profile layer    rc=0, bogus key in the layer reported
starship module directory (repo config)          rc=0  stderr empty
starship module directory (broken TOML)          rc=0  stderr "Unable to parse the config file"
starship module directory (no [palettes.cattinum]) rc=0 stderr "Could not find color palette: cattinum"
fastfetch --config terminal/fastfetch/cattinum.jsonc rc=0 992B on stdout
fastfetch --config with "kernel" renamed         rc=0  kernel line missing, no warning
fastfetch --list-modules                         78 lines, one numbered row per module
fc-list ":family=Noto Sans" / ":family=Iosevka Nerd Font"  72 / 54 faces
fc-list ":lang=vi:family=…" same two families    72 / 54 faces
```

The look of the trio — opacity, prompt spacing, the swatch row — is **Manual AC**. Nothing here scores it; opening a terminal on this config is the owner's call.

## For the owner

- The direction chosen above extends spec §137's generated list to ten files. If you want (b) instead, the terminal trio and both gate rows come back out; the colour source does not change.
- `docs/SPEC.md` is your verbatim copy and is not edited here, so §137's "chưa chốt" line and the destination table's terminal row still read as open in the spec even though this PR acts on them. The reworded clauses travel to your spec source separately.
- Carried from T003 and still open: MSRV `1.85` is declared, never compiled against; a cargo cache step in `gate.yml`; `--locked` on the cargo rows.

## Rollback

Reverting this PR's merge commit removes `terminal/` from the repo, the `[terminal]`/`[terminal.ansi]` tables, the five owned paths, the six tests, the two gate rows and their fixtures; those rows return to `SKIP (T004 chưa DONE)` and the gate reads `GATE: PASS (17 pass, 15 skip)`. Two caveats: the registry flip of T003 rides in this commit, so a revert reopens a row whose PR is merged — restore that cell to `DONE` in the revert or land the flip separately; and `theme/catppuccin-mocha.toml` must be regenerated-free afterwards, i.e. revert it together with the tree or `generated-in-sync` will report the hypr/QML files stale against a source that still declares `[terminal]`. Nothing outside the repo is written: the probes create and delete trees under `tools/out/` only.
