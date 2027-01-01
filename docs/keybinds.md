# Phím tắt

Tài liệu tra cứu phím cho người dùng. `SUPER` là `mainMod`, khai báo trong `hypr/config/variables.lua` (row T015).

**Tình trạng hôm nay: chưa phím nào trong danh sách này có hiệu lực trên session đang chạy.** File cài bind là `hypr/config/keybinds.lua` và file khai `mainMod` là `hypr/config/variables.lua`, cả hai xuống ở **T015**; các script mà phím gọi tới cũng chưa tồn tại (`scripts/` đang trống). Bảng này là hợp đồng phím mà row đó phải cài đúng, và là bản tra cứu cho bạn sau khi cài.

## Cửa sổ và làm việc

| Phím | Kết quả |
| --- | --- |
| `SUPER+Return` | mở terminal (ghostty, đúng profile đang bật) qua `scripts/terminal.sh` (T014) |
| `SUPER+E` | mở `thunar`; máy chưa cài thì không làm gì (guard `command -v thunar`) |
| `SUPER+Q` | đóng cửa sổ đang focus |
| `SUPER+SHIFT+Q` | **thoát Hyprland** (logout) — không phải tắt máy |
| `SUPER+R` | nạp lại cây Lua **và** trạng thái profile |
| `SUPER+F` / `SUPER+SHIFT+F` | fullscreen / maximized |
| `SUPER+P` · `SUPER+J` / `SUPER+G` | nổi ⇄ ghép (float), pseudo, hướng chia dwindle, gom nhóm cửa sổ — gán phím nào cho việc nào chốt trong `hypr/config/keybinds.lua` (T015) |
| `SUPER+↑↓←→` / `SUPER+SHIFT+↑↓←→` / `SUPER+CTRL+↑↓←→` | focus / chuyển cửa sổ / resize từng **50px**, giữ phím lặp được (`repeating = true`) |
| `SUPER+ chuột trái` / `SUPER+ chuột phải` | kéo cửa sổ / thay đổi kích thước |
| `SUPER+ lăn chuột` | sang workspace `e+1` / `e-1` — chỉ những workspace **đang tồn tại** |

## Workspace

| Phím | Kết quả |
| --- | --- |
| `SUPER+1`…`SUPER+9` | nhảy tới workspace |
| `SUPER+SHIFT+1`…`9` | đưa cửa sổ đang focus tới workspace |
| `SUPER+TAB` | về workspace vừa dùng |
| `SUPER+S` | bật/ẩn workspace đặc biệt `scratch` |
| `SUPER+SHIFT+S` | đưa cửa sổ đang focus vào `scratch` |

## Hồ sơ hiển thị và hình nền

| Phím | Kết quả |
| --- | --- |
| `SUPER+B` | lật qua lại giữa `beauty` và `eco`, **không cần đăng nhập lại** |
| `SUPER+SHIFT+B` | ép về `beauty` |
| `SUPER+W` | mở bộ chọn hình nền (`scripts/set-wallpaper.sh picker --apply`, T020) |
| `SUPER+SHIFT+W` | xoá hình nền, về màu phẳng (key màu: **chưa chốt**) |

Đổi hồ sơ là ghi tên profile, regenerate rồi bảo Hyprland nạp lại — xem `docs/architecture.md`.

## Nguồn điện

`SUPER+CTRL+Delete` mở submap nguồn, `escape` để thoát mà không làm gì:

| Phím | Kết quả |
| --- | --- |
| `L` | khoá màn hình (cách khoá: **chưa chốt**) |
| `E` | thoát Hyprland |

## Phím cứng trên bàn phím

Mỗi cái được bọc guard `command -v`: thiếu tool thì im lặng, **không** spam log.

| Phím | Kết quả |
| --- | --- |
| `XF86AudioRaise` / `XF86AudioLower` | `wpctl set-volume -l 1 5%+` / `5%-` |
| `XF86AudioMute` | bật/tắt tắt tiếng ở `@DEFAULT_AUDIO_SINK@` |
| `XF86AudioMicMute` | bật/tắt tắt tiếng ở `@DEFAULT_AUDIO_SOURCE@` |
| `XF86AudioPlay` / `Next` / `Prev` | `playerctl play-pause` / `next` / `previous` |
| `XF86MonBrightnessUp` / `Down` | `brightnessctl set 5%+` / `5%-` |

`wpctl` đòi đủ cả hai tham số `ID` và `VOL`. Thẻ OSD sáng theo **thiết bị**, không theo phím: bạn đổi volume bằng phím cứng, bằng app khác hay bằng daemon thì thẻ vẫn hiện, vì `quickshell/osd/Osd.qml` đọc Pipewire node và thuộc tính backlight của kernel (ADR 0003). Ngược lại, thiếu tool hoặc giá trị không đổi thì thẻ không hiện.

## Chụp màn hình

| Phím | Kết quả |
| --- | ---|
| `Print` | lưu ảnh vào `$XDG_PICTURES_DIR/screenshots` |
| `SUPER+Print` | đưa ảnh lên clipboard, định dạng `image/png` |
| vuốt ba ngón ngang / dọc | đổi workspace (ngang) / fullscreen (dọc) — hỗ trợ gốc trên máy này: **chưa đo** |

Hai phím chụp **cố ý không** khoá (`locked = true`) để vẫn dùng được khi màn hình đang khoá. Thiếu `grim` (hoặc `wl-copy` ở mode clipboard — kiểm **trước** khi chụp) thì script exit `3`, in một dòng ra stderr và **không đụng** màn hình, thư mục ảnh hay clipboard. Tên file dạng `cattinum-<date>-<time>.png` thêm millisecond và số chống trùng. Chụp vùng để sau: cần `slurp`, tức thêm một script và một bind.

## Vì sao phím không đi qua shell

QuickShell 0.3.2 không có API global-shortcut để shell tự đăng ký phím, nên mọi phím là binding của Hyprland gọi script, còn shell chỉ phản ứng với trạng thái hoặc thiết bị thay đổi. Hệ quả bạn có thể thấy: phím still hoạt động khi shell chưa chạy, và một phím gọi tới script thiếu guard thì chỉ im lặng.
