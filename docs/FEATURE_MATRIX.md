# Feature matrix

Parity ledger against the upstream shell. Status vocabulary: `todo` / `doing` / `done`.

| Surface | Upstream path | Module | Stage | Status | Machine AC | Human AC |
|---|---|---|---|---|---|---|
| Workspace overview | - | `shell/WorkspaceOverview.qml`, `shell/lib/overview.mjs` | T001 | doing | 18 ca `shell/test/overview.test.mjs` qua `node --test`; `qmllint` sạch; `cargo test -p laws` (L10 thấy tên `overview`); `tools/nested-test.sh` 336 pass, gồm static guard cho `CATTINUM_NESTED_OVERVIEW` | AC-01, AC-02, AC-03, AC-04, AC-05, AC-06, AC-07, AC-09, AC-11, AC-12 — mắt người; capture nested thật bị chặn vì bus riêng thiếu `org.bluez` và portal, xem `docs/T001-workspace-overview.md` |
