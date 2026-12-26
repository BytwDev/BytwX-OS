# BytwX-OS

Build ISO BytwX 0.2 — remaster từ Linux Mint 27 “Adrien” XFCE, chạy trên GitHub Actions, không cần server riêng.

## Cấu trúc

```text
BytwX-OS/
├── scripts/
│   ├── build.sh          # giải nén squashfs, chép Desktop/overlay, đóng gói ISO (UEFI + BIOS)
│   ├── customize.sh      # chạy trong chroot: branding, gói APT, .deb BytwX, zram, UFW, tiếng Việt…
│   └── fetch-custom-debs.sh  # tải .deb từ Release BytwX-Packages
├── config/
│   ├── os.env            # tên OS, phiên bản, URL + SHA256 ISO gốc
│   ├── packages-add.txt / -remove.txt / -optional.txt
├── overlay/etc/          # sysctl, udev, systemd drop-in, fontconfig…
└── releases/             # nội dung Release (bắt buộc có releases/v<OS_VERSION>.md trước khi đẩy tag)
```

## Build thủ công

```bash
# Build release (nén 15, xóa ISO gốc sau build)
BUILD_PROFILE=release DESKTOP_DIR=../BytwX-Desktop bash scripts/build.sh

# Build thử nhanh (nén 8, giữ ISO cache)
BUILD_PROFILE=dev DESKTOP_DIR=../BytwX-Desktop bash scripts/build.sh

# Smoke test QEMU (boot UEFI/bios, kiểm tra LightDM)
bash scripts/smoke-test.sh bytwx-0.2.5-xfce-amd64.iso uefi
```

Cần ISO gốc Mint 27 XFCE (URL + SHA256 trong `config/os.env`) và dung lượng trống ≥ 25 GB. ISO > 2 GB được `split -b 1900M` kèm `SHA256SUMS` và `GHEP-ISO.txt`.

## Giao diện & bản quyền nguồn (tải trên CI, không commit vào repo)

| Thành phần | Nguồn | Giấy phép |
|---|---|---|
| Theme GTK Fluent (`BytwX-Fluent-Light` mặc định / `BytwX-Fluent-Dark`) | `vinceliuice/Fluent-gtk-theme` | GPL-3.0 |
| Icon màu mặc định `Win11` / `Win11-dark` (bản sáng/tối) | `yeyushengfan258/Win11-icon-theme` | GPL-3.0 |
| Icon dự phòng `Fluent` / `Fluent-dark` | `vinceliuice/Fluent-icon-theme` | GPL-3.0 |
| Con trỏ `BytwX-White` (mặc định) / `BytwX-Black` | mẫu `.cur/.ani` do Bytw cung cấp, chuyển bằng `BytwX-Desktop/scripts/convert-cursors.py` | mẫu riêng của BytwX |
| Con trỏ dự phòng `Bibata-Modern-Ice` | có sẵn trong gói `mint-cursor-themes` của ISO Mint 27 (KHÔNG cài `bibata-cursor-theme` — xung đột file) | GPL-3.0 |
| Font `Be Vietnam Pro` / `JetBrains Mono` | Google Fonts (OFL) | OFL-1.1 |

Logo thương hiệu BytwX là **1 logo duy nhất (6 thanh lục giác)** với 2 bản: đen cho Light Mode,
trắng cho Dark Mode (`BytwX-Desktop/branding/logo/`). Icon app của BytwX trỏ tới icon chuẩn
có sẵn trong bộ Win11/Fluent (đã kiểm chứng tên), không tự vẽ SVG.

## Tái lập build (provenance)

- `config/sources.lock` **ghim nguồn**: commit `BytwX-Desktop`, commit 3 repo theme/icon
  (Fluent-gtk / Win11-icon / Fluent-icon) và Release `BytwX-Packages` chứa `.deb`.
- Workflow: checkout Desktop **đúng commit ghim**; `build.sh` clone theme/icon
  `--depth 1` rồi checkout đúng SHA — lệch là **DỪNG BUILD**.
- Mỗi build xuất **`build-manifest.json`** (commit OS/Desktop, Release Packages,
  SHA256SUMS, commit theme/icon, SHA256 font + ISO gốc, mức nén) — kèm Release/Artifact.
- **Tag `v*` đã phát hành là bất biến**: workflow chặn tag ≠ `v${OS_VERSION}` và
  **không ghi đè Release tồn tại** (muốn sửa lỗi → bump phiên bản + tag mới).

## Quy tắc

- **Tag bất biến**: Release đã tồn tại khi đẩy lại tag ⇒ CI DỪNG (không clobber).

- Đọc cấu hình từ `config/os.env`; không bịa URL/checksum.
- Gói `.deb` BytwX sau khi cài luôn `apt-mark hold`.
- Mọi mount chroot có `trap` unmount an toàn.
- Dọn dung lượng runner trước khi giải nén squashfs.
- Đẩy tag `v*` cần `releases/v<phiên-bản>.md` — thiếu là CI dừng.
