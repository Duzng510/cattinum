# T003 — Smart Dock v1: Focus-aware Windows & Workspace Context

Branch `feat/t003-smart-dock` (cắt từ `origin/main`, PR sẽ dẫn ở cuối). Spec: TASK 3 — nâng
`Dock` hiện có thành bộ ứng dụng/cửa sổ nhận biết ngữ cảnh: cửa sổ nào đang chạy, mỗi ứng dụng
bao nhiêu cửa sổ, chúng nằm ở workspace nào, cửa sổ nào được focus gần nhất, và hành vi
focus/close phải nhắm đúng một address còn sống. Đây là **enhancement của Dock đang có**, không
viết lại: giữ nguyên kiến trúc (một `PanelWindow` mỗi màn), ngôn ngữ thị giác và cửa dispatch
duy nhất (`shell/lib/dispatch.mjs`).

## Phạm vi đã làm

| Phần | File | Nội dung |
|---|---|---|
| A1 — hợp đồng pin | `shell/lib/dock.mjs` | `parsePinned()` trả **mảng id** (mọi dòng không rỗng, không comment, giữ thứ tự file) thay vì một chuỗi. `dockEntries` lặp đúng mảng, không còn đọc một desktop id như một dãy ký tự. |
| A2 — focus history | `shell/lib/dock.mjs`, `shell/Dock.qml` | `nextFocusOrder(prev, focused, live)` là MRU thuần theo address, cắt address chết, chặn tăng vô hạn; mỗi cell mang `current` = cửa sổ được focus gần nhất còn hợp lệ. `focusAddress()` trả `current`. |
| B — đa cửa sổ | `shell/lib/dock.mjs`, `shell/Dock.qml` | Mỗi cell có `windowCount`; QML vẽ huy hiệu đếm ở góc khi `windowCount > 1`, vẫn **một icon mỗi ứng dụng**. |
| C — workspace | `shell/lib/dock.mjs`, `shell/Dock.qml` | `windowList()` gắn `workspaceId` thật từ `t.workspace.id` (âm được với special workspace); cell có `workspaces` (unique, sorted) + `activeWorkspaceId`; QML vẽ một chấm mỗi workspace, chấm active tô accent. |
| D — tương tác | `shell/Dock.qml` | Trái = focus `current` (hoặc launch app pinned chưa chạy); giữa/phải = đóng đúng `current`. Không bịa expression, không nội suy address chưa validate. |
| Perf | `shell/lib/dock.mjs`, `shell/Dock.qml` | `dockSignature` phủ `current`, `windowCount`, `workspaces`, `activeWorkspaceId`; `seqOf` được cắt theo address đang sống. |
| Test | `shell/test/surfaces2.test.mjs` | 14 ca dock (tăng từ 4): pin model, focus history, workspace, ổn định signature, bản ghi lỗi/hệ quả dedup. |

## Quyết định thiết kế

- **Định dạng pin giữ nguyên, chỉ sửa parser.** File `dock` do `tools/dock.sh` ghi là *một id mỗi
  dòng* (`list` in đúng thứ tự dock vẽ). `Dock.qml` trước đây đưa chuỗi đơn từ `parsePinned()` vào
  `dockEntries()`, mà vòng `for (const pid of pinned)` lặp **chuỗi theo ký tự** → `"firefox"` thành
  `f,i,r,e,f,o,x`. Hợp đồng mới: parser và consumer đều nhìn một **danh sách id**. Không đổi định
  dạng, không migrate: file cũ của người dùng giữ nguyên và giờ hiển thị đúng tất cả pin (trước chỉ
  một, lại méo thành ô chữ cái).
- **Thứ tự pinned theo file, không theo bảng chữ cái.** `dock.sh` ghi "the order the dock paints
  them", còn code cũ sắp `a.key.localeCompare(b.key)`. Với một pin thì vô hại; với nhiều pin thì sai
  ý định. Cell pinned giờ giữ đúng thứ tự dòng trong file, cell running theo id khám phá nhỏ nhất.
- **Focus là dữ liệu, không phải Qt object.** Surface gấp từng chuyển đổi focus của
  `Hyprland.activeToplevel` thành MRU thường (`nextFocusOrder`) rồi đưa vào model thuần — cùng nguyên
  tắc `overview.mjs`: module pure không import Quickshell. Địa chỉ chết bị loại nên history chặn theo
  số cửa sổ đang mở và không bao giờ trỏ vào cửa sổ đã huỷ. Focus lại cửa sổ cũ đẩy nó lên đầu; focus
  đúng cửa sổ đang đứng đầu trả mảng **byte-identical** để poll không đập model.
- **Close nhắm `current`, không nhắm address cuối.** `window.close` là đóng *một* cửa sổ, và đóng cửa
  sổ nổi nhất của ứng dụng là hành vi hợp lý nhất. Address luôn lấy qua `focusAddress(entry)` vốn chỉ
  trả address còn sống, nên `Door.windowCloseRequest("")` trả `null` → không dispatch gì (đúng luật
  L1/L2 và ràng buộc "no unvalidated address interpolation").
