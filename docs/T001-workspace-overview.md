# T001 — Workspace overview foundation

Branch `feat/t001-workspace-overview`, commits `b28194f` (feature) and `390cc9d` (lỗi layout đo từ
phiên nested + harness gọi được cửa ipc), PR #1. Spec: TASK 1 (Workspace Overview
Foundation) — một fullscreen overview của các workspace và cửa sổ của chúng, chỉ đọc từ state thật
của compositor.

## Phạm vi đã làm

| Phần | File | Nội dung |
|---|---|---|
| A — model thuần | `shell/lib/overview.mjs` | `overviewModel`, `overviewSignature`, `summaryText`; không import Qt/Quickshell/Hyprland, nhận snapshot record thường |
| B — surface | `shell/WorkspaceOverview.qml` | `PanelWindow` fullscreen riêng (không nài ép `PanelFrame`), scrim + grid card theo monitor |
| C — tích hợp shell | `shell/ShellState.qml`, `shell/shell.qml`, `shell/qmldir` | `overview` vào roster `panelNames`, surface đặt trên `ClickAway`, đăng ký trong `qmldir` |
| D — trigger | `shell/Bar.qml` | một ô `▦` riêng trong `rightRow`, gọi `ShellState.togglePanel("overview", bar.targetScreen)` |
| Luật suy luận | `shell/lib/bar.mjs`, `shell/lib/dock.mjs` | `isSpecialWorkspace` xuất khẩu (bar strip và overview cùng một nguồn thật), `appForClass` xuất khẩu để tái sử dụng khớp WM_CLASS → desktop entry |
| Test | `shell/test/overview.test.mjs` | 18 ca cho các quy tắc trình bày |
| Harness | `tools/nested.sh`, `tools/nested-test.sh` | chế độ `CATTINUM_NESTED_OVERVIEW` chụp năm frame qua cửa `qs ipc --pid`, cộng static guard cho chế độ đó |

## Quyết định thiết kế

- **Chỉ hiển thị workspace compositor báo**, không đặt sàn 1..4 như thanh strip. Bar vẽ ô trống để
  còn clicking, còn overview mà bịa workspace thì vi phạm ràng buộc "no fake workspace records".
- **Section theo monitor**, phần `Unassigned` đặt cuối: `monitorId` thiếu hoặc không khớp monitor nào
  → workspace đó không được đứng lẫn vào monitor khác. `numOr` phân biệt `null` với `0` vì
  `Number(null) === 0` và monitor 0 là monitor thật — đây là lỗi ca test đã bắt được.
- **Signature tự ghép, độ dài dựng trước từng field** (`"5:hello"`), không `JSON.stringify`: L11
  cấm so sánh bằng serialize, và tiêu đề cửa sổ chứa được mọi ký tự phân cách.
- **`rebuild` log duy nhất một dòng cho desktop không đổi** là cách duy nhất AC-10 đo được; timer
  poll 250 ms chỉ publish khi signature đổi.
- **Escape + click ra scrim** là hai đường đóng; card không là action (focus/close/drag ra ngoài TASK 1).
- **Số card cửa sổ mỗi card** cắt ở `VISIBLE_WINDOWS_MAX = 6` với `+N more`, model vẫn giữ đủ
  `windows` — cắt là chuyện trình bày, không phải chuyện dữ liệu.
- **Header là `Item` chứ không phải `Row`**: phiên nested thật in
  `QML Row at @WorkspaceOverview.qml[146:13]: Cannot specify left, right, horizontalCenter, fill or
  centerIn anchors for items inside Row. Row will not function.` — bản đầu đặt hint bên phải ngay
  trong `Row` nên hàng đó im lặng ngừng xếp ô mà không fatal. `nested.sh` giờ chặn mọi dòng
  `will not function` trong `ui.log`, và `nested-test.sh` ghim chính câu log thật đó làm mẫu.

## Kiểm chứng

