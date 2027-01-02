# cattinum — desktop shell Wayland nhẹ, footprint thấp cho laptop iGPU

Spec thiết kế cho **một repo mới**. Folder chưa có code: mỗi `path` dưới đây là thứ **phải tạo ra**. Chưa đo thì ghi `chưa đo`, chưa chốt lệnh thì ghi `—`. Kiểm lại bằng cách chạy trước khi copy bất kỳ con số nào vào code.

**Edition:** `vibe` (`HOUSE_RULES_VIBE.md` v1.12) · **Profile:** `UI app (web / desktop)` — `quickshell/**` · `CLI / script` — `core/` + `scripts/**` · **Host / OS / Shell:** GitHub (**public**), EndeavourOS/Arch, zsh + GNU Bash, Hyprland 0.57 · **Merge method:** squash · **Check command:** `bash tools/verify.sh` · **Language:** file tracked + commit/PR/gate tiếng Anh, user-facing + báo cáo owner tiếng Việt (§1) · **Commit attribution:** `Co-Authored-By` và mọi trailer ghi công AI **cấm**

## §0 Sản phẩm là gì

| | |
|---|---|
| Sản phẩm | desktop shell tự quản trên Hyprland: bar, control centre, OSD, notifications, wallpaper picker |
| Máy target | Lenovo · Intel i5-13420H · 24 GB RAM · Intel UHD (iGPU only) · EndeavourOS/Arch · Hyprland 0.57 |
| Mục tiêu đo được | idle CPU/RAM và tải iGPU thấp hơn baseline session đang chạy trên **cùng máy**; số ghi vào `docs/benchmarks.md` |
| Kiến trúc · nguồn màu | daemon Rust event-driven (`core/`) tách khỏi UI · UI QuickShell · config Lua · Catppuccin Mocha sinh từ **một nguồn màu duy nhất** |
| Luật cốt lõi · profile | **zero polling shell loop** — periodic work chỉ sống trong daemon, stop-responsive · `beauty` ⇄ `eco`, toggle **không cần re-login** nhờ signature khớp `$XDG_RUNTIME_DIR/cattinum/hypr.sig` |
| Non-goals · Isolation · Mốc | không AGS runtime, không `while true; sleep` daemon, không heavy widget / visualizer / animated wallpaper, không crate vô ích · bất biến số một (§7) · daily-drivable là mốc M6 (§6); trước đó §7 áp đầy đủ |

**Keybinds** — `SUPER` = `mainMod` trong `hypr/config/variables.lua`.

| Phím | Hành vi |
|---|---|
| `SUPER+Return` · `SUPER+E` | terminal qua `scripts/terminal.sh` (ghostty, profile active) · `thunar` guard `command -v thunar` |
| `SUPER+Q` · `SUPER+SHIFT+Q` · `SUPER+R` | đóng window · **exit Hyprland** (logout, không power off) · reload Lua tree **và** profile state |
| `SUPER+F`/`SHIFT+F`/`P` · `SUPER+J`/`G` · `SUPER+arrows`/`SHIFT`/`CTRL` | fullscreen(maximized) · float⇄tile · pseudo · dwindle split · window group · focus · move · **resize 50px, `repeating = true`** |
| `SUPER+LMB`/`RMB`/wheel | drag · resize · workspace `e+1`/`e-1` — chỉ workspace **đang tồn tại** |
| `SUPER+1..9` · `SHIFT+1..9` · `TAB` · `S` · `SHIFT+S` | focus · move-to · workspace trước đó · special workspace `scratch` toggle/move |
| `SUPER+B` · `SHIFT+B` · `SUPER+W` · `SHIFT+W` | flip `beauty`⇄`eco` · force `beauty` · wallpaper picker · clear về flat colour (key màu: **chưa chốt**) |
| `SUPER+CTRL+Delete` | submap `power`: `L` lock · `E` exit · `escape` leave |
| `XF86 AudioRaise/Lower/Mute/MicMute` | `wpctl set-volume -l 1 5%+` / `5%-` · `set-mute` toggle, `@DEFAULT_AUDIO_SINK@` / `@DEFAULT_AUDIO_SOURCE@` — locked, guard `command -v wpctl` (wpctl đòi `ID VOL`) |
| `XF86 AudioPlay/Next/Prev` · `MonBrightnessUp/Down` | `playerctl play-pause`/`next`/`previous` · `brightnessctl set 5%±` — mỗi cái guard bằng `command -v` (tool có thể chưa cài) |
| `Print` · `SUPER+Print` · 3-finger swipe/pinch | screen → `$XDG_PICTURES_DIR/screenshots` · clipboard `image/png` — **cố ý không** `{ locked = true }` · workspace (ngang) / fullscreen (dọc), hỗ trợ gốc trên máy target: **chưa đo** |

**Ba quyết định dễ làm sai:**

1. **OSD theo device, không theo key; helper có guard.** Bind vẫn `exec` `wpctl`/`brightnessctl` thẳng từ Hyprland — không gì route key qua shell. `quickshell/osd/Osd.qml` lắng nghe Pipewire speaker/capture node và kernel backlight attribute, nên một card flash bất kể thay đổi đến từ đâu. Hệ quả có ý thức: thiếu tool → không flash, value không đổi → không flash, và lần đọc đầu của một device là **baseline chứ không phải change**. Hardware helpers bọc trong `command -v` guards → tool thiếu (`brightnessctl`, `playerctl`, `wpctl`, `thunar`) là no-op im lặng, **không phải** dead key spam log; check nằm trong script, không nằm trong bind.
2. **`SUPER+W` ghi request file, không nhắn shell.** QuickShell 0.3.2 **không có global-shortcut API** để shell register. Key chạy `scripts/set-wallpaper.sh picker --apply`; script publish ảnh mới nhất vào `$XDG_STATE_HOME/cattinum/wallpaper-candidates` **rồi mới** bump `.../picker`. `WallpaperPicker.qml` watch counter và mở **on a change** — cùng một key nên cũng đóng nó. Counter cũ nằm sẵn trên đĩa → **ghi nhận lúc startup, không obey**. Ghi **atomic bắt buộc**: temp file cùng filesystem rồi `rename()`. `SUPER+SHIFT+W` clear qua cùng script → wallpaper có **đúng một writer**.
3. **Brightness cần device name.** OSD đọc `/sys/class/backlight/$CATTINUM_BACKLIGHT/{max_,actual_}brightness`. `start-session.sh` resolve: env có sẵn → phải là basename hợp lệ (không `/`, không `..`), entry tồn tại, đọc được `actual_brightness`, `max_brightness > 0`; sai điều nào → unset + một dòng cảnh báo. Env rỗng → 0 entry: không fail startup; 1 entry: dùng nếu `max_brightness > 0`; ≥2 entry (rất phổ biến): lọc `max_brightness > 0` rồi xếp `type` `raw` > `platform` > `firmware`, còn 1 thì chọn, còn ≥2 thì để rỗng + **log danh sách tên** cho owner tự ghim. Env thiếu **không dừng launch**. Không thêm biến `CATTINUM_*` mới khi chưa có trong docs.

**Screenshots — đã chốt.** Thiếu `grim` (hay `wl-copy` ở mode clipboard, kiểm **trước** khi capture) → exit `3`, một dòng stderr, **không đụng** screen / pictures dir / clipboard. `mkdir -p "$XDG_PICTURES_DIR/screenshots"` chỉ chạy sau khi pass mọi guard. Mode clipboard ghi ra `mktemp` file, xoá bằng trap, chỉ pipe cho `wl-copy` sau khi exit 0 — vì `grim - | wl-copy` trao stdin rỗng cho clipboard khi `grim` chết sớm **và** báo status của `wl-copy` thay của capture. Tên `cattinum-<date>-<time>.png` + millisecond + collision counter cấp phát bằng `O_CREAT|O_EXCL`/`mktemp` (**không** check-then-write). Region capture để sau: cần `slurp` = một branch script + một bind.

## §1 Bắt đầu

**Bootstrap — agent tự chạy một lần khi repo chưa bootstrap; prompt seed (§8) ghi named yes tường minh của owner cho đúng khối này** (`git init` · tạo repo **public** trên GitHub · seed commit `--allow-empty` + push `main` · thử bật branch protection). Chạy đúng thứ tự, mỗi bước để lại dấu vết mà agent đọc được:

1. Việc duy nhất của owner: tạo folder repo, chép file này vào `docs/SPEC.md` (bản gốc tiếng Việt, chủ file là owner). Từ bước 2 trở đi là agent.
2. `git init -b main`.
3. `rustc --version` ≥ `rust-version = "1.85"` — kiểm toolchain, ghi kết quả thật vào task doc T003. Lockfile không sinh ở bước này: `core/Cargo.toml` là deliverable của **T003** (§7), nên `cargo generate-lockfile --manifest-path core/Cargo.toml` chạy **ngay sau khi T003 dựng manifest** (yes nằm trong prompt seed §8).
4. Seed commit + remote: `git commit --allow-empty -m "chore(repo): seed"` → tạo repo **public** trên GitHub (`gh repo create --public --source . --remote origin`) → `git push -u origin main` → thử bật branch protection cho `main` qua `gh api`: require a PR + require status check `verify` — free plan làm được vì repo public, và đó là bức tường forge-side cho L10; `gh api` lỗi hoặc check `verify` chưa từng chạy → **dừng mọi push**, in checklist cho owner tự tick: Settings → Branches → rule cho `main`: require a PR + require status check `verify`; protection bật xong mới đi tiếp (L10). Seed commit là commit đầu tiên của repo — push thẳng `main` đúng một lần này là ngoại lệ bootstrap của L10 (prompt seed §8 là named yes tường minh; ngoại lệ này đã ghi trong `HOUSE_RULES_VIBE.md` v1.12, L10). Repo chốt `Merge method: squash` ở shape block; vibe không có job landing nào — row `DONE` do owner lật trên `main` sau merge (§5, §6).
5. Tool host cho `--live`: Hyprland 0.57 + QuickShell 0.3.2 + `grim`/`wl-copy`/`wpctl`/`brightnessctl`/`playerctl` theo §0 — agent **chỉ kiểm tra đã có chưa** (`command -v`); thiếu cái nào thì in đúng lệnh cài cho owner tự chạy (agent không dùng `sudo`) và row tương ứng `SKIP` đúng danh sách đóng, không FAIL.

