# 0002. Hyprland configuration is a Lua tree, not one hand-written .conf

Status: accepted (2027-01-02) · decided by the owner in `docs/SPEC.md` §2 and §3 · recorded in T005.

## Context

Hyprland 0.57.2 (measured on this host) takes its configuration as **Lua**, and cattinum's tree is a generated one: `theme render` writes `hypr/config/appearance.lua`, `hypr/config/animations.lua` and one module per profile. The compositor therefore has to be handed a tree whose parts have different authors.

Two constraints make the shape of that tree a decision rather than a detail:

- The gate splits files by **authorship, not by directory** (`docs/SPEC.md` §3): generated files are regenerated, never hand-edited, and `generated-in-sync` grades exactly that list. A file containing both hand-written and generated content cannot be judged by either rule.
- The active profile has to be able to change **during a session** without a re-login, which means the entry config must decide what to load at start and be reloadable, not be a flat list of literals.

## Decision

- `hypr/hyprland.lua` is the entry point, hand-written, and stays small: resolve `$XDG_STATE_HOME/cattinum/profile`, accept only `beauty` or `eco`, fall back to `beauty`, then `require` `config.appearance`, `config.animations` and `config.profiles.<name>`.
- Everything under `hypr/config/` that the renderer owns is generated. The two hand-written exceptions are `hypr/config/keybinds.lua` and `hypr/config/variables.lua`, which land in **T015** and do not exist yet; until then no binding in `docs/keybinds.md` is live on a running session.
- **No `.conf` file appears in `hypr/`.** The scanner and the `hyprland-verify-config` row are written against `.lua` paths, and a second config dialect in the tree would be a second source of truth about which file the compositor actually reads.
- Profile switching is `theme render` writing the profile modules plus `hyprland --verify-config --config <entry>` measuring them. Measured on this host: a clean tree exits `0` and ends with the literal line `config ok`, while a planted unknown key exits `1` and prints `…appearance.lua:27: unknown config key 'total_nonsense_key'` instead. The row requires **both** signals — exit `0` **and** the literal line — so a run that stops printing it cannot pass silently.
- A profile module carries only `animations`, `decoration.blur`, `decoration.shadow` and the two opacities — the difference a compositor can show between the two modes. Everything else is shared, so the two profiles cannot drift apart key by key.

## Consequences

- Generated Lua is **not** a template to edit. A change to a colour, an animation curve or a profile value goes into `theme/catppuccin-mocha.toml` and is regenerated; `theme check` exits `4` on drift, and a hand-made third profile (`config/profiles/lunar.lua`) is drift too, because the profile list is owned by the source.
- The unreadable-state-file case is designed for: `hypr/hyprland.lua` ignores anything that is not exactly `beauty` or `eco`, so a half-written state file leaves the session with the shipping profile rather than no profile.
- Adoption is all-or-nothing per directory: `require` resolves relative to the config root, so `bootstrap.sh --apply` links `hypr/` into `$XDG_CONFIG_HOME/hypr` as a unit. Symlinked folders do not merge, which is why the plan table in `docs/isolation-and-testing.md` carries `hypr/` as one row.
- A config error costs a session, not a warning, which is why the `hyprland-verify-config` row runs both profiles on every gate pass, in an isolated `XDG_STATE_HOME`/`XDG_RUNTIME_DIR` that never touches the running instance.
- `start-hyprland -- --config <path>` is still **chưa đo** (`docs/SPEC.md` §8): `start-hyprland` is a binary and its argument pass-through has not been run. Until it is measured, verifying a tree uses `hyprland --verify-config` directly.