| Bước | Lệnh | Kết quả |
|---|---|---|
| UI headless | `node --test shell/test/` | 67 pass, 0 fail (18 ca thuộc `overview.test.mjs`) |
| QML lint | `qmllint -I $(qmake6 -query QT_INSTALL_QML) -I shell shell/*.qml` | rc 0, 0 byte cảnh báo |
| Luật repo | `cargo test --manifest-path crates/Cargo.toml -p laws` | pass (L10 thấy `overview` vì `shell/WorkspaceOverview.qml` đã tracked; L1/L2/LA2 sạch) |
| Harness offline | `./tools/nested-test.sh` | 353 passed, 0 failed |
| Cú pháp script | `bash -n tools/nested.sh`, `bash -n tools/nested-test.sh` | sạch |
| Rust tier | `./bin/cattinum check` | **GREEN, exit 0** — sáu tier: laws pass, fmt/clippy/test ok, `qmllint` sạch trên 23 file, `node --test` 67 pass, `Hyprland --verify-config` ok, `nested-test.sh` 353 pass, `cattinum-test.sh` 22 pass. Gate đọc working tree nên nó cũng đang mang sweep chưa commit của chủ repo; diff của task này không có file `.rs` nào. |
| Capture nested thật | `CATTINUM_ALLOW_WINDOW=1 CATTINUM_NESTED_OVERVIEW=1 tools/nested.sh S1-T001-workspace-overview` | **exit 0**, năm frame vào `docs/evidence/` — xem mục dưới |

### Capture nested thật (đo, không suy đoán)

Run `pid 71061`, `commit 390cc9d-dirty`, `captured 2026-12-05T23:57:41+0700`, instance signature
`11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947_1796489839_163293125`, output `wayland-2`,
`CATTINUM_UI_TICK_MS=600000` (đồng hồ đóng băng để đóng/mở so sánh từng byte), bus thật
không đụng: sha trước và sau bằng nhau (`5fda0678f39a…`).

Bằng chứng đã publish: `S1-T001-workspace-overview-ov-{closed,open,restored,reopen,focus}.{png,txt}`.

| Điều measured | Số đo |
|---|---|
| Toggle qua ipc | `qs ipc --pid 71194 call cattinum togglePanel overview` — pid chính run này ghi ra |
| Hàng đợi panel | `cattinum panel: open overview` 0 → 2, `close overview` 0 → 2 (mở/đóng hai lượt) |
| Layer của compositor | closed: none; open: `3`; sau đóng: none; mở lại: `3`; sau focus dispatch: `3`; sau lượt đóng cuối: none |
| Frame khác nhau khi mở | `ov-open` ≠ `ov-closed` (assert), 82887 vs 95014 byte |
| Khôi phục sạch | `sha256(ov-restored) == sha256(ov-closed)` = `13b0a38b…` |
| Desktop không đổi, mở lại | `sha256(ov-reopen) == sha256(ov-open)` = `24e5bd10…` — grid publish lại đúng như cũ |
| Desktop đổi thật | `ov-focus` = `bb861e42…`, khác cả năm frame trước |
| Workspace trong frame | 2 (1 rỗng + active, 2 có cửa sổ thật) → 1 sau dispatch focus; workspace rỗng inactive bị compositor hủy |

| Rebuild, desktop không đổi | 1 cho lượt mở đầu, 2 cho lượt mở lại — poll 250 ms chạy suốt các lần settle 2.60 s mà chỉ publish một lần mỗi lượt mở (AC-10) |
| Rebuild, desktop đổi | 3 — grid vẽ lại thật |
| Dòng lỗi của UI | 0 |

`commit 390cc9d-dirty` là đúng: `-dirty` đến từ sweep chưa commit của chủ repo nằm trong cùng cây làm
việc, không phải từ harness — mọi dòng script liên quan tới cảnh overview đã ở `390cc9d`.