**Dấu hiệu bootstrap xong:** `git rev-parse HEAD` ra sha · `origin/main` resolve được. `core/Cargo.lock` không phải dấu hiệu bootstrap — nó sinh ở T003 (§1 bước 3). Thiếu sha hoặc `origin/main` → repo chưa bootstrap: agent chạy khối trên một lần trước khi làm gì khác. Bước nào không chạy được (thiếu auth `gh`/git, không có mạng, thiếu quyền) → **dừng, báo owner đúng bước + output thật**, không tự đổi cách khác.

Folder trống, chỉ có file này là trạng thái trước Bootstrap: agent chạy khối trên một lần trước khi làm gì khác. Check cần commit SHA in `SKIP (pre-init)` rồi đi tiếp — pre-init **không phải** FAIL và **không phải** DONE, và verdict của run đó là `GATE: SKIP (pre-init)` exit `2` chứ không bao giờ xanh (§5).

| Quan sát | Việc đầu tiên |
|---|---|
| chỉ có `docs/SPEC.md` / có `docs/TASKS.md` | repo chưa bootstrap → chạy khối Bootstrap ở trên một lần · dựng skeleton T001 dưới đây · đọc registry, nhận hàng đầu tiên chưa `DONE` |
| có `tools/verify.sh` | chạy `bash tools/verify.sh` **ngay**, trước khi đọc code |
| `GATE: FAIL` / `GATE: SKIP (pre-init)` | đóng cái đỏ trước và báo owner, chưa nhận task mới · `SKIP (pre-init)` = repo chưa bootstrap → chạy khối Bootstrap ở trên một lần · đọc từng dòng `SKIP (<reason>)` in ra, cái nào đáng ra phải chạy mà bị skip là lỗi — đừng coi là xanh |
| `GATE: PASS` mà security check/hard gate vừa thêm chưa từng `FAIL` | gate đang tự lừa — cấy lỗi vào artifact rồi chạy lại (§5) |

**Thứ tự của row skeleton T001.** `mkdir -p .github/workflows`; `docs/adr/` và `docs/tasks/` hạ cùng file thật đầu tiên của chúng (ADR đầu tiên, task doc đầu tiên — cả hai tuỳ chọn theo vibe); folder của row sau **không tạo trước**; repo **cấm `.gitkeep`** và folder rỗng vì Git không track folder trống. Rồi theo đúng thứ tự: `AGENTS.md` → `docs/HOUSE_RULES.md` → `README.md` + text About → `CONTRIBUTING.md` → `LICENSE` → `SECURITY.md` → `.editorconfig` → `docs/TASKS.md` → `docs/isolation-and-testing.md` → `tools/verify.sh` → `.gitignore` → `.github/workflows/gate.yml`. `SECURITY.md` và `.editorconfig` nằm trong skeleton ngay ngày đầu — `.editorconfig` thuộc khối "Plus" của house, `SECURITY.md` optional cho repo public/lâu dài và repo này public từ Bootstrap bước 4 nên tạo luôn — hai file này **không** phải mục mở. `docs/SPEC.md` **đã có từ bước 1 của Bootstrap — đừng chép lần hai**; file khác đã chiếm tên đó thì báo owner. `core/src`, `hypr/config`, `quickshell/**` xuất hiện cùng file đầu tiên của chúng (`core/Cargo.toml` + `core/src/main.rs` thuộc T003, `SKIP (T003 chưa DONE)` tới lúc đó). **Nội dung `.gitignore` tối thiểu, khai ngay ở commit skeleton:** `core/target/`, `tools/out/` — mọi thứ gate sinh ra không được nằm trong git index, vì §5 đếm sidecar và artifact từ index chứ không từ worktree.

**Vai trò file — một mô hình.** `docs/SPEC.md` = bản chép **nguyên văn** file này, giữ tiếng Việt; file khác đã chiếm tên đó thì báo owner, không đè. `AGENTS.md` = pointer ngắn + skill routing block (§5), **không** chứa luật chi tiết, **không** chứa gap đã thừa nhận. `README.md` = operative working-rules document (quickstart, gate, licence, hai bảng exit code + law index) — nhớ vậy vì nó ngược thông lệ; **Shape block chỉ có một nhà là `AGENTS.md`**, README không lặp lại; khối in đậm ở đầu file này là nguồn duy nhất để chép xuống đó. `docs/isolation-and-testing.md` viết **trước widget nào**, đó là thứ khiến mọi check về sau có chỗ để bám.

**`docs/HOUSE_RULES.md` — chép, không soạn.** Nội dung là của owner: chép nguyên văn bản vibe mà owner đang giữ (`notes/HOUSE_RULES_VIBE.md`, bản v1.12, luật L02–L21 + L24-lite + L25; L01, L22, L23 bị bỏ nên note không trích), file tracked nên giữ nguyên tiếng Anh của bản gốc. Không tự soạn luật placeholder, không sửa nội dung ở phía repo (L08, L24-lite); `AGENTS.md` khai `Edition: vibe` + đúng version đã chép để bản lệch bị nhìn thấy.

**Package.** `core/Cargo.toml` là deliverable của **T003** (§7): row đó viết file khai báo, rồi chạy `cargo generate-lockfile --manifest-path core/Cargo.toml` **ngay sau khi manifest tồn tại** — yes nằm trong prompt seed §8 — và commit `core/Cargo.lock` cùng row; `cargo build` / `cargo test` từ đó là thường lệ. Chưa có lockfile thì step cần dependency in `SKIP (T003 chưa DONE)` rồi đi tiếp. Skeleton **không** commit thẳng `main`: sau seed commit, agent tạo `chore/t001-skeleton-and-gate`, di chuyển toàn bộ skeleton vào đó bằng một commit thường theo `docs/HOUSE_RULES.md`, mở PR base `main`. Không có ngoại lệ.

**Ngôn ngữ — luật repo.** English: mọi tracked file mà tooling đọc (code, comment, commit, branch, PR, gate output, `AGENTS.md`, `README.md`, `docs/**`). Tiếng Việt: mọi thứ user nhìn thấy (OSD text, picker label, notification body, `docs/keybinds.md`) và báo cáo status cho owner. `docs/SPEC.md` là ngoại lệ có chủ đích. Một fresh clone phải tự đủ bằng tiếng Anh; một người dùng cuối phải dùng được shell bằng tiếng Việt.

**Ngân sách comment (L21).** `TNNN`, số `§`, chữ law, trạng thái `chưa đo` sống ở `docs/TASKS.md` và task doc — **không** xuất hiện trong source comment. Comment không trích dẫn nổi tài liệu mà nó nhân bản.

## §2 Stack và pin

| Thành phần | Pin | Sự thật về stack |
|---|---|---|
| OS / shell / CI | EndeavourOS/Arch, GNU Bash, GitHub | máy target ở §0 · CI chạy đúng `bash tools/verify.sh`, không chạy `--live` · workflow chứa required check `verify` **không** dùng `on.pull_request.paths:` ở top-level — một PR chỉ chạm `docs/` sẽ chờ mãi check bị lọc mất; `paths:` chỉ dành cho job optional |
| Compositor | **Hyprland 0.57** | config là **Lua** (`.lua`); không có `.conf` trong tree → scanner chỉ quét `.lua` |
| Shell UI | **QuickShell 0.3.2** (Qt6/QML) | **không có global-shortcut API** mà shell register được → keybind đi qua Hyprland binding gọi script. Tập member PipeWire / brightness / notifications thật sự có: **chưa đo** |
| AGS | không dùng | không chạy AGS cạnh QuickShell; thay QuickShell bằng AGS bị cấm |
| IPC | NDJSON, một JSON value mỗi dòng | socket `$XDG_RUNTIME_DIR/cattinum/core.sock`; contract ở `docs/ipc-protocol.md` |
| Theme | Catppuccin Mocha | nguồn duy nhất `theme/catppuccin-mocha.toml`, generator `core/src/render.rs`, **không hex inline**. Bố cục tham khảo rice `umbriel-dots` — chỉ nhìn, không chép file (§7) |
| Rust | `rust-version = "1.85"` (chuỗi, không phải float) | **MSRV sàn, không phải version phải khớp.** Đo 2026-12-30 trên máy dev: `rustc 1.101.0` → thoả. Số thật của repo ghi vào task doc T003 khi build đầu chạy |

`core/Cargo.toml` phải khai tường minh cả package name lẫn hai target — thiếu `[lib]`/`[[bin]]` thì Cargo build ra binary `cattinum`, không phải `cattinum-core`:

```toml
[package]
name = "cattinum"
version = "0.0.0"
edition = "2021"
rust-version = "1.85"
publish = false

[lib]
name = "cattinum_core"         # so we never shadow the built-in `::core`

[[bin]]
name = "cattinum-core"
path = "src/main.rs"

[dependencies]
serde = { version = "1", features = ["derive"] }
serde_json = { version = "1", default-features = false, features = ["std"] }
toml = "0.8"
```

**Thư mục là `core/`; binary là `cattinum-core` và không bao giờ nằm trên `$PATH`; lib target là `cattinum_core`.** Ba dependency, mỗi cái cần justification tường minh khi thêm: `serde` + `toml` → typed robust parser cho `theme/catppuccin-mocha.toml`, thay sed/awk giòn; `serde_json` → NDJSON wire format, std-only. `default-features = false` ở đây **khoá dependency surface** (thêm feature sau này không âm thầm kéo crate mới vào tree) — default của `serde_json` **đã là** `["std"]`, còn `preserve_order` (kéo `indexmap`) vốn ngoài default, nên **không phải** để loại nó; chứng minh bằng `cargo tree -e features`. Mọi số version: verify từ nguồn phát hành thật (`cargo info serde_json`, release asset) và kiểm **tương thích chéo cả bộ** trước khi ghi. Số nào không resolve thì báo owner kèm những gì có thật — **không tự đổi version cho lệnh chạy được**.