- **Workspace là id compositor, âm được.** Không giả định id luôn dương: special workspace có id âm
  nên `-99` hiện là một chấm thật chứ không bị nhầm "thiếu metadata". `t.workspace` chưa có →
  `workspaceId: null` → cell không vẽ chấm nào, **không bịa workspace**.
- **Signature tự tính field, không `JSON.stringify`.** L11 cấm so sánh bằng serialize; `dockSignature`
  nay phủ mọi field được vẽ (`current`, `windowCount`, `workspaces`, `activeWorkspaceId`) nên tooltip
  đổi mà state vẽ không đổi thì vẫn không rebuild.

## Kiểm chứng

| Bước | Lệnh | Kết quả |
|---|---|---|
| UI headless | `node --test shell/test/` | **77 pass, 0 fail** (14 ca thuộc phần dock) |
| QML lint | `qmllint -I $(qmake6 -query QT_INSTALL_QML) shell/*.qml` | sạch, 23 file, 0 byte cảnh báo |
| Luật repo | `cargo test -p laws` | pass (L9/L10/L11 không đổi phạm vi: Dock giữ `visible:` khai báo, `dockSignature` field-wise, không spawn) |
| Rust tier | `cargo fmt --check`, `cargo clippy -D warnings`, `cargo test` | ok |
| Hyprland config | `Hyprland --verify-config` (main + nested) | `config ok` |
| Harness offline | `tools/nested-test.sh` | **355 passed, 0 failed** (kèm static guard của dock band + no-reflow + close-by-address) |
| Runtime offline | `tools/cattinum-test.sh` | **22 passed, 0 failed** |
| Gate | `./bin/cattinum check` | **GREEN, exit 0** — cả sáu tier |

### Capture nested thật — đang bị chặn bởi máy, không phải lỗi code

`CATTINUM_ALLOW_WINDOW=1 CATTINUM_NESTED_DOCK=1 tools/nested.sh S2-T003-dock` in
`dock mode: no single dock band while a window is open ('err none')`. Đã đối chứng: chạy **cùng**
cảnh đó trên cây gốc (`git stash` Dock.qml + dock.mjs về `origin/main`) cho ra **đúng cùng một lỗi**
`err none` — nên đây là hồi quy môi trường, không phải từ thay đổi của task này. `ui.log` của run ghi
nguyên văn nguyên nhân:

```
WARN: Quickshell was built against Qt 6.12.0 but the system has updated to Qt 6.12.1
      without rebuilding the package. This is likely to cause crashes, so the quickshell
      package must be rebuilt.
...
WARN: The Wayland connection broke. Did the Wayland compositor die?
```

Run này **0 dòng lỗi UI phía cattinum** (cảnh báo duy nhất liên quan Dock là FileView đọc file pin
không tồn tại — đúng vì `XDG_DATA_HOME` nested cô lập, rỗng). Vì frame không khác nhau được nên harness
không publish (đúng luật "a frame only counts as evidence when the two states differ byte-for-byte").
Không nới assertion nào để cho xanh; gate offline vẫn là máy kiểm tự động của hợp đồng Dock.

## Human AC còn treo (cần phiên desktop thật với quickshell đã rebuild)

- Badge số cửa sổ (`2`, `3`…) hiện đúng khi một ứng dụng có nhiều cửa sổ — mắt người xem.
- Chấm workspace: một chấm mỗi workspace, chấm active accent, ứng dụng trải nhiều workspace — cần thật.
- Left click một ứng dụng multi-window focus **đúng** cửa sổ focus gần nhất (không phải cửa sổ khám phá
  cuối) — cần thao tác chuột thật; focus history chỉ có signal thật trong session sống.
- Di cửa sổ sang workspace khác → chấm cập nhật; đóng cửa sổ → address chết bị loại khỏi history.
- Pin nhiều ứng dụng qua `cattinum dock pin <id>` → tất cả hiện theo thứ tự file (hợp đồng A1).
- Multi-monitor + hotplug: mỗi màn vẫn một dock, không surface mồ côi.

## Hạn chế đã biết

- Không đổi chiến lược timer: vẫn poll 500 ms, chỉ publish khi `dockSignature` đổi. Quickshell 0.3.2
  không báo binding cho mọi biến đổi of `Hyprland.toplevels`, nên poll vẫn là cửa đáng tin nhất;
  không thêm vòng poll tần suất cao.
- `seqNext` đếm đơn điệu và không reset khi mọi cửa sổ đóng (giá trị nhỏ, vô hạn lý thuyết) — `seqOf`
  mới là thứ được cắt, nên state render không phình.
- Out of scope theo spec: không drag-drop, thumbnail/preview, context menu, search, tích hợp Command
  Palette/Overview, không redesign.

## Task kế tiếp gợi ý

- Rebuild `quickshell` khớp Qt 6.12.1 trên máy dev để mở lại capture nested dock/panel thật.
- Đưa huy hiệu số cửa sổ + chấm workspace vào một cảnh `nested.sh` mới (state hai cửa sổ cùng app, rồi
  đổi workspace) để badge và dot có bằng chứng máy đo, không chỉ mắt người.
