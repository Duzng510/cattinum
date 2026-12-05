# Feature matrix

Parity ledger against the upstream shell. Status vocabulary: `todo` / `doing` / `done`.

| Surface | Upstream path | Module | Stage | Status | Machine AC | Human AC |
|---|---|---|---|---|---|---|
| Workspace overview | - | `shell/WorkspaceOverview.qml`, `shell/lib/overview.mjs` | T001 | doing | 18 ca `shell/test/overview.test.mjs` qua `node --test` (67/67); `qmllint` sạch; `cargo test -p laws` (L10 thấy tên `overview`); `tools/nested-test.sh` 353 pass, gồm static guard cho `CATTINUM_NESTED_OVERVIEW`; capture nested thật exit 0 với năm frame `docs/evidence/S1-T001-workspace-overview-ov-*.png` — layer 3 khi mở, none sau cả hai lượt đóng, restored == closed và reopen == open từng byte, rebuild 1/2 khi desktop không đổi và 3 khi đổi | AC-01, AC-02, AC-03, AC-04, AC-05, AC-06, AC-07, AC-09, AC-11, AC-12 — mắt người xem frame; Escape và click ô bar chưa máy nào bấm thay, hotplug cần màn thật. Xem `docs/T001-workspace-overview.md` |