**Daemon chạy trên `std` + đúng hai crate hệ thống** (`libc` cho một lời gọi `poll()`, `signal-hook` cho SIGTERM/SIGINT; không tokio, không `nix`) — owner chốt ở T006, lý do và bằng chứng ở `docs/adr/0007-daemon-poll-loop-and-libc.md`; `std` một mình không có API readiness lẫn API signal. Những gì dưới đây vẫn là **yêu cầu**, không phải mô tả cơ chế đã chứng minh: worker loop bị cấm thức dậy định kỳ, một lần lặp block phải nhả ra trong hữu hạn bước khi nhận tín hiệu dừng · `accept()` chặn: hướng ưu tiên là self-pipe / `Stdin`-style wake-up để signal làm syscall trả về, thay vì `set_nonblocking` + `sleep` (cơ chế dùng: **chưa đo**) · SIGTERM và SIGINT đi cùng một đường shutdown (cách `std` bắt signal mà không kéo crate: **chưa chốt / chờ owner**) · thứ tự shutdown: ngừng accept → đánh dấu sources dừng → join threads đọc `/proc` và socket → close socket → **xoá `core.sock`** → exit, không sót thread (*no process left*) · stale socket: phân biệt socket sống với xác chết không cần polling (unlink mù / probe / từ chối: **chưa chốt / chờ owner**; gate chỉ đòi start lần hai thành công mà không tay xoá gì) · threading size, channel type, timeout: **chưa đo** — spec cố ý không chốt để không bịa.

**Lệnh daemon:** `cargo run --manifest-path core/Cargo.toml -- daemon --stdout` (NDJSON bus trên stdin/stdout) · `... -- daemon` (serve socket). Gate đòi binary builds, snapshot + reply + error codes qua `--stdout`, self-test, **no process left**.

**ADR phải có:** `0001` nền tảng desktop shell · `0002` Hyprland Lua config · `0003` domain D-Bus read source **trong shell, không phải daemon** · `0004` licence · `0005` metrics sampler **trong daemon, đọc `/proc` trên interval stop-responsive** · `0006` session entry sinh vào `$HOME`, một privileged write duy nhất vẫn của owner. Chủ sở hữu từng cái: `0001`–`0003` + `0006` ở **T005**, `0004` ở **T002**, `0005` ở **T016**; ADR của row đã tới mà thiếu là `FAIL`, row chưa tới là `SKIP (<Tnnn> chưa DONE)` (L20, §5). **Module split:** `sources` + `telemetry` + `bus` + `dispatch` + `protocol` + `server` = domain dispatch · `render` + `theme` = theme generator · `env` = XDG/path resolution. **Thứ tự hạ file:** `core/src/sources.rs` **chờ ADR 0003** — ADR đó nói domain D-Bus read sống trong shell chứ không phải daemon, nên `sources.rs` chỉ được tạo khi ADR 0003 chốt nó chứa gì (`/proc` và socket-side sources, hay rỗng tới lúc đó đừng tạo file). Tree ở §3 liệt kê nó như một chỗ dự kiến, không phải lệnh tạo.

## §3 Cấu trúc thư mục

```
core/          Cargo.toml · src/{bus,dispatch,env,lib,main,protocol,render,server,sources,telemetry,theme}.rs
               tests/{bus,daemon,dispatch,protocol,render,sources,telemetry}.rs
hypr/          hyprland.lua (entry) · config/{appearance,animations}.lua · config/profiles/*.lua   GENERATED
               config/{keybinds,variables}.lua                                                   hand-written
quickshell/    shell.qml · bar/Bar.qml · controlcenter/ControlCentre.qml · osd/Osd.qml
               notifications/Notifications.qml · state/Ui.qml · services/CoreClient.qml
               theme/Theme.qml (GENERATED) · wallpaper/{Wallpaper,WallpaperPicker}.qml
terminal/      ghostty/ · starship.toml · fastfetch/
theme/         catppuccin-mocha.toml        ← single source of truth cho mọi màu
scripts/       bench bootstrap install-session-entry rollback screenshot set-wallpaper start-session terminal toggle-profile
tools/         verify.sh · out/ (gitignored — nơi gate đặt fixture phá để chứng minh đỏ, log, sandbox tree)
docs/          SPEC HOUSE_RULES TASKS architecture benchmarks ipc-protocol isolation-and-testing keybinds · adr/ · tasks/
AGENTS.md  README.md  CONTRIBUTING.md  LICENSE  .gitignore  .github/workflows/gate.yml
```

**Generated vs hand-written — danh sách chốt; scanner phân loại theo danh sách này, không suy từ vị trí thư mục.** Generated: `hypr/config/appearance.lua`, `hypr/config/animations.lua`, `hypr/config/profiles/*.lua`, `quickshell/theme/Theme.qml` (do `theme/catppuccin-mocha.toml` + `core/src/render.rs` sinh) — đổi generator rồi regenerate, **never hand-edit the output**; gate có row riêng. Hand-written: `hypr/hyprland.lua`, `hypr/config/keybinds.lua`, `hypr/config/variables.lua`, `theme/catppuccin-mocha.toml`, toàn bộ `quickshell/**` trừ `Theme.qml`.

**`terminal/` chưa nằm trong generated targets.** §0 đòi "đổi một màu = sửa một file, regenerate" và gate cấm hex inline, nhưng generator hiện không xuất `terminal/ghostty/*`, `terminal/starship.toml`, `terminal/fastfetch/*`. Để nguyên thì ba file đó hoặc chứa hex inline, hoặc lệch màu sau một lần đổi theme. Hướng (**chưa chốt / chờ owner**): (a) thêm terminal trio vào generated targets của `theme render`, hay (b) cho phép đọc `theme/catppuccin-mocha.toml` lúc chạy qua một indirection được gate cho phép — T004 phải ghi rõ hướng đã chọn trong task doc. `core/target/` (build cache, dung lượng **chưa đo**) phải có trong `.gitignore` ngay từ commit đầu.

**Runtime state — mỗi fact có đúng một writer — và một gap đã biết.** `core.sock` do daemon tạo và daemon xoá lúc shutdown · `hypr.sig` do `start-session.sh` (T007) tạo và là nơi ghi duy nhất trong vòng đời session; `toggle-profile.sh` (T022) **chỉ đọc** để so khớp, thiếu hoặc khác thì từ chối reload; teardown xoá cùng `$XDG_RUNTIME_DIR/cattinum/`; crash để lại sig cũ là hành vi chấp nhận được vì sig cũ không khớp instance mới · `wallpaper-candidates` và `picker` do `set-wallpaper.sh` ghi · theme + profile state ở `$XDG_STATE_HOME/cattinum/` do generator và `toggle-profile.sh` ghi. Gap: profile keys hiện gọi **script**, không gọi daemon — hướng đúng là route qua `core` (`set_profile`) để daemon, QuickShell và keybind đồng thuận một active profile, `toggle-profile.sh` ở lại làm fallback và nơi ghi state file. Làm theo thì đó là một task riêng; không thì gap ghi ở **task doc T009 + một dòng `docs/architecture.md`** — không ghi vào `AGENTS.md`.

## §4 Quy trình

Shape block 7 dòng trong `AGENTS.md` (Edition · Profile · Host / OS / Shell · Merge method · Check command · Language · Commit attribution), nhánh `<type>/tNNN-<slug>` (chữ `t` thường theo house), commit message, gate chỉ báo cáo (`PASS` / `FAIL` / `SKIP (reason)`), đỏ trước xanh sau, clean clone, PR summary bốn mục, trang đầu repo, danh sách cấm tuyệt đối: hết thảy nằm ở `docs/HOUSE_RULES.md` (bản gốc `notes/HOUSE_RULES_VIBE.md` v1.12, lấy đúng bản lúc chép), chép nguyên văn và không sửa ở phía repo (L08, L24-lite). Repo này không có quy trình riêng ngoài những cái đã nói tại chỗ của nó: bảng exit code (§5), `SKIP (<Tnnn> chưa DONE)` đọc thẳng từ ô `Status` của `docs/TASKS.md` (§5), `README.md` là operative working-rules document (§1), `docs/SPEC.md` giữ tiếng Việt (§1), an toàn máy đang chạy (§7), và quy ước của repo **một hàng = một branch = một PR** (lớn hơn sàn vibe — vibe cho phép gộp việc nhỏ vào một PR nhiều commit; ở đây mỗi row đủ lớn để tách riêng) — những chỗ đó chép vào `AGENTS.md` với đủ trường house đòi. Row đóng thế nào (vibe §6): khi PR còn mở row để `DOING` + `PR #N` ở `Notes/PR`; sau khi merge **owner** lật `DONE` trên `main` (trực tiếp hoặc cuộn vào PR kế tiếp) — agent không bao giờ push `main` (L10) và **không gate nào ép** việc lật.

## §5 Gate và laws

`bash tools/verify.sh` (headless — đây là verdict) · `bash tools/verify.sh --live` (thêm manual on-session probes CI không chạy được) · `bash tools/verify.sh --break <row>` (chứng minh một row cắn được). Gate dựng **cùng commit với governance**, trước khi có feature nào.

| Điều kiện | Literal trên stdout | Exit |
|---|---|---|
| Không có `FAIL` (còn lại `PASS` hoặc `SKIP (reason)`) | `GATE: PASS (<a> pass, <s> skip)` | `0` |
| Có ≥1 `FAIL` | `GATE: FAIL (<N> check(s) failed, <a> pass, <s> skip)` | `1` |
| Repo chưa có commit nào | check cần SHA in `SKIP (pre-init)`; không có gì chạy thật → `GATE: SKIP (pre-init)`: chưa có gì trên đĩa thì gate không được cấp mã xanh (L02) | `2` |