Chạy lại cảnh này trên cây sweep (sau commit `781a8d6`) thì đỏ ở `restored != closed`, trong khi
chính lệnh đó trên worktree sạch ở HEAD cho ra đúng các số trên (`restored==closed, reopen==open`,
exit 0). Hai cây chỉ khác nhau ở sweep chưa commit, nên vệt lạ sau khi đóng panel đến từ work đang dở
kia, không từ overview. Frame đã publish vẫn là của `390cc9d`.

Hai dòng log từng chặn cảnh nền giờ nằm trong `LIB_PATTERN` **theo đúng message**, không theo họ
`qt.` hay cả namespace:

```
WARN qt.qpa.services: Failed to register with host portal QDBusError(...)
WARN quickshell.dbus.objectmanager: Failed to create DBusObjectManagerInterface for "org.bluez" "/" ...
```

`nested-test.sh` giữ guard hai chiều: một mẫu cho mỗi message được miễn đúng một lần, và một manager
khác (`org.a11y.Bus`) vẫn phải bị đếm — nới theo prefix sẽ nuốt cả hai.

Phát hiện ăn theo, chưa sửa: `qs ipc --any-display call …` — cửa mà sweep của chủ repo dùng ở 52 chỗ
trong `tools/nested.sh` — không phân giải được config. Nó in
`Could not find "default" config directory or shell.qml in any valid config path.` và **vẫn exit 0**,
nên cảnh nào đi qua cửa đó đều đo trên một cánh cửa đóng. `nested_ipc` của cảnh overview địa chỉ theo
pid để không rơi vào bẫy này; phần còn lại là work đang dở của chủ repo nên tôi không đụng.

## Human AC còn treo

- AC-01: nhìn thấy ô `▦` trên bar — đã có frame overview thật, nhưng *click vào ô bar* thì chưa máy
  nào bấm thay được.
- AC-07: Escape đóng sheet; sheet đang giữ `WlrKeyboardFocus.Exclusive` nên chỉ người thật bấm mới tin được. Run nested không inject phím hay con trỏ.
- AC-02/AC-03/AC-04/AC-05/AC-06/AC-09: hình ảnh card active/rỗng/focused, không tràn, scrim — cần mắt người xem frame.
- AC-11: hotplug monitor không để lại surface mồ côi — cần cắm/rút màn thật.
- AC-12: panel khác (syspanel, clipboard…) vẫn mở/đóng đúng như trước.

## Hạn chế đã biết

- Card không có thumbnail; đó là yêu cầu của spec ("do not fabricate screenshots").
- Không có action nào trên card: focus/close/drag/move thuộc task sau.
- Không có điều hướng bàn phím ngoài Escape.
- Số liệu rebuild chỉ có trong log UI; chưa có máy đo RSS cho riêng surface này.

## Task kế tiếp gợi ý

- ~~Cửa `qs ipc --any-display`~~ đã sửa ở `781a8d6`: 52 chỗ trong `tools/nested.sh` đi qua
  `nested_ipc` / `nested_ipc_bound` (địa chỉ theo pid run này ghi) và sáu handler mà harness đọc câu
  trả lời khai báo `: string` — `qs ipc show` báo chúng là `: void` nên reply luôn rỗng. Đo lại live:
  panel, launcher, calendar và cảnh hidden (10 panel, mỗi panel một open + một close, surfaces về 0,
  0 dòng lỗi) in số thật.
- Ba cảnh đỏ vì cửa vừa mở là câu hỏi UI thật, không phải harness: `runner` có frame prefix == frame
  blocked (danh sách gợi ý không repaint khi input bị chặn), `quickactions` và `media` có
  `restored != closed` (panel để lại vệt sau khi đóng). Cả ba cần task đọc lại state của panel, không
  phải nới assert — harness đã tự nói "record as a Human-AC todo, do NOT publish a fake".
- Action trên card overview: bấm card là focus workspace, bấm chip là focus window — cả hai đi qua
  `shell/lib/dispatch.mjs` như mọi action khác.
