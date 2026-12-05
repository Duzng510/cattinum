#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Duzng510
#
# The single gate (AGENTS). Headless by design: every layer here can run in CI or
# in a terminal without ever painting a window. A missing prerequisite is a FAIL
# with the tool named, never a silent skip — a gate that quietly skips is a gate
# that says GREEN about nothing.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
M=(--manifest-path "$REPO/crates/Cargo.toml")
fail=0
missing=()

step() { printf '\n== %s\n' "$*"; }

need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        missing+=("$1")
    fi
}

step "prerequisites"
for tool in cargo git sha256sum node qs qmllint qmake6 gjs Hyprland; do need "$tool"; done
if [ ${#missing[@]} -gt 0 ]; then
    for tool in "${missing[@]}"; do printf 'MISSING %s\n' "$tool"; done
    echo "verify: RED — install the tools above (or run this where they exist), then retry"
    exit 1
fi

step "tier 1 — repository laws"
cargo test -p laws "${M[@]}" || fail=1

step "tier 2 — rust (fmt, clippy, tests)"
cargo fmt "${M[@]}" --all --check || fail=1
cargo clippy "${M[@]}" --all-targets -- -D warnings || fail=1
cargo test "${M[@]}" || fail=1

step "tier 3 — shell headless (QML lint + tests)"
# qmllint needs the installed QML modules on its import path to resolve
# `import Quickshell`. The path comes from the Qt installation itself, not a
# hardcoded distro location.
QML_IMPORT="$(qmake6 -query QT_INSTALL_QML 2>/dev/null)"
if [ -z "$QML_IMPORT" ] || [ ! -d "$QML_IMPORT/Quickshell" ]; then
    echo "MISSING Quickshell QML module — qmllint cannot resolve it (looked in '${QML_IMPORT:-?}')"
    fail=1
else
    lint="$(qmllint -I "$QML_IMPORT" "$REPO"/shell/*.qml 2>&1)"
    if [ -n "$lint" ]; then
        printf '%s\n' "$lint"
        echo "verify: qmllint is not clean over shell/"
        fail=1
    else
        echo "qmllint: clean over shell/*.qml ($(ls "$REPO"/shell/*.qml | wc -l) files)"
    fi
fi
(cd "$REPO" && node --test shell/test/) || fail=1

step "tier 4 — Hyprland config"
Hyprland --verify-config -c "$REPO/hypr/hyprland.conf" || fail=1
Hyprland --verify-config -c "$REPO/hypr/hyprland-nested.conf" || fail=1

step "tier 5 — the capture harness, offline"
# The geometry and JSON decisions tools/nested.sh makes about a real click are
# checked here against recorded transcripts, so the window half of the loop is
# not the only place they can be found wrong.
bash "$REPO/tools/nested-test.sh" || fail=1

step "tier 6 — runtime orchestration, offline"
# bin/cattinum start|status|stop against a temporary runtime dir and fake
# cattinum-core/qs executables: idempotency, stale-pidfile detection, cooperative
# vs fallback shutdown, and process ownership, with no desktop session touched.
# Same offline-shell pattern as nested-test.sh above.
bash "$REPO/tools/cattinum-test.sh" || fail=1

step "verdict"
if [ "$fail" -eq 0 ]; then
    echo "verify: GREEN"
else
    echo "verify: RED — see the failing tier above"
    exit 1
fi