`Mỗi check chỉ có **ba trạng thái**: `PASS`, `FAIL`, `SKIP (<reason>)` (vibe §3). `<a>` = số check pass thật, `<s>` = số check skip; `SKIP` **không** cộng vào `<N>`. **`FAIL` thắng**: run vừa có FAIL vừa có SKIP → `GATE: FAIL` exit 1, các check kia vẫn in trạng thái. Dòng tổng bắt buộc mang `<a> pass, <s> skip`; riêng `GATE: SKIP (pre-init)` chỉ in khi chưa có gì chấm được. Không có tầng trạng thái trung gian nào (INCOMPLETE / UNPROVEN / PENDING / DELEGATED / CLOSE-PENDING đều bị bỏ theo vibe §3) — thứ gì không PASS thì là FAIL kèm lý do, hoặc SKIP nêu rõ lý do trong danh sách đóng.

**Exit code chung của repo:** `0` thành công (`GATE: PASS`) · `1` thất bại chung / `GATE: FAIL` · `2` `GATE: SKIP (pre-init)` (chốt: khác 0 và khác 1 để CI không thể đọc thành xanh) · `3` thiếu tool hoặc artifact bắt buộc — `screenshot.sh` thiếu `grim`/`wl-copy`, `bootstrap.sh` thiếu release binary · `4` tree stale (`theme check`) · mã khác **chưa cấp phát**: thêm mã phải ghi vào bảng này **trước khi** code trả về nó. **Bảng này là bản gốc**; `README.md` chép lại và là file agent sửa khi cấp mã mới — `docs/SPEC.md` giữ nguyên văn nên không bao giờ là chỗ thêm mã. `tools/verify.sh` không dùng `3` và không trùng ý nghĩa script khác.

| Trạng thái | Khi nào |
|---|---|
| `FAIL` | precondition thiếu hoặc hỏng — **một precondition hỏng là một failure** |
| `PASS` | check chạy thật và đúng; security check/hard gate chỉ được PASS sau khi `--break` của nó đã in `FAIL` (L04, §5 dưới) |
| `SKIP (<Tnnn> chưa DONE)` | bước gate thuộc một row registry chưa `DONE` — đọc ô `Status` của row đó trong `docs/TASKS.md` |
| `SKIP (<reason>)` | **chỉ** runner fact có dòng ở bảng dưới · `SKIP (pre-init)` = repo chưa có commit nào |

`SKIP (<Tnnn> chưa DONE)` là **khai báo đọc từ registry**, không suy từ filesystem: mỗi bước gate mang đúng ID row sở hữu nó và đọc ô `Status` của row đó trong `docs/TASKS.md`. Artifact của row đã `DONE` mà thiếu → `FAIL`; bước có row chủ chưa `DONE` → `SKIP (<Tnnn> chưa DONE)`; bước không có row chủ trong registry là lỗi gate → `GATE: FAIL` exit 1. Bước nào suy skip từ "thiếu file này chắc chưa tới lượt" sẽ tự xanh khi file bị xoá nhầm, và row đã `DONE` mà bước của nó vẫn in `SKIP (<Tnnn> chưa DONE)` cũng là `FAIL` — gate đang nói dối về chính mình.

**`SKIP` hợp lệ — danh sách đóng. Row ngoài bảng này là mandatory: thiếu artifact/tool → `FAIL` nêu cái absent.**

| Row | `Applies when` (điều kiện runner, không phải ID row) |
|---|---|
| `Hyprland --verify-config` (cả hai profile) | có binary Hyprland trên máy chạy gate; CI → `SKIP` |
| ghostty validate / starship parse / fastfetch modules | từng tool tương ứng có trên `PATH` |
| fonts cover tiếng Việt | có `fc-list` **và** có family installed được theme chỉ định |
| QuickShell type info members · `qmllint` rows | có QuickShell installed để lấy type info · có `qmllint` trên `PATH` |
| mọi probe `--live` | gate chạy với cờ `--live` **và** có session sống |

**Law index — luật nào gate enforce ở row nào, áp dụng từ task nào.** `L..` là luật của `docs/HOUSE_RULES.md` (bản vibe v1.12 mà `AGENTS.md` đang pin: L02–L21 + L24-lite + L25; L01, L22, L23 không có trong bản này nên note và gate không trích); `SR#5` là luật riêng của repo — cùng nội dung với **L25**, gate vẫn giữ tên `SR#5`. Vibe không phân tầng stage: mọi luật L02–L21 + L24-lite + L25 áp từ ngày đầu như nhau.

