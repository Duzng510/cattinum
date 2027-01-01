# 0004. Licence: All Rights Reserved

Status: accepted (2027-01-01) · decided by the owner · recorded in T002.

## Context

cattinum is a personal desktop shell: the config, the Rust daemon and the generated theme are the owner's own working environment, published so the design can be read and discussed rather than redistributed as someone else's rice. `docs/SPEC.md` §7 fixes the licence as **All Rights Reserved** — not MIT, not Apache-2.0.

The visual reference [ooNyxoo/umbriel-dots](https://github.com/ooNyxoo/umbriel-dots) is **GPL-3.0-derived**: its launcher and wallpaper picker are ports of `dhrruvsharma/shell`, and it carries community shaders plus the Audiowide / Titan One display fonts. An All Rights Reserved repository has no GPL branch to receive those terms, so a single copied file would put the repo under obligations its licence does not carry.

## Decision

- `LICENSE` opens with exactly `All Rights Reserved` and grants nothing; copying, modifying, redistributing or publishing any part needs prior written permission from the copyright holder (`Duzng510`).
- Nothing is taken from `umbriel-dots` or any other rice: no file, no shader, no animated wallpaper, no display font, no ported code, no `matugen`. Borrowing stops at layout rhythm, spacing and type proportions, re-expressed in Catppuccin Mocha.
- `README.md` keeps one credit line naming the reference and stating that nothing was copied.
- The gate row `licence` grades two facts: `LICENSE`'s first line equals `All Rights Reserved`, and the first word of the line under `## Licence` in `README.md` matches it.
- `LICENSE` landed with the T001 skeleton. This ADR records why the terms are what they are; it does not recreate the file.

## Consequences

- The repo cannot accept GPL-licensed code or assets. A contribution carrying them is rejected by the licence, not by review taste — and the ban covers future pulls, not only the current tree.
- The `licence` row is deliberately weak and is known to be weak: the word `all` matches almost any sentence, so the check proves both files talk about the same thing, not that the licence wording is right. Reading the licence stays a human job (`docs/SPEC.md` §7 says so on purpose).
- Keeping the repo public under All Rights Reserved means the source is readable but not free: no install instructions imply a grant, and `SECURITY.md` still opens the private reporting path.
- Anyone who wants a part of the shell has to ask the owner; there is no upstream grant to fall back on.
