# BytwX — Third-Party Notices

Danh sách các thành phần bên thứ ba được sử dụng trong BytwX, kèm nguồn, giấy phép
và điều khoản sử dụng. BytwX là bản remaster từ Linux Mint 27 "Adrien" XFCE.

## Nền tảng

| Thành phần | Nguồn | Giấy phép | Ghi chú |
|---|---|---|---|
| Linux Mint 27 "Adrien" XFCE | `pub.linuxmint.io/stable/27/` | GPL và nhiều license thành phần | Base OS — BytwX là remaster, không phải sản phẩm chính thức của Linux Mint |
| Ubuntu 26.04 LTS (resolute) | `archive.ubuntu.com` | Nhiều license thành phần | Nền dưới Mint |
| Xfce 4.20 | `xfce.org` | GPL-2.0+ / LGPL-2.1+ | Desktop environment |
| Linux kernel 7.0 | `kernel.org` | GPL-2.0 | Kernel mặc định |

## Theme & Icon

| Thành phần | Nguồn | Giấy phép | Cách dùng |
|---|---|---|---|
| Fluent GTK Theme | `github.com/vinceliuice/Fluent-gtk-theme` | GPL-3.0 | Build `BytwX-Fluent-Light` (mặc định) + `BytwX-Fluent-Dark`; ghim commit trong `sources.lock` |
| Win11 Icon Theme | `github.com/yeyushengfan258/Win11-icon-theme` | GPL-3.0 | Icon màu mặc định `Win11` (sáng) / `Win11-dark` (tối); ghim commit |
| Fluent Icon Theme | `github.com/vinceliuice/Fluent-icon-theme` | GPL-3.0 | Icon dự phòng `Fluent` / `Fluent-dark` |
| BytwX Icon Overlay | `BytwX-Desktop/icons/BytwX|BytwX-dark` | GPL-3.0 (cùng dự án) | Badge app `bytwx-*` — sinh tham số `gen-app-icons.py` |
| Bibata cursor | `mint-cursor-themes` (trong ISO Mint 27) | GPL-3.0 | Dự phòng con trỏ; **KHÔNG cài** `bibata-cursor-theme` (xung đột file) |

## Font

| Font | Nguồn | Giấy phép |
|---|---|---|
| Be Vietnam Pro | `fonts.google.com/specimen/Be+Vietnam+Pro` / `github.com/google/fonts` | SIL OFL 1.1 |
| JetBrains Mono | gói APT `fonts-jetbrains-mono` | SIL OFL 1.1 |
| Noto Color Emoji | gói APT `fonts-noto-color-emoji` | OFL / Apache |

## Phần mềm hệ thống (gói APT trong ISO)

| Gói | Vai trò | Giấy phép |
|---|---|---|
| clamav, clamav-freshclam | Quét virus | GPL-2.0+ |
| ufw | Tường lửa | GPL-3.0 |
| apparmor | Mandatory Access Control | LGPL-2.1 |
| timeshift | Snapshot khôi phục | GPL-3.0 |
| zram-tools | Swap nén RAM | GPL-2.0 |
| earlyoom | Chống treo khi hết RAM | MIT |
| fcitx5, fcitx5-unikey | Bộ gõ tiếng Việt | GPL-2.0+ |
| power-profiles-daemon | Quản lý nguồn | GPL-3.0 |
| picom | Compositor | MIT / MPL-2.0 |
| fwupd | Cập nhật firmware | LGPL-2.1+ |
| minisign | Ký Release | ISC |
| flatpak | Ứng dụng sandbox | LGPL-2.1+ |

## Trình cài đặt & Desktop

| Thành phần | Nguồn | Giấy phép |
|---|---|---|
| live-installer | Mint upstream (trong ISO gốc) | GPL-3.0 |
| LightDM + slick-greeter | Mint upstream | GPL-3.0 |
| xfwm4 | Xfce upstream | GPL-2.0+ |
| Thunar | Xfce upstream | GPL-2.0+ |
| Whisker Menu | xfce4-whiskermenu-plugin | GPL-2.0+ |

## Tài nguyên BytwX (tự tạo)

| Tài nguyên | Nguồn | Giấy phép |
|---|---|---|
| Logo BytwX (6 thanh lục giác) | Tự thiết kế — `BytwX-Desktop/branding/logo/` | GPL-3.0 (cùng dự án) |
| Wallpaper | Tự tạo — `BytwX-Desktop/wallpaper/` | GPL-3.0 (cùng dự án) |
| Boot splash | PIL composite từ logo — `BytwX-Desktop/branding/` | GPL-3.0 (cùng dự án) |
| Con trỏ BytwX-White/Black | Mẫu `.cur/.ani` do Bytw cung cấp, chuyển bằng `convert-cursors.py` | GPL-3.0 (cùng dự án) |
| Icon overlay bytwx-* | Sinh tham số — `BytwX-Desktop/scripts/gen-app-icons.py` | GPL-3.0 (cùng dự án) |
| Mã nguồn BytwX | `BytwX-Tools/`, `BytwX-Packages/` | GPL-3.0 |

## Tuân thủ GPL khi phân phối ISO

1. **Giữ thông báo bản quyền**: file này + `LICENSE` + `debian/copyright` đi kèm ISO.
2. **Cung cấp mã nguồn**: mã nguồn BytwX public trên GitHub; mã nguồn các thành phần
   upstream có sẵn qua APT/repo chính thức.
3. **Không dùng tên/logo Mint**: BytwX là nhận diện riêng; các tham chiếu Mint còn sót
   chỉ để ghi nhận nguồn gốc (vd `ID_LIKE=ubuntu debian`).
4. **Không dùng tài nguyên độc quyền Windows**: icon overlay BytwX và cursor BytwX-White
   do Bytw tự cung cấp, không trích xuất từ Windows.

## Thay đổi so với upstream

| Thành phần | Thay đổi | Vị trí |
|---|---|---|
| Fluent GTK Theme | Thêm bảng màu BytwX vào cuối gtk.css | `customize.sh` mục 4a-2 |
| Win11 Icon Theme | Thêm badge app bytwx-* vào overlay riêng (không sửa theme gốc) | `icons/BytwX/` |
| Linux Mint ISO | Rebrand: os-release, plymouth, slideshow, branding | `build.sh` + `customize.sh` |