| Law | Gate enforce ở row | Áp dụng từ task |
|---|---|---|
| L02 | thiếu artifact = `FAIL`; bước của row chưa `DONE` = `SKIP (<Tnnn> chưa DONE)`; chưa có commit = `SKIP (pre-init)` → exit `2` chứ không GREEN; riêng docs/ADR tới hạn thì `FAIL`; registry `docs/TASKS.md` đúng bốn cột `ID`, `Task`, `Status`, `Notes/PR` và `Status` trong {TODO, DOING, DONE, DROPPED} | T001 (audit tối thiểu), T013 (đầy đủ) |
| L03 | verdict in đủ `<a> pass, <s> skip`; assert on-disk state, đọc log bằng mắt | T001 |
| L04 | self-test trên **leak cấy vào**; mutant cho QML view clauses, autostart, session entry; **`--break` bắt buộc cho security check và hard gate** (Hygiene: leak self-test, secret/machine-path scan, audit binary bắt buộc); row khác `--break` là failing-first thực hành, thiếu không chặn verdict — vibe không đòi probe cho prose/markdown | T001, T008, T013, T018, T021 |
| L05 · L06 | check fail một artifact đúng là bug của check · CI và local cùng chạy một gate | T001, T013 |
| L07 | fixture `--break` dựng trong `tools/out/` hoặc thư mục tạm, không lẫn vào thứ §5 đo | T001 |
| L08 · L09 | registry row = một citation + một dòng, evidence ở `docs/tasks/` · tracked file tiếng Anh, `docs/keybinds.md` tiếng Việt | T001, T005 |
| L14 | mọi số law, path, flag, tên interface trong docs và gate output phải grep được trước khi ghi | mọi task |
| L15 | scanner absolute machine path (`/home`, `/Users`, `C:\`, `/tmp`) + path thoát repo (`../..`) + secret pattern trên **mọi** file | T001 |
| L18 | crate mới cần named yes + licence check; `cargo tree -e features` | T003 |
| L19 | `bootstrap.sh` dry-run default, manifest, conflict guard, `rollback.sh` đảo được | T012 |
| L20 · SR#5 | ADR tới hạn theo row phải có trong `docs/adr/` (thiếu = `FAIL` nêu task, chưa tới = `SKIP (<Tnnn> chưa DONE)`); mọi số chưa có phép đo giữ cờ `chưa đo`, lệnh chưa chốt ghi `—` | T002, T016, T005 · mọi task |
| L21 | không restating code, không change narration, không commented-out code, không `TODO` thiếu task ID | mọi task |
| L10 · L12 · L13 · L16 | gate không enforce; nội dung nằm ở `docs/HOUSE_RULES.md`, repo không lặp lại | mọi task |
| L17 | thiếu scanner secret là **FAIL**, không phải skip: scanner máy ở dòng L15 chạy từ **T001** trên mọi file tracked, và `gate.yml` chạy đúng `bash tools/verify.sh` nên CI quét bằng cùng một lệnh (L05) — repo đã public nên không có cửa sổ "chưa quét" | T001 |

Law ID của house là vĩnh viễn; bản vibe bỏ L01, L22, L23 (và hạ L24 → L24-lite) nên note này không trích chúng — khuôn bảng `docs/TASKS.md` đã gộp vào dòng L02.

**Chín nhóm check §5 — danh sách đóng** (tên ghi đúng như cột Nhóm ở bảng trên, tách nhau bằng `;`): `Hygiene`; `No polling`; `Rust · theme · host tools`; `Core IPC + lifecycle`; `OSD sources`; `QML parameters + view clauses`; `Screenshot + pidfile`; `Autostart parity`; `Bootstrap + session entry`. §6 cite row theo **tên**, tên nào cũng phải tra được về đúng một nhóm ở trên: `self-test` → Hygiene · `docs map` → Hygiene · `licence` → Hygiene · `terminal trio` → Rust · theme · host tools · `IPC client` + `telemetry` → Core IPC + lifecycle · `OSD sources` → OSD sources · `launcher handoff` → OSD sources · `autostart` → Autostart parity · `notification claim` → Autostart parity · `screenshot` → Screenshot + pidfile · `bootstrap` / `session entry` → Bootstrap + session entry · **`picker` → chưa có nhóm nào chứa**: thêm row vào nhóm Bootstrap + session entry hoặc cắt khỏi T020, chọn ở task doc T020 trước khi mở row.

**Row gate phải có chỗ đo được.** Một row chỉ chạy khi có session sống (`toggle-profile.sh --apply` reload thật, `terminal.sh` mở ghostty) thì **mặc định là dấu hiệu `--live`**, CI không bao giờ chạy nó; phần chấm được trong sandbox (script tồn tại, guard, sig từ chối khi lệch) mới là row CI. Row nào không có cả hai → chưa phải row, ghi vào §8.

**Security check và hard gate phải chứng minh đỏ được — `bash tools/verify.sh --break <gate>` cấy lỗi, chạy lại, đòi in `FAIL`, rồi phục hồi (L04; vibe §3 bỏ probe cho prose/markdown).** Bắt buộc cho: injected-leak self-test · secret/machine-path scan · audit binary bắt buộc (T013) · mọi check mới thêm hay sửa thuộc nhóm Hygiene. Check thuộc security/hard gate chưa từng `FAIL` dưới `--break` thì gate in `FAIL` kèm lý do, không in `PASS` — không có trạng thái trung gian. Các row khác vẫn nên có `--break` (failing-first test cho behavior change) nhưng thiếu nó không chặn verdict:

| Nhóm | Check |
|---|---|
| Hygiene | no absolute machine paths (`/home`, `/Users`, `C:\`, `/tmp`) · no path thoát repo (`../..`) · no secret patterns · không `.gitkeep` và không folder rỗng (§1) · required skeleton files (danh sách đóng: `AGENTS.md`, `docs/HOUSE_RULES.md`, `README.md`, `CONTRIBUTING.md`, `LICENSE`, `SECURITY.md`, `.editorconfig`, `docs/SPEC.md`, `.github/workflows/gate.yml`, `docs/TASKS.md`, `docs/isolation-and-testing.md`, `tools/verify.sh`, `.gitignore` — thiếu ngoài danh sách = `FAIL`, trong danh sách mà row sở hữu nó chưa `DONE` = `SKIP (<Tnnn> chưa DONE)`) · **row self-test**: injected-leak self-test · **row licence**: `LICENSE` mở đầu bằng đúng `All Rights Reserved` · **row docs map**: file §6 tồn tại và khớp §3, ADR §2 đòi tính theo row — thiếu của row **đã tới** = `FAIL` nêu task owning nó, của row **sau** = `SKIP (<Tnnn> chưa DONE)` — docs không có trạng thái trung gian nào khác, vì **T005** không được xanh nhờ một row chưa `DONE` |
| No polling | cấm: `while true; do … sleep …; done` / `until …; do sleep` trong `*.sh`, busy-loop Rust không block trên recv/accept/read, `QML Timer` spawn subprocess đọc state định kỳ, poll D-Bus/Hyprland socket từ script. Được: block trên một sự kiện (socket `accept()`/`read()`, `recv_timeout()` có timeout, inotify, Hyprland event socket) và sampler `/proc` **trong daemon** đánh thức bằng timer/channel, dừng là nhả ngay khi chưa tới kỳ kế tiếp (ADR 0005). *Periodic work trong daemon event-driven = được; periodic wake-up viết bằng shell/QML = cấm.* Ca mập mờ → `FAIL` kèm dòng giải thích, không mặc cả xanh. `bench.sh --window N` là harness có thời hạn (`seq`/`sleep` hữu hạn, dừng bằng trap), **không** viết thành `while true` |
| Rust · theme · host tools | `cargo fmt --check` · `clippy --all-targets -- -D warnings` · `cargo test` trong `core/` (`SKIP (T003 chưa DONE)` khi **T003** còn mở) · render byte-stable · generated in sync · `theme check` exit `4` · `Hyprland --verify-config` cả hai profile (SKIP on CI) · ghostty validate cả hai profile, starship parses, fastfetch modules, fonts cover tiếng Việt (SKIP per tool) |
| Core IPC + lifecycle | binary builds · snapshot + reply + error codes qua `--stdout` · self-test · **no process left** · SIGTERM/SIGINT đều dừng sạch · `core.sock` bị xoá lúc shutdown · stale socket lần trước không chặn lần start sau |
| OSD sources | QuickShell member tồn tại trong installed type info **và vẫn còn được bound** · một `Ui.showOsd` caller duy nhất · brightness **primes trước khi** flash · launcher handoff đo trong sandbox (env + pidfile) · mọi tên `CATTINUM_*` trong docs đều được code đọc |
| QML parameters + view clauses | không handler nào đọc Qt implicit `data`/`mouse` — scanner **chỉ soi thân signal/function handler** vì `data` là default property hợp lệ của `Item`, regex thô báo nhầm mọi `data: [...]`, self-test gồm một `data:` declaration để chứng minh nó **không** bị bắt · mọi `delegate`/`model`/`highlight` nằm **trong một view**: clause đặt trên object khác abort toàn bộ config load và session là một màn đen, còn **`qmllint` thì im lặng** nên scanner phải tự biết; self-test = 1 hình sai (`delegate:` trực tiếp trên object không phải view) + 3 hình đúng: `Repeater { model; delegate }`, `ListView { model; delegate; highlight }`, clause trong view lồng bên trong object ngoài |
| Screenshot + pidfile | exit code per mode · clipboard không đụng khi capture fail · tên chống trùng bằng `O_CREAT\|O_EXCL`/`mktemp` · Print unlocked và path-resolved · pidfile tin bằng **argv**, không bằng `kill -0` (pid tái sử dụng là pass giả) |
| Autostart parity | chạy với **stub bus trong sandbox** · IM để yên hoặc start **một** lần: spec **không chốt** fcitx5/ibus, đọc env do session export (`XDG_CURRENT_DESKTOP`, `GTK_IM_MODULE`, `QT_IM_MODULE`, `XMODIFIERS`, biến của launcher) để suy IM đang chạy, có tiến trình sống thì để yên, chưa có thì start tối đa một lần theo lệnh trong task doc (cách detect trên máy target: **chưa đo**) · notification claim: hỏi `org.freedesktop.DBus.ListNames` trước, name đã có chủ thì **nhường** + log, không replace-owner (tên interface/service: **chưa chốt / chờ owner**) · registration tham chiếu binary **theo tên**, chỉ rơi về đường dẫn khi resolve theo tên thất bại, danh sách ứng viên **đóng**: `core/target/release/cattinum-core` → `core/target/debug/cattinum-core` → dừng và báo (thứ tự ưu tiên: **chưa chốt / chờ owner**) · socket dir: kiểm `$XDG_RUNTIME_DIR/cattinum` **không phải symlink** và **thuộc UID hiện tại** trước khi `chmod 0700`, sai một trong hai → `FAIL`, không chmod mù đồ người khác để lại · **mutant cấy vào chứng các row cắn** |
| Bootstrap + session entry | dry-run default · sandboxed `--apply` · manifest · conflict guard · `rollback.sh` đảo được · session entry judged trong một `$HOME` fabricated (**greeter: chưa chốt / chờ owner**, đừng đoán đường dẫn entries) · plan inert · apply byte-stable · foreign content bị từ mà **không ghi gì** · undo exact · handoff tới tận `start-hyprland -- --config` · tự upgrade output cũ của nó, file hand-made vẫn bị từ · **một fake `sudo` trên `PATH` không bao giờ được gọi** — đó là cách luật đó tự chứng minh |

**Binary groups khi audit gate** (lấy từ đúng lệnh spec gọi, không bịa thêm) — **bắt buộc, thiếu là `FAIL` chứ không `SKIP`:** `bash` · `git` · `cargo` · `mktemp` · `chmod` · `grep` · `sed` · `awk` · `find` · `sort` · `wc` · `printf` · `command -v` (builtin), cộng tool mà **row gate cần chính số đo** của nó (`playerctl`, `wpctl`, `brightnessctl` — đứng ở vị trí bind key thì chỉ là no-op im lặng). Bộ chính xác tooling gate tự dùng (`jq` parse NDJSON, `python3` assert JSON): **chưa chốt / chờ owner** — ghi vào task doc T001 sau khi viết xong scanner, đừng copy nguyên hàng này vào code. **Host-only optional, thiếu là `SKIP` đúng luật:** `ghostty` · `starship` · `fastfetch` · Hyprland · `qmllint` · `fc-list` · QuickShell installed · mọi probe cần session sống. **`cargo` không nằm trong nhóm optional:** người cài là **owner** (cài system dependency là owner-run, §7; Rust toolchain thuộc cùng named yes đó, §1). Trước **T003**, row Rust in `SKIP (T003 chưa DONE)` — lý do không đánh giá là ô `Status` của chính row đó trong registry, không phải thiếu tool, nên runner sạch chưa `cargo` vẫn ra `GATE: PASS` hợp lệ ở hai row skeleton. Từ **T003** trở đi `cargo` thiếu = **`FAIL`**, vì `cargo` không có dòng trong bảng `Applies when` ở trên và thêm nó vào danh sách đóng đó là quyết định cần owner chốt (**chưa chốt / chờ owner**). Bỏ nhầm nhóm optional khỏi `PATH` rồi mong `FAIL` là hiểu sai gate; bỏ nhầm `bash`/`git`/`cargo` mà ra `SKIP` mới là bug phải bắt. Failure mode cần né: artifact thiếu in `SKIP` thay vì `FAIL` → gate báo green trong khi cả một luồng handoff chưa từng được đo, output vẫn dễ thương, exit vẫn 0.

**Skill routing** (chỗ duy nhất `AGENTS.md` có nội dung ngoài pointer; tuỳ chọn — thiếu skill thì làm thủ công theo §5, đừng cài gì thêm): `*.rs` / `Cargo.toml` → `rust-quality`, guard: repo gate là verdict, không bare `clippy --fix` / `--all-features` · `*.qml` → **no skill installed cho stack này — nói rõ vậy, không thay bằng skill của stack khác; match APIs với QuickShell 0.3.2 mà thôi** · `hypr/**/*.lua` + `scripts/*.sh` → **no skill**, read-only probes, không mutate session sống · generated theme files → đổi generator rồi regenerate · **README + spec này thắng mọi skill**.

## §6 Roadmap, registry, docs

**Docs map — file phải viết và chủ sở hữu.**

| Path | Owns | Task |
|---|---|---|
| `docs/SPEC.md` · `README.md` · `AGENTS.md` · `CONTRIBUTING.md` · `LICENSE` · `SECURITY.md` · `.editorconfig` · `docs/HOUSE_RULES.md` · `docs/TASKS.md` · `docs/tasks/` · `docs/isolation-and-testing.md` · `.github/workflows/gate.yml` | spec gốc owner-facing · operative rules + licence section · pointer + routing (shape block 7 dòng vibe) · trình tự branch/PR · All Rights Reserved · đường báo lỗi cho repo public · một formatter config cho mọi editor · bản chép nguyên văn `HOUSE_RULES_VIBE.md` v1.12 · registry bốn cột `ID`, `Task`, `Status`, `Notes/PR`, nguồn duy nhất của `Status` mà §5 đọc · task doc cho việc nhiều bước (tuỳ chọn) · collision map + isolated testing + rollback · CI chạy gate, không `--live`, tôn trọng exit ≠ 0 của `GATE: SKIP (pre-init)`, không lọc trigger cho required check (§2) | **T001** (README §Licence + ADR `0004` ở T002) |
| `docs/ipc-protocol.md` · `docs/adr/` | NDJSON socket contract — viết **trước khi widget nào tồn tại** · ADR `0001`–`0003` + `0006` · ADR `0004` · ADR `0005` | T006 · T005 · T002 · T016 |
| `docs/architecture.md` · `docs/keybinds.md` · `docs/benchmarks.md` | Principles · Lua not `.conf` · tree · generated targets · toggle không re-login · terminal trio · daemon + shutdown model · install location · module ownership · crate-name safeguard · aesthetic spec · keybinding reference bản user (**tiếng Việt**) · idle RAM/CPU/iGPU baseline vs cattinum | T005 · T005 · T016 |

**Row chỉ đóng khi** gate ra **đúng chuỗi literal** ở cột "Đóng khi"; security check/hard gate của row đó đã chứng minh đỏ được. PR còn mở thì row để `DOING` + `PR #N`; merge xong **owner** lật `DONE` trên `main` (vibe §6 — không gate nào ép; agent không push `main`, L10 — ngoại lệ duy nhất là seed commit một lần của Bootstrap §1). Bảng dưới là thứ tự làm: ID tăng dần đúng theo phụ thuộc, và một row không được nhảy lên trước khi row phía trước nó đóng — thấy mình cần artifact của row phía sau thì dời row đó lên và đánh lại ID cho liền dãy (quy ước repo, không phải luật house), không nhảy số. **T013 xong mới được đụng máy** — áp cho mọi row từ **T014** trở đi. Thứ tự docs có ý nghĩa: **isolation → ipc-protocol → widgets**; đảo thì daemon và shell khớp nhau bằng thử-và-sai thay vì bằng hợp đồng, nên **T006** là bước rẻ nhất và đáng giá nhất của roadmap.

| ID | Việc | Đóng khi |
|---|---|---|
| T001 | skeleton (gồm `LICENSE`, `SECURITY.md`, `.editorconfig` — thứ tự ở §1) + `tools/verify.sh` + `gate.yml`: ba trạng thái `PASS`/`FAIL`/`SKIP (reason)`, `SKIP (<Tnnn> chưa DONE)` keyed theo ID row, injected-leak self-test, audit tối thiểu | `bash tools/verify.sh` → `GATE: PASS (<a> pass, <s> skip)`, row self-test PASS, Rust `SKIP (T003 chưa DONE)` |
| T002 | README §Licence + ADR `0004` — **PR riêng, base `main`** (quy ước repo: một hàng = một PR, §4); `LICENSE` đã hạ ở skeleton T001, row này không tạo lại file đó | `bash tools/verify.sh` → row licence PASS, `LICENSE` mở đầu `All Rights Reserved`, dòng dưới `## Licence` trong README khớp câu đó (§7) |
| T003 | `theme/catppuccin-mocha.toml` + `core/Cargo.toml` + `core/Cargo.lock` (`cargo generate-lockfile --manifest-path core/Cargo.toml` một lần, yes ở prompt seed §8) + `core/src/main.rs` + `core/src/render.rs` + `hypr/config/**` modular, 2 profile | `theme render` 2 lần `byte-identical`; `theme check` exit `4` khi tree stale |
| T004 | `terminal/ghostty/`, `terminal/starship.toml`, `terminal/fastfetch/` + font tiếng Việt | `bash tools/verify.sh` → row terminal trio `PASS` hoặc `SKIP` per-tool theo chín nhóm §5 |
| T005 | `docs/architecture.md`, `docs/keybinds.md` (tiếng Việt), ADR `0001`–`0003` + `0006` | `bash tools/verify.sh` → row docs map `PASS`, bốn ADR của row này có trên đĩa |
| T006 | `docs/ipc-protocol.md` (viết trước widget) + daemon `core/` | `… -- daemon --stdout` → snapshot + reply + error codes, **no process left** |
| T007 | `scripts/start-session.sh` | row launcher handoff `PASS` trong sandbox: env + pidfile + `hypr.sig` |
| T008 | `quickshell/bar/Bar.qml`, `osd/Osd.qml` (**`controlcenter/ControlCentre.qml` chỉ hạ khi row của nó được mở — xem §8**) | `bash tools/verify.sh` → rows OSD sources, QML parameters, view clauses `PASS` |
| T009 | `quickshell/services/CoreClient.qml` | row IPC client `PASS` — frame khớp `docs/ipc-protocol.md`, không tự định nghĩa lại |
| T010 | `quickshell/state/Ui.qml` | gate đếm `PASS` với đúng **một** caller `Ui.showOsd` |
| T011 | `quickshell/notifications/Notifications.qml` + D-Bus listener | row notification claim `PASS`; tên interface grep được, ghi ở task doc |
| T012 | `scripts/bootstrap.sh` + `scripts/rollback.sh` + manifest + conflict guard | dry-run không đổi gì; sandbox `--apply` → `rollback.sh` → `--status` sạch |
| T013 | audit gate semantics **đầy đủ** trên `tools/verify.sh` | bỏ từng binary bắt buộc khỏi `PATH` → `GATE: FAIL` exit 1, không có `SKIP` |
| T014 | `scripts/terminal.sh` | `bash scripts/terminal.sh` → ghostty mở với profile config active |
| T015 | `hypr/config/keybinds.lua` + `quickshell/osd/Osd.qml` | row OSD sources `PASS`; mọi `CATTINUM_*` trong docs đều có trong code |
| T016 | `core/src/telemetry.rs` + baseline `docs/benchmarks.md` | row telemetry `PASS`: sampler đọc `/proc` trong daemon, interval stop-responsive |
| T017 | `scripts/screenshot.sh` + bind `Print`, `SUPER+Print` | `bash scripts/screenshot.sh` thiếu `grim` → exit `3`, clipboard không bị đụng |
| T018 | autostart parity: `start-session.sh` + row autostart | stub bus → IM start **một** lần, socket dir `0700`, mutant ra `FAIL` |
| T019 | `scripts/set-wallpaper.sh` + `quickshell/wallpaper/Wallpaper.qml` | `set <file>` dry-run in path, không ghi; `--apply` → wallpaper có một writer |
| T020 | `quickshell/wallpaper/WallpaperPicker.qml` + `set-wallpaper.sh picker --apply` | `… picker --apply` → row picker `PASS`: candidates ghi trước, counter bump sau |
| T021 | `scripts/install-session-entry.sh` | `--apply` trên `$HOME` giả lập: plan inert → apply byte-stable → `--undo` exact |
| T022 | `scripts/toggle-profile.sh` + vòng đời `hypr.sig` | `bash scripts/toggle-profile.sh eco --apply` → reload khi sig khớp, từ chối khi lệch |
| T023 | `scripts/bench.sh` | `bash scripts/bench.sh --window 30` → in footprint vs baseline, read-only |

**Bẫy per-task — mỗi cái một dòng, evidence nằm ở task doc (L08):**

- T001 → `SKIP (<Tnnn> chưa DONE)` tới từ ô `Status` của row mà bước gate mang ID (§5), không từ việc file tồn tại; check Rust in `SKIP (T003 chưa DONE)`; phải tận mắt thấy `GATE: FAIL` exit 1 trên leak cấy vào và trên binary bắt buộc bị bỏ khỏi `PATH`.
- T004 → SKIP per-tool thuộc đúng chín nhóm §5, đừng tô SKIP thành PASS.
- T008 → mọi `delegate`/`model`/`highlight` phải nằm **trong một view**: clause đặt trên object khác abort toàn bộ config load, session là màn đen, còn `qmllint` thì im lặng; brightness **primes trước khi** flash. `CoreClient.qml`, `Ui.qml`, `Notifications.qml` và launcher có nhà riêng ở T009, T010, T011, T007 — đừng gom vào một PR "shell UI".
- T012 → conflict guard phải cắn, manifest đủ cặp source→dest, `--apply` hai lần không hỏng; `rollback.sh` ≠ `git checkout main -- paths` (không xoá file mới).
- T015 → OSD bind theo **device**, không theo key; QuickShell 0.3.2 không có global-shortcut API nên bind đi qua Hyprland binding gọi script.
- T013 → SKIP đúng chín nhóm; `SKIP (<Tnnn> chưa DONE)` phải nêu đúng ID row, `FAIL` thắng mọi thứ — không bao giờ có chữ xanh che một FAIL.
- T016 → sampler sống **trong daemon** (ADR 0005); D-Bus read ở source shell (ADR 0003), không qua IPC; harness `seq`/`sleep` hữu hạn, không viết thành `while true`.
- T017 → `grim - \| wl-copy` đưa stdin rỗng cho clipboard và báo exit code của `wl-copy`; Print cố ý không `{ locked = true }`; exit runtime phải khác `3`.
- T018 → IM start đúng **một** lần, detect theo env, spec không chốt fcitx5/ibus; socket dir owner-only **sau khi** kiểm không phải symlink và thuộc UID hiện tại; pidfile tin bằng argv, không bằng `kill -0`; mutant chứng row cắn.
- T020 → candidates trước, counter sau, ghi atomic (temp + rename); counter cũ trên đĩa → ghi nhận lúc startup, không obey; workaround cho thiếu API, đừng nâng thành kiến trúc chung.
- T021 → fake `sudo` trên `PATH` không bao giờ bị gọi; probe **đếm số entries** trước khi tin, trùng entry là lỗi im lặng; foreign content bị từ mà không ghi gì; phần greeter tách sang dấu hiệu `--live`.
- T005 → docs chép lại spec thì mỗi đoạn phải cite § nguồn; ADR viết sau quyết định chỉ là biên bản; row docs map không được xanh nhờ row chưa `DONE` (§5).
- T009 → socket path resolve qua `env.rs`, không tự nối chuỗi; mỗi bên tự định nghĩa frame là quay lại thử-và-sai.
- T011 → listener claim name theo §5, hỏi `ListNames` trước và **nhường** khi name đã có chủ, không replace-owner; đoán tên interface = row xanh nhưng tính năng chết; để câm tới sau cutover hay giữ — §8.
- T007 → launcher đứng trước vì row gate "launcher handoff" mà **T008** đòi phải có trước; `CATTINUM_BACKLIGHT` resolve theo §0 note 3 (precheck env → 0 / 1 / ≥2 entry, xếp hạng `type`).
- T022 → sig do T007 tạo nên script chỉ đọc — hai chỗ cùng ghi một file là hai writer cho một fact; toggle không cần re-login; state ở `$XDG_STATE_HOME/cattinum/`.
- T014 → script nằm giữa terminal trio (T004) và keybind (T015) — không ai sở hữu thì key chết im lặng; `SUPER+Return` phải trỏ đúng file này.

| M | đạt khi | ý nghĩa |
|---|---|---|
| M1 | hết **T002** | `GATE: PASS` bắt đầu có nghĩa, gate đáng tin |
| M2 | hết **T005** | đổi một màu = sửa một file, regenerate |
| M3 | hết **T006** | daemon ⇄ shell khớp nhau bằng hợp đồng |
| M4 | hết **T011** | shell hiện ra thật, trong sandbox |
| M5 | hết **T013** | cutover được và đảo được trong một lệnh — lần đầu hợp lệ để đụng máy |
| M6 | hết **T023** | daily-drivable |

Milestone chỉ là mốc đọc được trên dãy ID, không phải một tầng tổ chức: không ai nhận "việc của M4", người ta nhận hàng đầu tiên chưa `DONE`.

**Definition of done.** Theo `docs/HOUSE_RULES.md` (vibe §6): PR xanh CI (đọc output thật), test failing-first cho behavior change, không secret/đường dẫn máy, không ngưỡng bịa, dep mới có một dòng trong PR — và row `DONE` chỉ sau merge: **owner** lật trên `main` với `PR #N`, gate không ép. Body PR bốn mục vibe: `## What changed` · `## Yellow-light choices made` · `## Risk / rollback / new deps` · `## Verified`. Cái riêng của repo: cột "Đóng khi" của từng row phải là chuỗi literal §5 in ra, và security check/hard gate của row phải chứng minh đỏ được (§5). Bẫy quy trình: bốn file `CoreClient.qml` / `Ui.qml` / `Notifications.qml` và launcher có nhà riêng ở T009, T010, T011, T007 — đừng gom vào một PR "shell UI"; picker và session entry có vẻ nhỏ, hay bị chồng thành chuỗi PR trên một feature branch — mỗi task một PR, base luôn `main`.

## §7 Cấm và an toàn máy thật

Dự án này chạy trên máy đang dùng hằng ngày, nên phần an toàn nặng hơn phần tính năng.

**Isolation.** Repo **độc lập**: không đọc, không import, không tham chiếu bất kỳ thứ gì ngoài tree của nó; không lấy một file từ cấu hình đang chạy (rice hiện tại, `$XDG_CONFIG_HOME/hypr`, ghostty/starship/fastfetch đang dùng); không ghi vào session sống — Hyprland, D-Bus, autostart, startup state. Config của cattinum **chỉ** được load bởi session đã adopt nó. Cái đang chạy owns `$XDG_CONFIG_HOME/hypr` → **đó chính là collision thật**; cattinum không symlink vào đó cho tới khi owner tự chạy `bootstrap.sh --apply`. Tới lúc adopt: shell **chưa được cài**, theo thiết kế; theme renderer và `toggle-profile.sh` chỉ ghi trong repo và `$XDG_STATE_HOME/cattinum/`.

**Tham khảo thị giác ngoài repo — chỉ nhìn, không chép.** Rice `umbriel-dots` (github.com/ooNyxoo/umbriel-dots) là mood board cho bar / OSD / wallpaper picker: lấy nhịp bố trí, khoảng cách, tỉ lệ chữ, rồi **bớt màu mè** xuống cho khớp Catppuccin Mocha và một desktop làm việc hằng ngày. Cấm chép file: repo đó **GPL-3.0-derived** (launcher + wallpaper picker port từ `dhrruvsharma/shell`, shader cộng đồng, font Audiowide / Titan One) trong khi cattinum là **All Rights Reserved** và licence của repo không có nhánh GPL nào — nên không shader, không wallpaper động, không font display, không port code, không `matugen`. Một dòng credit trong `README.md`. `qmllint` + `theme check` vẫn là hai máy duy nhất chấm giao diện; giống-ảnh là **Manual AC**, không phải dấu hiệu `DONE`.

**Read-only được phép** — đo hoặc resolve path, không phải lấy nội dung cấu hình: `/sys/class/backlight/*` · `fc-list` · **resolve** `$XDG_PICTURES_DIR` / `$XDG_CONFIG_HOME` / `$XDG_RUNTIME_DIR` / `$XDG_STATE_HOME` (lấy đường dẫn, không đọc file — đọc được chỉ là `…/cattinum/**` dưới mỗi biến đó) · baseline session đang chạy (`scripts/bench.sh` đo để có số so sánh) · `/proc/stat` · `/proc/meminfo` · `/proc/<pid>/cmdline`. **Kể cả read-only, cấm chạm `hypr/`, `ghostty/`, `starship/`, `fastfetch/` của rice đang chạy** — biến cho phép resolve path không phải giấy phép đọc nội dung. Thêm một nguồn đọc ngoài danh sách = **một dòng trong `docs/isolation-and-testing.md` trước khi code gọi nó**.

**Sau cutover thì chế độ ghi đổi, và phải khai lại.** Khi `bootstrap.sh --apply` đã link `hypr/` vào `$XDG_CONFIG_HOME/hypr`, repo **là** config sống: `theme render`, `toggle-profile.sh`, sửa `keybinds.lua` từ lúc đó ghi thẳng vào session đang chạy chứ không còn ghi trong repo. Kể từ row cutover: mọi lệnh ghi ra ngoài repo hay `$XDG_STATE_HOME/cattinum/` là **owner-run**, agent chỉ đề xuất; gate có row chặn writer nào chạm `$XDG_CONFIG_HOME/hypr` mà không đi qua manifest của owner; mỗi lần ghi in `bootstrap.sh --status` trước. Bảng "lệnh — ai chạy" ở dưới áp dụng cho **cả hai** trạng thái, không hết hiệu lực sau M5.

**Lệnh trong doc là đề xuất, owner chạy:** merge · xoá branch · `sudo` · cài package hay system dependency · `bootstrap.sh --apply` · `cargo build` khi chưa có named yes. Agent **được phép và bắt buộc** trong loop chuẩn: push **task branch của chính nó** và mở PR base `main`. Cấm là cấm đụng `main` và cấm phá lịch sử, không cấm đưa work lên remote. Ngoại lệ duy nhất, một lần: **khối Bootstrap §1** — prompt seed §8 là named yes tường minh của owner (`git init`, tạo repo public, seed commit `--allow-empty` + push `main`, thử bật branch protection; và `cargo generate-lockfile` ở T003). Ngoại lệ seed-commit một lần này đã ghi trong `HOUSE_RULES_VIBE.md` v1.12 (L10). `sudo` không bao giờ thuộc quyền agent — thiếu tool host là in lệnh cho owner tự chạy.

| Lệnh | Ai chạy |
|---|---|
| `bash scripts/bootstrap.sh` · `--status` | agent hoặc owner — in plan link, đổi **không** gì (dry-run default); `--status` read-only |
| `bash scripts/bootstrap.sh --apply` · `bash scripts/rollback.sh` | **chỉ owner** — symlink vào `$HOME` / undo đúng entry trong manifest |
| `bash scripts/install-session-entry.sh` · `--status` | plan + status, write nothing |
| `bash scripts/install-session-entry.sh --apply` · `--undo` | **owner** — launcher + staged entry + manifest, mọi ghi trong `$HOME`; dòng `sudo` in ra để owner tự chạy |
| `cargo build --release --manifest-path core/Cargo.toml` | sau named yes; `bootstrap.sh` từ chối khi thiếu binary → exit `3` |
| `cargo run --manifest-path core/Cargo.toml -- theme render` · `theme check` | agent trong sandbox — không chống session sống |
| `bash scripts/set-wallpaper.sh list` · `set <file>` · `picker [--apply]` | `list` read-only; không `--apply` thì dry-run, nói path mà không ghi |
| `bash scripts/toggle-profile.sh eco --apply` · `bash scripts/bench.sh --window 30` · `bash scripts/terminal.sh` · `bash tools/verify.sh` | owner / gate |

**`bootstrap.sh --apply`: refuse-all atomic trên mọi đích.** Preflight **toàn bộ** plan trước khi ghi bất cứ thứ gì; mỗi đích rơi vào đúng một nhãn: chưa tồn tại = `CREATE` · symlink mà `realpath(dest) == realpath(planned_src)` **đúng nguồn tương ứng** = `OK` (idempotent) · file / thư mục / symlink trỏ chỗ khác = `CONFLICT`. Có ≥1 `CONFLICT` → in **hết** danh sách lỗi rồi exit khác 0: không tạo symlink nào, không sửa manifest, không backup tự động — owner tự xử lý chỗ đụng rồi chạy lại. "Đã apply rồi" = mọi đích preflight ra `OK`; không dùng hash manifest làm tiêu chí. Symlink thư mục không merge được. Plan preflight là **đúng bảng dưới** — không dừng ở `hypr/`; row chưa có đích thì chưa vào plan, thêm nó đi kèm việc chốt đích. `theme/catppuccin-mocha.toml` và `docs/**` không symlink — ở lại trong repo; manifest ghi **từng cặp source→dest một**, dry-run phải in đủ bảng trước khi ai đó bấm `--apply`.

| Repo source | Đích | Chốt chưa |
|---|---|---|
| `hypr/` | `$XDG_CONFIG_HOME/hypr` | **đích đã chốt** — collision thật ở mục Isolation trên |
| `quickshell/` · `terminal/ghostty/` · `terminal/starship.toml` · `terminal/fastfetch/` | — | **chưa chốt / chờ owner** |

**Hai thứ khác nhau đều bị gọi là "rollback".** `scripts/rollback.sh` hoàn tác symlink theo manifest: gỡ đúng link mà branch này **thêm vào** `$HOME`, chỉ gỡ khi target hiện tại vẫn trỏ về trong repo, link đã bị trỏ chỗ khác thì bỏ qua, không đụng Git, không xoá mù. Ngược lại `git checkout main -- paths` **không xoá file mới** — tree sạch trên giấy trong khi work còn trên đĩa; rút một PR đã merge thì `git revert` theo commit hoặc xoá file tường minh. Hai cái không thay thế nhau. **Fixture chứng minh gate đỏ** tạo trong `tools/out/` hoặc thư mục tạm ngoài repo rồi bỏ đó — **không xoá file đã tracked**; luật đó chỉ áp cho nội dung đã nằm trong git index. Việc rotate rồi dọn history trên branch chưa merge là L17, không lặp lại ở đây.

**Licence: All Rights Reserved** — không MIT, không Apache. `LICENSE` mở đầu bằng `All Rights Reserved`; dòng dưới `## Licence` trong README phải có **từ đầu tiên** khớp dòng đầu `LICENSE`. Luật so khớp này **yếu hơn vẻ ngoài** — "all" match với gần như mọi câu, nên nó chỉ chứng minh hai file nói về cùng một thứ, không chứng minh nội dung licence. Biết vậy để đừng dựa vào nó.

## §8 Số còn mở

Không mục nào được suy diễn trước. Chạy xong thì ghi output thật vào task doc, giữ nguyên nhãn tới lúc đó. Một dòng sai thì nó **đổi spec**, không đổi cách đo — báo owner kèm output thật.

Mỗi dòng `chưa chốt / chờ owner` ở bảng dưới là một **mục mở** — ở lại bảng này của spec, **không** phải row trong `docs/TASKS.md` (registry chỉ có bốn cột `ID`, `Task`, `Status`, `Notes/PR` cho task) và không gate nào đọc bảng này. Kẻ trả lời là owner, không phải agent suy hộ — muốn bỏ một kiểm thì ghi lý do skip vào `exceptions` của `AGENTS.md`, im lặng không phải skip.

| Còn mở | Phải chạy gì | Nhãn |
|---|---|---|
| Minimum của hai hồ sơ `Profile:` chưa có chỗ chặn hết: `CLI / script` đòi real args + exit-code tests và smoke run trong shell sạch, `UI app (web / desktop)` đòi bundle report mà QML không có khái niệm bundle | thêm bước vào bảng rows §5 cùng commit, hoặc ghi **lý do skip** vào `AGENTS.md` — luật chung không cho một minimum im lặng biến mất | **chưa chốt / chờ owner** — mở 2027-01-01 |
| Cú pháp config Lua 0.57 (`hyprland.lua` + require/modular tree) · gesture 3-finger pinch → fullscreen hỗ trợ gốc | render config tối giản trong sandbox → chạy trong `$HOME` giả lập; bật gesture và quan sát dispatch | **`--verify-config` ĐÃ ĐO 2026-12-30**: máy target có `Hyprland 0.57.2`, `--help` liệt kê `--verify-config` ("Do not run Hyprland, only print if the config has any errors") và `--config FILE` / `-c FILE` → hai row gate cần cờ này dựng được. `start-hyprland` trên PATH là **binary**, không đọc được arg passthrough → `start-hyprland -- --config <path>` vẫn **chưa đo**, đo bằng cách chạy launch thật. Gesture: **chưa đo** |
| Tập API QuickShell 0.3.2 cho PipeWire / brightness / notifications · cách detect input method trên máy target | `qs --version` **ĐÃ ĐO 2026-12-30** = QuickShell 0.3.2 (Arch) → khớp pin §2. Còn lại: liệt kê type info installed, grep tên member thật · đọc env do session export | tập member: **chưa đo** / detect IM: **chưa đo** |
| `theme/catppuccin-mocha.toml` parse được bằng `toml = "0.8"` + `serde` derive như §2 · dung lượng `core/target/` | **ĐÃ ĐO 2026-12-30 (máy dev)**: `rustc 1.101.0` / `cargo 1.101.0` — `rust-version = "1.85"` là **MSRV sàn**, không phải version phải khớp, nên toolchain hiện tại hợp lệ, row "khớp toolchain" đóng được. `cargo info toml` → registry là **1.2.3+spec-1.1.0**: pin `0.8` vẫn resolve nhưng **lệch một major** so với registry — owner chọn giữ `0.8` hay nâng, ghi vào `AGENTS.md` cùng named yes, **đừng tự nâng im lặng** (§2). Còn lại: build thử parser tối giản · `du -sh` sau release build đầu | parser + dung lượng: **chưa đo** / hướng nâng `toml`: **chưa chốt / chờ owner** |
| `bench.sh`: window dài bao nhiêu, idle bao lâu thì ổn định, biến nào chọn process đích, và số lấy từ đâu (query daemon qua socket hay tự đọc `/proc`) | chạy thử trên sandbox; hướng chọn ghi task doc T023 | **chưa đo** / **chưa chốt / chờ owner** |
| Hướng terminal trio: generated target hay indirection lúc chạy | T004 chốt, ghi task doc | **chưa chốt / chờ owner** |
| `wallpaper-candidates`: format dòng và dòng phân cách chịu được khoảng trắng/newline, giá trị khởi tạo `picker`, hành vi lần tạo đầu lúc shell đang chạy, thư mục ảnh rỗng, extension chấp nhận, path ngoài `$XDG_PICTURES_DIR` | newline-delimited plain path vỡ với filename chứa newline; JSON/NUL chưa ai chọn | **chưa chốt / chờ owner** |
| Key màu flat của `Theme.qml` cho `SUPER+SHIFT+W` (`base`? `mantle`?) | grep `theme/catppuccin-mocha.toml` trước khi code | **chưa chốt / chờ owner** |
| `screenshot.sh`: exit code khi `grim` có cài nhưng lỗi runtime (no compositor, permission, disk đầy) · hành vi khi `$XDG_PICTURES_DIR` chưa set | đo trong sandbox; exit runtime phải **khác** 3 | **chưa chốt / chờ owner** |
| `signal-hook` bắt SIGTERM/SIGINT (không phải `std`) · signal làm `poll()` trả `EINTR` để thức dậy, không self-pipe · daemon chết để lại `core.sock` stale: một `connect` probe phân biệt sống/xác, start sau chiếm tên · threading size / channel type / timeout | thử trong `core/`, ba mục đầu chốt ở **T006** (ADR 0007) | ba mục đầu: **đã chốt**; cái còn lại: **chưa đo** — loop một luồng nên chưa có thread lẫn channel để cho số |
| Tên D-Bus interface/service shell claim cho notifications · greeter thật (SDDM / GDM / khác) và nơi nó list entries | grep + API probe trên máy target · probe **đếm số entries**; "greeter list entry" không phải tiêu chí chứng minh được khi greeter chưa chốt → tách thành dấu hiệu `--live`, row gate chỉ chấm phần sandbox | **chưa chốt / chờ owner** |
| Thứ tự ưu tiên `release` / `debug` khi resolve binary theo tên · bộ tooling gate tự dùng (`jq`, `python3`) | T018 chốt · chốt sau khi viết scanner, ghi task doc T001 | **chưa chốt / chờ owner** |
| `quickshell/controlcenter/ControlCentre.qml`: chưa có keybind nào mở nó và chưa có row gate nào chấm nó | chốt bind (lối mở tự nhiên nhất là một dòng trong `hypr/config/keybinds.lua` ở **T015**) + thêm row gate, hoặc cắt file khỏi §3 và khỏi tree | **chưa chốt / chờ owner** — chưa có ai gọi — owner trả lời trước khi row T008 mở, T008 không được xanh nhờ một file chưa ai gọi |
| T011 "nhường name": listener notifications chưa có ai đọc, nên để câm tới sau cutover | xác nhận có consumer thật trước khi mở row; tên interface vẫn chưa đo | **chưa chốt / chờ owner** — chưa có ai gọi — owner chốt giữ hay cắt trước khi mở row |
| daemon Rust + NDJSON bus hiện chỉ nuôi một bar CPU/RAM | liệt kê consumer thật của bus trong `docs/ipc-protocol.md` trước khi widget nào khác mở ra | **chưa chốt / chờ owner** — chưa có ai gọi — owner chốt giữ hay cắt trước khi mở row |

**Prompt seed cho agent mới:** owner tạo folder repo, chép file này vào `docs/SPEC.md`, rồi gõ: `Đọc hết docs/SPEC.md rồi làm theo §1. Tôi đồng ý chạy Bootstrap một lần: git init, tạo repo public trên GitHub, seed commit --allow-empty + push main, thử bật branch protection; và đồng ý chạy cargo generate-lockfile --manifest-path core/Cargo.toml một lần ngay sau khi T003 dựng manifest.` — repo chưa bootstrap thì khối Bootstrap §1 là việc đầu tiên; câu "Tôi đồng ý…" là named yes tường minh của owner cho đúng các bước đó, không mở rộng sang task nào khác.
