# T001 — Workspace overview foundation

Branch `feat/t001-workspace-overview`, commit `b28194f`, PR #1. Spec: TASK 1 (Workspace Overview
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
| Harness | `tools/nested.sh`, `tools/nested-test.sh` | chế độ `CATTINUM_NESTED_OVERVIEW` + static guard cho chế độ đó |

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

## Kiểm chứng

| Bước | Lệnh | Kết quả |
|---|---|---|
| UI headless | `node --test shell/test/` | 67 pass, 0 fail (18 ca thuộc `overview.test.mjs`) |
| QML lint | `qmllint -I $(qmake6 -query QT_INSTALL_QML) shell/*.qml` | rc 0, 0 byte cảnh báo |
| Luật repo | `cargo test --manifest-path crates/Cargo.toml -p laws` | pass (L10 thấy `overview` vì đã stage `shell/WorkspaceOverview.qml`) |
| Harness offline | `./tools/nested-test.sh` | 336 passed, 0 failed |
| Cú pháp script | `bash -n tools/nested.sh` | sạch |
| Rust tier | chưa chạy lại | diff của task không có file `.rs` nào |
| Capture nested thật | `CATTINUM_ALLOW_WINDOW=1 CATTINUM_NESTED_OVERVIEW=1 tools/nested.sh S1-T001-workspace-overview` | **KHÔNG chạy được — xem mục dưới** |

### Capture nested bị chặn (đo, không suy đoán)

Cả hai lần chạy — có và không có `CATTINUM_NESTED_OVERVIEW` — đều dừng ở cổng lỗi của cảnh nền,
trước khi khối mode của tôi kịp chạy:

```
the UI logged 2 error line(s) of its own; library noise is counted separately:
  WARN quickshell.dbus.objectmanager: Failed to create DBusObjectManagerInterface for "org.bluez" "/" : QDBusError("", "")
  WARN qt.qpa.services: Failed to register with host portal QDBusError("org.freedesktop.DBus.Error.ServiceUnknown", "The name org.freedesktop.portal.Desktop was not provided by any .service files")
```

`OUR_PATTERN='error|exception|critical'` bắt cả hai dòng vì chúng chứa chữ *error* trong
`QDBusError`, còn `LIB_PATTERN` chỉ lọc các domain GLib (`Json|GLib|Gdk|Gio|Ayatana|Wp`). Nguyên
nhân là môi trường của bus riêng mà harness khởi động: không có `org.bluez` (`import
Quickshell.Bluetooth` ở `shell/QuickActions.qml:11`, tồn tại nguyên vẹn ở HEAD và task này không
động vào file đó) và không có `xdg-desktop-portal`. Bằng chứng attribution: chạy nền không bật mode
của tôi cho ra đúng hai dòng đó, và `git diff --cached` của task không có dòng nào chứa
`portal`/`bluez`. Vì vậy frame bằng chứng cho Overview chưa tồn tại; muốn có phải quyết định chuyện
phân loại lại hai log category kia — điều chỉnh luật thì chủ repo duyệt, tôi không tự nới cổng.

## Human AC còn treo

- AC-01: nhìn thấy ô `▦` trên bar và click mở được (máy này chưa chụp được frame).
- AC-07: Escape đóng sheet; sheet đang giữ `WlrKeyboardFocus.Exclusive` nên chỉ người thật bấm mới tin được.
- AC-02/AC-03/AC-04/AC-05/AC-06/AC-09: hình ảnh card active/rỗng/focused, không tràn, scrim — cần mắt người.
- AC-11: hotplug monitor không để lại surface mồ côi — cần cắm/rút màn thật.
- AC-12: panel khác (syspanel, clipboard…) vẫn mở/đóng đúng như trước.

## Hạn chế đã biết

- Card không có thumbnail; đó là yêu cầu của spec ("do not fabricate screenshots").
- Không có action nào trên card: focus/close/drag/move thuộc task sau.
- Không có điều hướng bàn phím ngoài Escape.
- Số liệu rebuild chỉ có trong log UI; chưa có máy đo RSS cho riêng surface này.

## Task kế tiếp gợi ý

Làm cho chế độ nested chạy được khi bus thiếu `org.bluez`/portal (hoặc cho phép harness chụp khi
cảnh nền đỏ vì noise của toolkit), rồi mới tới action trên card: bấm card là focus workspace, bấm
chip là focus window — cả hai đi qua `shell/lib/dispatch.mjs` như mọi action khác.
