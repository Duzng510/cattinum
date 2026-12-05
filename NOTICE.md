# NOTICE — derivation and attribution

Cattinum is a derivative work of **serpantinum**.

- Upstream: https://github.com/ilyamiro/serpantinum
- Upstream version referenced: `2.5.4`
- Upstream commit at time of fork: `30d1bcf734de147391a7e1d7a1d2bd492c8f4833`
- Upstream copyright: Copyright (C) 2026 Illia Miroshnichenko
- Upstream license: GNU Affero General Public License version 3, or
  (at your option) any later version (AGPL-3.0-or-later)

Cattinum is licensed under AGPL-3.0-or-later and carries the same copyleft,
including the network-service clause of the Affero GPL.

This project re-implements the serpantinum user interface in AGS 3
(GJS + TypeScript + libastal) instead of QuickShell/QML. The upstream services
`serpantinum-core` (Rust), `serpantinum-gamma` (Rust) and `serpantinum-audio`
(C++) are **behavioural references only**: no code, and no asset (font, logo,
sound, shader, theme, translation) is taken from them.

Files that do port upstream code carry an extra provenance line in their header:

    Derived from serpantinum: <upstream path> @ <40-hex>

Cattinum does not redistribute any serpantinum asset. See
`docs/ASSET_SOURCES.md` for the license of every file this repository ships.
