# BytwX — Checklist kiểm thử UI/UX runtime + bộ screenshot chuẩn

> Mục đích: bằng chứng giao diện THẬT trên máy ảo (config xanh không đủ — cần ảnh render).
> Môi trường: VirtualBox 2 vCPU / 2.5–3 GB RAM, màn hình 1920×1080, ISO BytwX mới nhất.
> Chụp màn hình: `xfce4-screenshooter -f -s ~/shots/ten-anh.png` (phím Print cũng được).
> Nơi lưu bằng chứng: `BytwX-Desktop/docs/screenshots/` (commit vào repo, đặt tên đúng bảng dưới).

## A. Boot + Desktop (chụp ngay khi Live boot)

| Ảnh cần chụp | Tên file | Điều kiện đạt |
|---|---|---|
| Plymouth boot | `01-plymouth.png` | Nền SÁNG + logo đen BytwX (không còn nền đen Mint) |
| Desktop sau login (Light) | `02-desktop-light.png` | Wallpaper sạch, taskbar, icon Win11, font Be Vietnam Pro |
| Desktop (Dark) | `03-desktop-dark.png` | Sau `bytwx-layout dark` — mọi thứ đảo theme đồng bộ |
| Cửa sổ app (Light/Dark) | `04-window-light.png`, `05-window-dark.png` | Bo góc 10px, shadow mềm, focus ring khi bấm Tab |

```bash
# Thao tác:
bytwx-layout status && bytwx-effects status
xfconf-query -c xsettings -p /Net/ThemeName      # BytwX-Fluent-Light
xfconf-query -c xsettings -p /Gtk/FontName       # Be Vietnam Pro 10
xfconf-query -c xsettings -p /Gtk/CursorThemeName# BytwX-White
```

## B. Taskbar Win 11

| Ảnh | Tên file | Điều kiện đạt |
|---|---|---|
| Taskbar Light | `06-taskbar-light.png` | Widgets góc trái, Start + ghim + tasklist GIỮA, systray + clock phải |
| Taskbar Dark | `07-taskbar-dark.png` | Chỉ báo gạch chân #68C9FF cho app đang mở |
| Docklike + preview | `08-docklike.png` | Indicator #68C9FF/#1A5FB4, hover hiện preview thumbnail |
| Taskbar ở 1366×768 | `09-taskbar-1366.png` | Đổi độ phân giải VM → không chật, không tràn, không mất clock |

```bash
# Thao tác: mở 3+ cửa sổ để thấy indicator; thử bytwx-layout win11 | docklike | traditional
```

## C. Menu Start (Whisker) — luồng hàng ngày

| Ảnh | Tên file | Điều kiện đạt |
|---|---|---|
| Menu mở (favorites) | `10-whisker-favorites.png` | Lưới icon 32px, app BytwX + hệ thống có icon Win11 đầy đủ |
| Gõ tìm kiếm "te" | `11-whisker-search.png` | Kết quả hiện ngay (Terminal, Text Editor…), phím mũi tên + Enter mở được |
| Cuộn danh sách dài | `12-whisker-all.png` | Ứng dụng phân loại rõ, không icon vỡ |

## D. Ứng dụng BytwX (nhất quán Sáng/Tối)

| Ảnh | Tên file | Điều kiện đạt |
|---|---|---|
| BytwX Settings (Center) | `13-center-light.png`, `14-center-dark.png` | 12 mục sidebar icon MÀU Win11; nền #f3f3f3 / #202020 |
| BytwX Security | `15-security-light.png`, `16-security-dark.png` | Thẻ #fbfbfb, nút chính #0067c0, log THU GỌN mặc định; 2 chỉ số Bảo mật/Phục hồi |
| BytwX Update | `17-update.png` | Mở lập tức (không khựng chờ mạng), banner reboot đúng lúc |
| Quét USB (3 trạng thái) | `18-usb-3states.png` | Sạch / phát hiện / **quét chưa đầy đủ** — không báo "sạch" khi DB lỗi |
| Thunar chọn dòng | `19-thunar-select.png` | Chọn dòng xanh NHẠT rgba(0,103,192,.12) — không xanh đặc chói |

## E. Nhất quán toolkit + HiDPI

| Ảnh | Tên file | Điều kiện đạt |
|---|---|---|
| App Qt (VLC/Celluloid) | `20-qt-app.png` | Theme theo GTK (QT_QPA_PLATFORMTHEME=gtk3) |
| App Electron (VS Code) | `21-electron-app.png` | Không "mỗi cửa sổ một phong cách" |
| Scale 125% | `22-hidpi-125.png` | Chữ không vỡ, không tràn; trong Settings có đường tăng cỡ chữ dễ tìm |
| Con trỏ resize | `23-cursor-resize.png` | Kéo cạnh/góc cửa sổ → con trỏ BytwX (không con trỏ vàng/đen cũ) |

## F. Login + Đóng gói

| Ảnh | Tên file | Điều kiện đạt |
|---|---|---|
| Slick-greeter | `24-login.png` | Wallpaper + logo nổi trên 16:9; 16:10 cũng kiểm tra |
| Slide trình cài | `25-installer-slide.png` | Slide BytwX tiếng Việt, không còn "Linux Mint"/logo lm |
| Desktop SAU CÀI | `26-installed-desktop.png` | Không còn lối tắt "Cài đặt BytwX"; ~/ có Tải về/Tài liệu/Ảnh/Video |

## Quyết định đang chờ Bytw chốt

- [ ] **Taskbar Light Mode**: giữ nền SÁNG mờ (hiện tại — theo spec Light Mode ban đầu)
  hay chuyển về nền TỐI làm brand element (khuyến nghị của audit)? Test cả 2: đổi
  `background-rgba` trong `bytwx-layout` panel_bg rồi chụp `06/07` so sánh.
- [ ] **Login ẩn danh sách user**: giữ ẩn (bảo mật) + hướng dẫn gõ username ở firstboot,
  hay hiện danh sách? (đề xuất: giữ ẩn, thêm 1 dòng hướng dẫn trong slide cài đặt)
- [ ] **Preset mặc định cho máy thật**: smooth (hiện tại qua auto-detect) hay để light?
