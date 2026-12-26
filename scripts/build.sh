#!/usr/bin/env bash
# language: bash · file: scripts/build.sh · target: GitHub Actions (ubuntu-latest) hoặc Linux cục bộ
# BytwX ISO builder (v0.2) — remaster từ ISO gốc:
#   tải ISO Mint -> giải nén -> chroot customize.sh -> nén lại squashfs -> đóng gói ISO.
# Chạy: bash scripts/build.sh   (cần sudo nếu không chạy bằng root)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$REPO_ROOT"

log() { echo "[bytwx] $*"; }
die() { echo "[bytwx][LỖI] $*" >&2; exit 1; }
warn() { echo "[bytwx][CẢNH BÁO] $*" >&2; }

# ---------- 0. Cấu hình ----------
# shellcheck source=/dev/null
# Lưu biến môi trường đã truyền VÀO TRƯỚC khi source os.env —
# không cho file config ghi đè BUILD_PROFILE/SQUASHFS_COMP_LEVEL từ CI/env.
_SAVED_BUILD_PROFILE="${BUILD_PROFILE:-}"
_SAVED_COMP_LEVEL="${SQUASHFS_COMP_LEVEL:-}"
source config/os.env
# Khôi phục: env > file config
[ -n "$_SAVED_BUILD_PROFILE" ] && BUILD_PROFILE="$_SAVED_BUILD_PROFILE"
[ -n "$_SAVED_COMP_LEVEL" ] && SQUASHFS_COMP_LEVEL="$_SAVED_COMP_LEVEL"
: "${OS_NAME:?Thiếu OS_NAME trong config/os.env}"
: "${OS_ID:?Thiếu OS_ID trong config/os.env}"
: "${OS_VERSION:?Thiếu OS_VERSION trong config/os.env}"
: "${BASE_ISO_URL:?Thiếu BASE_ISO_URL (URL ISO gốc) — xem config/os.env}"
BASE_SHA256="${BASE_SHA256:-}"

WORK="${WORK_DIR:-$REPO_ROOT/work}"
ISO_DIR="$WORK/iso"      # cây thư mục ISO gốc (đã giải nén)
ROOTFS="$WORK/rootfs"    # squashfs đã bung — nơi chạy chroot
OUT="$WORK/out"          # ISO thành phẩm + phần chia nhỏ + checksum
BASE_ISO="$WORK/base.iso"
rm -rf "$OUT"; mkdir -p "$WORK" "$OUT"

SUDO=""
if [ "$(id -u)" != 0 ] && command -v sudo >/dev/null 2>&1; then SUDO="sudo"; fi

# ---------- 1. Công cụ cần thiết ----------
MISSING=()
for t in xorriso unsquashfs rsync wget aria2c; do
  command -v "$t" >/dev/null 2>&1 || MISSING+=("$t")
done
if [ "${#MISSING[@]}" -gt 0 ]; then
  log "Cài công cụ còn thiếu: ${MISSING[*]}"
  $SUDO apt-get update -y
  $SUDO apt-get install -y xorriso squashfs-tools rsync wget aria2
fi

# ---------- 2. Tải ISO gốc ----------
ISO_BASENAME="$(basename "$BASE_ISO_URL")"
if [ -s "$BASE_ISO" ]; then
  log "Dùng lại ISO đã tải ở lần chạy trước: $BASE_ISO"
else
  log "Tải ISO gốc (~3.1 GB): $BASE_ISO_URL"
  if command -v aria2c >/dev/null 2>&1; then
    # 8 kết nối song song: ~1-1.5 phút thay vì ~4.5 phút của wget 1 luồng
    aria2c -x8 -s8 -c --console-log-level=warn --summary-interval=0 \
      -d "$WORK" -o "$(basename "$BASE_ISO")" "$BASE_ISO_URL" \
      || { log "aria2c lỗi — dọn file dở và quay lại wget"
           rm -f "$BASE_ISO" "$BASE_ISO.aria2"
           wget -c --progress=dot:giga -O "$BASE_ISO" "$BASE_ISO_URL"; }
  else
    wget -c --progress=dot:giga -O "$BASE_ISO" "$BASE_ISO_URL"
  fi
fi

# ---------- 3. Xác minh SHA256 (không bao giờ bỏ qua) ----------
log "Xác minh checksum của ISO gốc..."
EXPECTED=""
if [ -n "$BASE_SHA256" ]; then
  EXPECTED="$BASE_SHA256"
else
  # Linux Mint công bố file checksum ngay trong cùng thư mục với ISO
  SUMS_FILE="$WORK/sha256sums-upstream"
  if wget -q -O "$SUMS_FILE" "$(dirname "$BASE_ISO_URL")/sha256sums" \
     || wget -q -O "$SUMS_FILE" "$(dirname "$BASE_ISO_URL")/SHA256SUMS" \
     || wget -q -O "$SUMS_FILE" "$(dirname "$BASE_ISO_URL")/sha256sum.txt"; then
    EXPECTED="$(awk -v f="$ISO_BASENAME" 'tolower($2)==tolower(f) || $2=="*"f {print $1; exit}' "$SUMS_FILE")"
  fi
fi
[ -n "$EXPECTED" ] || die "Không xác minh được checksum (không có BASE_SHA256 và không tải được file checksum từ thư mục ISO). Hãy điền BASE_SHA256 trong config/os.env."
ACTUAL="$(sha256sum "$BASE_ISO" | awk '{print $1}')"
[ "$ACTUAL" = "$(echo "$EXPECTED" | tr 'A-Z' 'a-z')" ] || die "SHA256 KHÔNG khớp! ISO tải về hỏng hoặc sai nguồn. Xem: $WORK/sha256sums-upstream"
log "Checksum khớp: $ACTUAL"

# ---------- 4. Giải nén ISO ----------
log "Giải nén ISO vào $ISO_DIR ..."
# sudo: nếu còn rác từ lần chạy trước (file/dir gốc ISO là read-only) thì user thường không xóa được
$SUDO rm -rf "$ISO_DIR"; mkdir -p "$ISO_DIR"
xorriso -osirrox on -indev "$BASE_ISO" -extract / "$ISO_DIR" > "$WORK/extract.log" 2>&1 \
  || { tail -20 "$WORK/extract.log"; die "Giải nén ISO thất bại — xem work/extract.log"; }
[ -f "$ISO_DIR/casper/filesystem.squashfs" ] || die "Thiếu casper/filesystem.squashfs — cấu trúc ISO gốc không như kỳ vọng."

# ---------- 4b. Branding menu boot (GRUB + ISOLINUX) ----------
# CHỈ sửa các dòng TIÊU ĐỀ menu (menuentry/submenu/menu label/menu title/label).
# KHÔNG đụng dòng tìm volume label (`search --label ...`) hay tham số kernel (`append ...`)
# vì volume label của ISO vẫn giữ nguyên của Mint (đổi label dễ làm gãy boot).
# Runtime v0.2.5: bộ lọc địa chỉ dòng (menuentry/label…) trượt nhãn của Mint —
# giờ thay TOÀN CỤC trong file cfg (các cụm này chỉ là chữ brand, không đụng cú pháp),
# cụm dài trước cụm ngắn để không sót phần đuôi (vd "Linux Mint 27 Xfce 64-bit").
brand_boot_cfg() {
  local f="$1" changed
  $SUDO chmod u+w "$f" 2>/dev/null || true
  changed=$($SUDO sed -i -E \
    -e 's/Welcome to Linux Mint 27 Xfce 64-bit/Welcome to BytwX '"${OS_VERSION}"' Xfce 64-bit/g' \
    -e 's/Start Linux Mint 27 Xfce/Start BytwX '"${OS_VERSION}"' Xfce/g' \
    -e 's/Linux Mint 27 "Adrien"/BytwX '"${OS_VERSION}"'/g' \
    -e 's/Linux Mint 27 Xfce/BytwX '"${OS_VERSION}"' Xfce/g' \
    -e 's/Linux Mint 27/BytwX '"${OS_VERSION}"'/g' \
    -e 's/Start Linux Mint/Start BytwX '"${OS_VERSION}"'/g' \
    -e 's/Welcome to Linux Mint/Welcome to BytwX/g' \
    "$f" 2>/dev/null && echo ok || echo fail)
  [ "$changed" = "ok" ] || warn "Không sửa được chữ brand trong $f (quyền đọc/ghi?)"
}
BOOT_BRANDED=0
while IFS= read -r -d '' f; do
  brand_boot_cfg "$f"
  BOOT_BRANDED=$((BOOT_BRANDED + 1))
done < <(find "$ISO_DIR" -type f \( -name 'grub.cfg' -o -name 'isolinux.cfg' -o -name 'txt.cfg' -o -name 'menu.cfg' -o -name 'stdmenu.cfg' -o -name 'prompt.cfg' \) -print0 2>/dev/null)
log "Đã đổi tiêu đề menu boot thành 'Start BytwX ${OS_VERSION}...' trong ${BOOT_BRANDED} file cấu hình GRUB/ISOLINUX"

# 4b-2) Ảnh nền menu boot: nền tối + logo BytwX trắng (ISOLINUX vesamenu 640x480 + GRUB theme 800x600)
if [ -n "${DESKTOP_DIR:-}" ] && [ -s "$DESKTOP_DIR/branding/bytwx-boot-splash.png" ] \
   && [ -s "$DESKTOP_DIR/branding/bytwx-boot-splash-grub.png" ]; then
  if [ -f "$ISO_DIR/isolinux/splash.png" ]; then
    $SUDO install -m 0644 "$DESKTOP_DIR/branding/bytwx-boot-splash.png" "$ISO_DIR/isolinux/splash.png"
    log "Đã thay nền menu ISOLINUX bằng ảnh BytwX (nền tối + logo trắng)"
  fi
  if [ -d "$ISO_DIR/boot/grub" ]; then
    $SUDO install -m 0644 "$DESKTOP_DIR/branding/bytwx-boot-splash-grub.png" "$ISO_DIR/boot/grub/splash.png"
    GRUB_THEME_TXT="$ISO_DIR/boot/grub/live-theme/theme.txt"
    if [ -f "$GRUB_THEME_TXT" ]; then
      $SUDO chmod u+w "$GRUB_THEME_TXT" 2>/dev/null || true
      $SUDO sed -i -E \
        -e 's/^title-text:.*/title-text: "BytwX '"${OS_VERSION}"' - Live Boot Menu"/' \
        -e 's/^title-color:.*/title-color: "#f3f3f3"/' \
        -e 's/^([[:space:]]*selected_item_color[[:space:]]*=[[:space:]]*).*/\1"#60cdff"/' \
        -e 's/^([[:space:]]*fg_color[[:space:]]*=[[:space:]]*).*/\1"#60cdff"/' \
        "$GRUB_THEME_TXT" 2>/dev/null || true
    fi
    log "Đã thêm nền GRUB + tiêu đề BytwX (logo trắng trên nền tối)"
  fi
else
  log "CẢNH BÁO: thiếu branding/bytwx-boot-splash*.png — giữ nguyên nền menu boot gốc"
fi

# ---------- 5. Bung squashfs ----------
log "Bung filesystem.squashfs -> $ROOTFS (vài phút) ..."
$SUDO rm -rf "$ROOTFS"   # sudo: lần chạy trước để lại rootfs do root tạo
$SUDO unsquashfs -d "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" > "$WORK/unsquashfs.log" 2>&1 \
  || { tail -20 "$WORK/unsquashfs.log"; die "unsquashfs thất bại — xem work/unsquashfs.log"; }
# sudo bắt buộc: file/dir từ ISO gốc là read-only (444/555)
$SUDO rm -f "$ISO_DIR/casper/filesystem.squashfs"   # xóa bản gốc, giải phóng ~3.5 GB trước khi nén lại
log "Rootfs chiếm: $(du -sh "$ROOTFS" 2>/dev/null | cut -f1)"

# ---------- 6. Overlay (tùy chọn — cấu hình đặt thẳng trong repo BytwX-OS) ----------
if [ -d overlay ]; then
  log "Chép đè overlay/ vào rootfs ..."
  $SUDO rsync -a overlay/ "$ROOTFS"/
fi

# ---------- 6b. Giao diện từ BytwX-Desktop (tùy chọn — qua DESKTOP_DIR do workflow cấp) ----------
if [ -n "${DESKTOP_DIR:-}" ] && [ -d "$DESKTOP_DIR" ]; then
  log "Tích hợp giao diện từ $DESKTOP_DIR ..."
  copy_if_nonempty() {
    local src="$1" dst="$2"
    # .gitkeep không phải nội dung — loại khỏi kiểm tra "rỗng" và khỏi lần chép
    if [ -d "$src" ] && [ -n "$(ls -A "$src" 2>/dev/null | grep -v '\.gitkeep')" ]; then
      $SUDO mkdir -p "$dst"
      $SUDO rsync -a --exclude='.gitkeep' "$src/" "$dst/"
      log "  đã chép: $(basename "$src") -> $dst"
    fi
  }
  # xfce-settings là BẢN SAO của ~/.config (chứa xfce4/, Thunar/...).
  # 1) /etc/skel/.config: user MỚI (tạo lúc cài đặt) nhận cấu hình BytwX.
  # 2) Mọi home ĐÃ CÓ trong squashfs (ISO Mint có sẵn user live /home/mint với
  #    ~/.config riêng): nếu chỉ chép skel thì phiên LIVE vẫn dùng panel/nền Mint gốc.
  #    Chép đè + giữ đúng chủ sở hữu (uid:gid) của home đó.
  copy_if_nonempty "$DESKTOP_DIR/xfce-settings" "$ROOTFS/etc/skel/.config"
  if [ -d "$DESKTOP_DIR/xfce-settings" ] && [ -d "$ROOTFS/home" ]; then
    while IFS= read -r -d '' home_dir; do
      home_owner="$($SUDO stat -c '%u:%g' "$home_dir")"
      $SUDO mkdir -p "$home_dir/.config"
      $SUDO rsync -a --exclude='.gitkeep' "$DESKTOP_DIR/xfce-settings/" "$home_dir/.config/"
      $SUDO chown -R "$home_owner" "$home_dir/.config"
      log "  đã chép: xfce-settings -> ${home_dir#"$ROOTFS"}/.config (chủ $home_owner)"
    done < <($SUDO find "$ROOTFS/home" -mindepth 1 -maxdepth 1 -type d ! -name lost+found -print0 2>/dev/null)
  fi
  # Biểu tượng Desktop + Templates: /etc/skel cho user mới; mọi home hiện có (gồm user live /home/mint)
  # nhận thêm biểu tượng "Cài đặt lên máy" (skel/Desktop-live).
  copy_if_nonempty "$DESKTOP_DIR/skel/Desktop"   "$ROOTFS/etc/skel/Desktop"
  copy_if_nonempty "$DESKTOP_DIR/skel/Templates" "$ROOTFS/etc/skel/Templates"
  if [ -d "$DESKTOP_DIR/skel" ] && [ -d "$ROOTFS/home" ]; then
    while IFS= read -r -d '' home_dir; do
      home_owner="$($SUDO stat -c '%u:%g' "$home_dir")"
      for sub in Desktop Templates; do
        if [ -d "$DESKTOP_DIR/skel/$sub" ]; then
          $SUDO mkdir -p "$home_dir/$sub"
          $SUDO rsync -a --exclude='.gitkeep' "$DESKTOP_DIR/skel/$sub/" "$home_dir/$sub/"
        fi
      done
      if [ -d "$DESKTOP_DIR/skel/Desktop-live" ]; then
        $SUDO mkdir -p "$home_dir/Desktop"
        $SUDO rsync -a --exclude='.gitkeep' "$DESKTOP_DIR/skel/Desktop-live/" "$home_dir/Desktop/"
      fi
      $SUDO chown -R "$home_owner" "$home_dir/Desktop" "$home_dir/Templates" 2>/dev/null || true
      log "  đã chép: skel/Desktop + Templates (+ Desktop-live) -> ${home_dir#"$ROOTFS"}"
    done < <($SUDO find "$ROOTFS/home" -mindepth 1 -maxdepth 1 -type d ! -name lost+found -print0 2>/dev/null)
  fi
  # .desktop trên Desktop cần quyền thực thi để xfdesktop hiển thị biểu tượng
  $SUDO chmod +x "$ROOTFS"/etc/skel/Desktop/*.desktop 2>/dev/null || true
  for d in "$ROOTFS"/home/*/Desktop; do
    if [ -d "$d" ]; then $SUDO chmod +x "$d"/*.desktop 2>/dev/null || true; fi
  done
  copy_if_nonempty "$DESKTOP_DIR/wallpaper"     "$ROOTFS/usr/share/backgrounds/bytwx"
  copy_if_nonempty "$DESKTOP_DIR/branding/logo" "$ROOTFS/usr/share/backgrounds/bytwx"
  copy_if_nonempty "$DESKTOP_DIR/lightdm"       "$ROOTFS/etc/lightdm"
  copy_if_nonempty "$DESKTOP_DIR/themes"        "$ROOTFS/usr/share/themes"
  copy_if_nonempty "$DESKTOP_DIR/icons"         "$ROOTFS/usr/share/icons"
  # Bố cục taskbar (win11 / win11-docklike / traditional) cho bytwx-layout + customize.sh
  copy_if_nonempty "$DESKTOP_DIR/layouts"       "$ROOTFS/usr/share/bytwx/layouts"
  # Cấu hình picom: 3 preset hiệu ứng (smooth/blur + bản compat cho picom cũ)
  if [ -d "$DESKTOP_DIR/configs/picom" ]; then
    $SUDO mkdir -p "$ROOTFS/etc/xdg/bytwx/picom"
    $SUDO rsync -a "$DESKTOP_DIR/configs/picom/" "$ROOTFS/etc/xdg/bytwx/picom/"
    log "  đã cài: configs/picom/*.conf -> /etc/xdg/bytwx/picom/"
  elif [ -s "$DESKTOP_DIR/configs/picom.conf" ]; then
    $SUDO install -D -m 0644 "$DESKTOP_DIR/configs/picom.conf" "$ROOTFS/etc/xdg/bytwx/picom.conf"
    log "  đã cài: configs/picom.conf -> /etc/xdg/bytwx/picom.conf"
  fi

  # Bảng màu Fluent (Dark/Light) do customize.sh nối vào cuối gtk.css của theme Fluent
  for pc in bytwx-palette.css bytwx-palette-light.css; do
    if [ -s "$DESKTOP_DIR/configs/$pc" ]; then
      $SUDO install -D -m 0644 "$DESKTOP_DIR/configs/$pc" "$ROOTFS/etc/xdg/bytwx/$pc"
      log "  đã cài: configs/$pc -> /etc/xdg/bytwx/$pc"
    fi
  done

  # Script hỗ trợ (cài vào /usr/local/bin):
  #   bytwx-desktop-fallback — đặt wallpaper theo tên monitor THẬT (XFCE 4.20) + an toàn compositor
  #   bytwx-layout           — đổi bố cục taskbar Win11 / Docklike / Truyền thống, sáng/tối
  #   bytwx-effects          — bật/tắt hiệu ứng picom (tự tắt compositor xfwm4 khi bật picom)
  for s in bytwx-desktop-fallback bytwx-layout bytwx-effects; do
    if [ -s "$DESKTOP_DIR/scripts/$s" ]; then
      $SUDO install -D -m 0755 "$DESKTOP_DIR/scripts/$s" "$ROOTFS/usr/local/bin/$s"
      $SUDO sed -i 's/\r$//' "$ROOTFS/usr/local/bin/$s" 2>/dev/null || true
      log "  đã cài: scripts/$s -> /usr/local/bin/$s"
    fi
  done

  # Cache icon hicolor cũ không biết các logo mới (bytwx-logo) -> xóa để GTK quét lại;
  # customize.sh sẽ dựng lại icon-theme.cache trong chroot nếu có gtk-update-icon-cache.
  if [ -d "$DESKTOP_DIR/icons/hicolor" ]; then
    $SUDO rm -f "$ROOTFS/usr/share/icons/hicolor/icon-theme.cache"
  fi

  # Hậu kiểm: các tài nguyên giao diện BẮT BUỘC phải có trong rootfs, thiếu => dừng build
  # (không phát hành ISO mất wallpaper/logo/panel).
  for rel in \
    usr/share/backgrounds/bytwx/bytwx-wallpaper.png \
    usr/share/backgrounds/bytwx/bytwx-logo-256.png \
    usr/share/icons/hicolor/48x48/apps/bytwx-logo.png \
    usr/share/icons/hicolor/512x512/apps/bytwx-logo.png \
    usr/share/icons/hicolor/48x48/apps/distributor-logo.png \
    usr/share/icons/Bibata-Modern-Ice/index.theme \
    usr/share/bytwx/layouts/win11.xml \
    usr/share/bytwx/layouts/win11-docklike.xml \
    usr/share/bytwx/layouts/traditional.xml \
    etc/xdg/bytwx/picom/smooth.conf \
    etc/xdg/bytwx/picom/smooth-compat.conf \
    etc/xdg/bytwx/picom/blur.conf \
    etc/xdg/bytwx/picom/blur-compat.conf \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/keyboard.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/pointers.xml \
    usr/local/bin/bytwx-desktop-fallback \
    usr/local/bin/bytwx-layout \
    usr/local/bin/bytwx-effects \
    etc/skel/.config/autostart/bytwx-desktop-fallback.desktop \
    etc/skel/.config/starship.toml \
    usr/share/backgrounds/bytwx/bytwx-logo-white-256.png \
    etc/xdg/bytwx/bytwx-palette.css \
    etc/xdg/bytwx/bytwx-palette-light.css \
    etc/skel/Desktop/cai-dat-bytwx.desktop \
    etc/skel/Desktop/may-tinh-nay.desktop \
    etc/skel/Templates/ghi-chu.txt \
    etc/skel/.config/Thunar/uca.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/thunar.xml \
    etc/skel/.config/xfce4/panel/launcher-3/firefox.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/thunar.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/xfce4-terminal.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/xed.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/bytwx-center.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/bytwx-update.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/bytwx-security.desktop \
    etc/skel/.config/xfce4/panel/launcher-3/xfce4-settings-manager.desktop \
    etc/skel/.config/xfce4/panel/docklike-3.rc \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-notifyd.xml \
    etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-keyboard-shortcuts.xml; do
    [ -s "$ROOTFS/$rel" ] || die "Thiếu tài nguyên giao diện sau khi tích hợp BytwX-Desktop: $rel"
  done
  # Con trỏ Bibata: ISO Mint 27 có sẵn mint-cursor-themes (chứa Bibata-Modern-Ice +
  # Bibata-Modern-Classic) — KHÔNG cài gói Ubuntu bibata-cursor-theme (xung đột file).
  [ -n "$($SUDO find "$ROOTFS/usr/share/icons/Bibata-Modern-Ice/cursors" -maxdepth 1 -type f -print -quit 2>/dev/null)" ] \
  || die "Bộ con trỏ Bibata-Modern-Ice rỗng (thiếu mint-cursor-themes trong ISO gốc?) — xem config/packages-add.txt."
  # User live của Mint là /home/mint (xem mint-live-session/add-installer-launcher):
  # nếu có home này thì panel + nền BytwX BẮT BUỘC phải đã vào ~/.config của nó.
  if [ -d "$ROOTFS/home/mint" ]; then
    for f in xfce4-panel.xml xfce4-desktop.xml; do
      [ -s "$ROOTFS/home/mint/.config/xfce4/xfconf/xfce-perchannel-xml/$f" ] \
        || die "Thiếu $f trong /home/mint/.config — phiên live sẽ quay về giao diện Mint gốc."
    done
    log "Hậu kiểm home live /home/mint OK: panel + nền BytwX"
  fi
  log "Hậu kiểm giao diện OK: wallpaper + logo + panel Whisker + nền desktop"
fi

# ---------- 6c. Gói .deb tự build từ BytwX-Packages (BẮT BUỘC + xác minh SHA256) ----------
# Nghiêm ngặt: mọi repo trong CUSTOM_DEB_REPOS phải có Release kèm .deb + SHA256SUMS,
# và mọi .deb phải khớp checksum — sai/thiếu => DỪNG BUILD. Chỉ build thử nền mới đặt
# ALLOW_MISSING_DEBS=1 (workflow_dispatch có input tương ứng, mặc định tắt).
# PACKAGES_RELEASE (từ config/sources.lock qua workflow) ghim đúng Release — rỗng = latest.
CUSTOM_DEBS="$WORK/custom-debs"
if [ -f scripts/fetch-custom-debs.sh ]; then
  PACKAGES_RELEASE="${PACKAGES_RELEASE:-}" bash scripts/fetch-custom-debs.sh "$CUSTOM_DEBS" \
    || die "Tích hợp gói .deb custom thất bại — dừng build để không phát hành ISO thiếu ứng dụng BytwX."
fi
if ! compgen -G "$CUSTOM_DEBS/*.deb" > /dev/null; then
  if [ "${ALLOW_MISSING_DEBS:-0}" = "1" ]; then
    log "CẢNH BÁO: không có .deb custom nào (ALLOW_MISSING_DEBS=1) — build thử nền, KHÔNG phát hành."
  else
    die "Không có gói .deb custom nào trong $CUSTOM_DEBS — dừng build."
  fi
else
  $SUDO mkdir -p "$ROOTFS/tmp/custom-debs"
  $SUDO cp "$CUSTOM_DEBS"/*.deb "$ROOTFS/tmp/custom-debs/"
  log "Đã nạp $(ls -1 "$CUSTOM_DEBS"/*.deb | wc -l) gói .deb custom (đã xác minh SHA256) vào rootfs"
fi

# ---------- 6d. Theme Fluent + icon Win11/Fluent (tải trên CI, KHÔNG commit vào repo) ----------
# Ba repo nhỏ (~vài chục MB) tải trên CI; customize.sh cài trong chroot:
#   /tmp/fluent-gtk   -> Fluent-Dark + Fluent-Light  (symlink BytwX-Fluent-Dark / BytwX-Fluent-Light)
#   /tmp/win11-icon   -> Win11 (sáng) + Win11-dark   (bộ icon màu mặc định của BytwX)
#   /tmp/fluent-icon  -> Fluent (sáng) + Fluent-dark (bộ dự phòng)
# KHÔNG fallback im lặng: thiếu mã nguồn theme => DỪNG BUILD (ISO BytwX phải có đúng giao diện Fluent).
clone_theme_src() {
  # $1 url · $2 dest · $3 name · $4 pin (SHA — trống = mặc định nhánh, KHÔNG khuyến khích)
  local url="$1" dest="$2" name="$3" pin="${4:-}"
  rm -rf "$dest"
  command -v git >/dev/null 2>&1 || die "Thiếu git — không tải được $name."
  if [ -n "$pin" ]; then
    # Clone + checkout ĐÚNG commit đã ghim trong config/sources.lock (tái lập build):
    if git clone --no-checkout "$url" "$dest" > "$WORK/${name}-clone.log" 2>&1 \
       && git -C "$dest" fetch --depth 1 origin "$pin" >> "$WORK/${name}-clone.log" 2>&1 \
       && git -C "$dest" checkout --detach FETCH_HEAD >> "$WORK/${name}-clone.log" 2>&1; then
      local got; got="$(git -C "$dest" rev-parse HEAD)"
      [ "$got" = "$pin" ] || { tail -n 10 "$WORK/${name}-clone.log"; die "$name: HEAD ($got) ≠ commit ghim ($pin) — dừng build."; }
      log "Đã nạp $name @ ${pin:0:12} (ghim sources.lock)"
    else
      tail -n 10 "$WORK/${name}-clone.log" 2>/dev/null || true
      die "Không tải được $name @ $pin ($url) — dừng build."
    fi
  else
    if git clone --depth 1 "$url" "$dest" > "$WORK/${name}-clone.log" 2>&1; then
      log "Đã nạp $name (KHÔNG ghim — nên điền commit vào config/sources.lock)"
    else
      tail -n 10 "$WORK/${name}-clone.log" 2>/dev/null || true
      die "Không tải được $name ($url) — dừng build để ISO không bị mất giao diện Fluent."
    fi
  fi
  $SUDO rm -rf "$ROOTFS/tmp/$name"
  $SUDO cp -a "$dest" "$ROOTFS/tmp/$name"
}
clone_theme_src https://github.com/vinceliuice/Fluent-gtk-theme.git    "$WORK/fluent-gtk-src"   fluent-gtk   "${FLUENT_GTK_PIN:-}"
clone_theme_src https://github.com/yeyushengfan258/Win11-icon-theme.git "$WORK/win11-icon-src"  win11-icon   "${WIN11_ICON_PIN:-}"
clone_theme_src https://github.com/vinceliuice/Fluent-icon-theme.git   "$WORK/fluent-icon-src"  fluent-icon  "${FLUENT_ICON_PIN:-}"
[ -f "$ROOTFS/tmp/fluent-gtk/install.sh" ]  || die "Thiếu /tmp/fluent-gtk/install.sh sau khi nạp mã nguồn."
[ -f "$ROOTFS/tmp/win11-icon/install.sh" ] || die "Thiếu /tmp/win11-icon/install.sh sau khi nạp mã nguồn."
[ -f "$ROOTFS/tmp/fluent-icon/install.sh" ] || die "Thiếu /tmp/fluent-icon/install.sh sau khi nạp mã nguồn."

# ---------- 6e. Font Be Vietnam Pro (font thương hiệu BytwX) ----------
# KHÔNG có gói APT tên fonts-be-vietnam-pro trong kho Ubuntu 26.04/Mint 27 (đã xác minh
# trên build thật: "E: Unable to locate package"). Tải thẳng từ nguồn gốc OFL chính thức
# github.com/google/fonts (ofl/bevietnampro) và cài vào /usr/share/fonts — thiếu là DỪNG BUILD.
FONT_DIR="$ROOTFS/usr/share/fonts/truetype/be-vietnam-pro"
FONT_BASE="https://raw.githubusercontent.com/google/fonts/main/ofl/bevietnampro"
FONT_TMP="$WORK/fonts-be-vietnam-pro"
# Tải về $WORK do user sở hữu (rootfs giữ quyền gốc từ squashfs — ghi thẳng vào đó
# bằng user thường sẽ 'Permission denied', đã gặp trên build thật), kiểm tra rồi mới $SUDO cp.
rm -rf "$FONT_TMP" && mkdir -p "$FONT_TMP"
for f in BeVietnamPro-Regular.ttf BeVietnamPro-Italic.ttf BeVietnamPro-Bold.ttf \
         BeVietnamPro-BoldItalic.ttf BeVietnamPro-Medium.ttf BeVietnamPro-SemiBold.ttf; do
  dest="$FONT_TMP/$f"
  # Retry 3 lần mỗi file: raw.githubusercontent.com thỉnh thoảng ngắt kết nối giữa chừng
  # (đã gặp trên build thật — file thứ 4/6 tải hỏng làm hỏng cả lần build).
  ok=0
  for attempt in 1 2 3; do
    rm -f "$dest"
    if wget -q --timeout=90 --tries=3 -O "$dest" "$FONT_BASE/$f" \
       && [ "$(head -c 4 "$dest" | od -An -tx1 | tr -d ' \n')" = "00010000" ] \
       && [ "$(stat -c %s "$dest")" -ge 20000 ]; then
      ok=1; break
    fi
    log "  tải $f thất bại (lần $attempt/3) — thử lại sau 5 giây..."
    sleep 5
  done
  [ "$ok" = "1" ] || die "Không tải được font Be Vietnam Pro ($f) từ google/fonts sau 3 lần thử — dừng build (font là bộ nhận diện BytwX)."
  $SUDO mkdir -p "$FONT_DIR"
  $SUDO cp -f "$dest" "$FONT_DIR/$f"
  log "  font: $f ($(stat -c %s "$dest") bytes, sha256 $(sha256sum "$dest" | cut -d' ' -f1))"
done
log "Đã cài font Be Vietnam Pro (6 file) vào /usr/share/fonts/truetype/be-vietnam-pro"

# ---------- 7. Chuẩn bị chroot ----------
# DNS cho apt trong chroot; lưu trạng thái gốc để khôi phục khi thoát
RESOLV="$ROOTFS/etc/resolv.conf"
RESOLV_LINK="$($SUDO readlink "$RESOLV" 2>/dev/null || true)"
$SUDO rm -f "$RESOLV"
$SUDO cp /etc/resolv.conf "$RESOLV"

# Chặn service tự khởi động khi apt cài gói trong chroot (tránh "target is busy" khi umount)
$SUDO tee "$ROOTFS/usr/sbin/policy-rc.d" >/dev/null <<'EOF'
#!/bin/sh
exit 101
EOF
$SUDO chmod +x "$ROOTFS/usr/sbin/policy-rc.d"

cleanup() {
  local rc=$?
  $SUDO umount -lf "$ROOTFS/dev/pts" 2>/dev/null || true
  $SUDO umount -lf "$ROOTFS/proc"    2>/dev/null || true
  $SUDO umount -lf "$ROOTFS/sys"     2>/dev/null || true
  $SUDO umount -lf "$ROOTFS/dev"     2>/dev/null || true
  $SUDO rm -f "$ROOTFS/usr/sbin/policy-rc.d" 2>/dev/null || true
  if [ -n "$RESOLV_LINK" ]; then
    $SUDO ln -sfn "$RESOLV_LINK" "$RESOLV" 2>/dev/null || true
  else
    $SUDO rm -f "$RESOLV" 2>/dev/null || true
  fi
  exit "$rc"
}
trap cleanup EXIT

$SUDO mount --bind /dev     "$ROOTFS/dev"
$SUDO mount --bind /dev/pts "$ROOTFS/dev/pts"
$SUDO mount --bind /proc    "$ROOTFS/proc"
$SUDO mount --bind /sys     "$ROOTFS/sys"

# ---------- 8. Chạy customize.sh bên trong chroot ----------
log "Chạy scripts/customize.sh trong chroot ..."
$SUDO mkdir -p "$ROOTFS/tmp/bytwx"
$SUDO cp scripts/customize.sh        "$ROOTFS/tmp/bytwx/customize.sh"
$SUDO cp config/os.env               "$ROOTFS/tmp/bytwx/os.env"
$SUDO cp config/packages-add.txt     "$ROOTFS/tmp/bytwx/packages-add.txt"
$SUDO cp config/packages-remove.txt  "$ROOTFS/tmp/bytwx/packages-remove.txt"
if [ -f config/packages-optional.txt ]; then
  $SUDO cp config/packages-optional.txt "$ROOTFS/tmp/bytwx/packages-optional.txt"
fi
$SUDO chroot "$ROOTFS" /bin/bash /tmp/bytwx/customize.sh

# Hậu kiểm: mọi .deb custom đã nạp PHẢI được cài + apt-mark hold trong rootfs,
# nếu không thì dừng build — ISO không được phát hành khi thiếu ứng dụng BytwX.
if compgen -G "$CUSTOM_DEBS/*.deb" > /dev/null; then
  HELD="$($SUDO chroot "$ROOTFS" apt-mark showhold 2>/dev/null || true)"
  for f in "$CUSTOM_DEBS"/*.deb; do
    PKG="$(dpkg-deb -f "$f" Package)"
    $SUDO chroot "$ROOTFS" dpkg -s "$PKG" >/dev/null 2>&1 \
      || die "Gói custom $PKG không được cài trong rootfs — dừng build."
    echo "$HELD" | grep -qx "$PKG" \
      || die "Gói custom $PKG chưa được apt-mark hold — dừng build."
    log "Hậu kiểm OK: $PKG đã cài + hold"
  done
  ( cd "$CUSTOM_DEBS" && sha256sum *.deb ) > "$OUT/CUSTOM-DEBS-SHA256SUMS"
fi

# ---------- 8b. Đồng bộ initrd đã rebuild ra casper/ (Plymouth BytwX trên Live USB) ----------
# customize.sh chạy update-initramfs -u -k all => initrd mới nằm trong rootfs/boot/.
# Casper boot từ casper/initrd (bản gốc của Mint) — không chép đè thì Live USB vẫn dùng
# Plymouth cũ, dù bản cài lên máy có đúng Plymouth BytwX.
NEW_INITRD="$($SUDO find "$ROOTFS/boot" -maxdepth 1 -name 'initrd.img-*' -type f 2>/dev/null \
  | xargs -r ls -t 2>/dev/null | head -n1)"
if [ -n "$NEW_INITRD" ] && [ -f "$ISO_DIR/casper/initrd" ]; then
  $SUDO cp -f "$NEW_INITRD" "$ISO_DIR/casper/initrd"
  log "Đã đồng bộ casper/initrd từ $(basename "$NEW_INITRD") — Live USB dùng đúng Plymouth BytwX"
else
  log "CẢNH BÁO: không đồng bộ được casper/initrd (initrd.img-* trong rootfs: ${NEW_INITRD:-không có})"
fi

# ---------- 9. Cập nhật casper/filesystem.size + filesystem.manifest ----------
log "Cập nhật casper/filesystem.size ..."
$SUDO du -sx --block-size=1 "$ROOTFS" | cut -f1 | $SUDO tee "$ISO_DIR/casper/filesystem.size" >/dev/null

# Tái tạo manifest: casper/live-installer đọc để biết gói nào đang có trong rootfs.
# manifest-remove = gói có ở bản gốc nhưng vắng trong rootfs mới (diff TÍNH TRƯỚC
# khi ghi đè manifest gốc). Đặt 2>/dev/null + || true: lỗi chỉ làm mất manifest
# mới, không phá build.
log "Cập nhật casper/filesystem.manifest (+ -remove) ..."
$SUDO chroot "$ROOTFS" dpkg-query -W -f='${Package} ${Version}\n' 2>/dev/null \
  | LC_ALL=C sort -u > "$WORK/fs.manifest.new" || true
if [ -s "$WORK/fs.manifest.new" ]; then
  OLD_MAN="$ISO_DIR/casper/filesystem.manifest"
  if [ -f "$OLD_MAN" ]; then
    LC_ALL=C comm -23 \
      <(cut -d' ' -f1 "$OLD_MAN" | LC_ALL=C sort -u) \
      <(cut -d' ' -f1 "$WORK/fs.manifest.new" | LC_ALL=C sort -u) \
      | $SUDO tee "$ISO_DIR/casper/filesystem.manifest-remove" >/dev/null || true
  fi
  $SUDO cp "$WORK/fs.manifest.new" "$OLD_MAN"
  log "Manifest: $(wc -l < "$WORK/fs.manifest.new") gói trong rootfs mới"
fi

# SBOM (Software Bill of Materials): danh sách gói + phiên bản ra OUT — kèm Release
# để đối chiếu provenance với build-manifest.json (audit: SBOM là 1 trụ của 'build đáng tin').
if [ -s "$WORK/fs.manifest.new" ]; then
  cp -f "$WORK/fs.manifest.new" "$OUT/SBOM-packages.txt"
  log "Đã xuất SBOM-packages.txt ($(wc -l < "$WORK/fs.manifest.new") gói) vào OUT"
fi

# ---------- 10. Unmount chroot trước khi nén (BẮT BUỘC) ----------
# Nếu không unmount /dev /proc /sys trước mksquashfs, nó sẽ duyệt cả cây
# pseudo-filesystem này trong rootfs -> nén "vô hạn" / timeout.
$SUDO umount -lf "$ROOTFS/dev/pts" 2>/dev/null || true
$SUDO umount -lf "$ROOTFS/proc"    2>/dev/null || true
$SUDO umount -lf "$ROOTFS/sys"     2>/dev/null || true
$SUDO umount -lf "$ROOTFS/dev"     2>/dev/null || true
$SUDO rm -f "$ROOTFS/usr/sbin/policy-rc.d"
if [ -n "$RESOLV_LINK" ]; then $SUDO ln -sfn "$RESOLV_LINK" "$RESOLV"; else $SUDO rm -f "$RESOLV"; fi
trap - EXIT

# Kiểm tra chốt: không được còn mount point nào trước khi nén
for mp in "$ROOTFS/dev/pts" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev"; do
  if mountpoint -q "$mp" 2>/dev/null; then
    $SUDO umount -lf "$mp" 2>/dev/null || true
  fi
done
if mountpoint -q "$ROOTFS/dev" 2>/dev/null || mountpoint -q "$ROOTFS/proc" 2>/dev/null || mountpoint -q "$ROOTFS/sys" 2>/dev/null; then
  die "Chroot vẫn còn mount point (dev/proc/sys) — không được mksquashfs."
fi
log "Chroot đã unmount sạch — sẵn sàng nén squashfs"

# ---------- 11. Nén lại squashfs (zstd) ----------
# SQUASHFS_COMP_LEVEL: 8 = build nhanh (dev, mặc định); 15 = nén mạnh cho bản release.
# BUILD_PROFILE: dev → nén nhanh (8), release → nén mạnh (15 hoặc giá trị os.env)
if [ "${BUILD_PROFILE:-dev}" = "dev" ]; then
  LEVEL=8
  log "BUILD_PROFILE=dev — nén nhanh level 8"
else
  LEVEL="${SQUASHFS_COMP_LEVEL:-15}"
fi
log "mksquashfs (zstd, level $LEVEL) — mất khoảng 10-25 phút ..."
# KHÔNG dùng -all-root: giữ nguyên UID/GID thật của /home/mint và các user hệ thống
# (lightdm, clamav, lp, polkitd...) như ISO gốc — mọi thứ nén lại là root sẽ làm hỏng quyền.
$SUDO mksquashfs "$ROOTFS" "$ISO_DIR/casper/filesystem.squashfs" \
  -noappend -comp zstd -Xcompression-level "$LEVEL" -b 1M -no-recovery \
  -processors "$(nproc)" > "$WORK/mksquashfs.log" 2>&1 \
  || { tail -20 "$WORK/mksquashfs.log"; die "mksquashfs thất bại — xem work/mksquashfs.log"; }

# Giải phóng ~10 GB trước khi tạo ISO
$SUDO rm -rf "$ROOTFS"

# ---------- 12. Cập nhật md5sum.txt của ISO ----------
log "Tạo lại md5sum.txt ..."
# sudo + env: md5sum.txt phải ghi vào cây ISO read-only, đường dẫn có thể chứa khoảng trắng
$SUDO env "ISO_DIR=$ISO_DIR" bash -c 'cd "$ISO_DIR" && find . -type f ! -name md5sum.txt -print0 | sort -z | xargs -0 md5sum > md5sum.txt'

# ---------- 13. Đóng gói ISO — giữ NGUYÊN cấu hình boot gốc (UEFI + BIOS) ----------
# Cách làm: xorriso đọc lại đúng tham số boot của ISO gốc (-report_el_torito as_mkisofs)
# rồi dùng lại nguyên trạng khi đóng gói → grub/EFI/shim của Mint được bảo toàn,
# không phải tự dựng bios.img/efi.img → ít rủi ro "ISO không boot" nhất cho v0.1.
log "Đọc cấu hình boot từ ISO gốc ..."
# as_mkisofs trả về MỖI TÙY CHỌN 1 DÒNG; phải giữ nguyên toàn bộ output,
# không lấy "tail -n 1" — dòng cuối có thể là dòng tổng kết.
BOOT_OPTS_RAW="$(xorriso -indev "$BASE_ISO" -report_el_torito as_mkisofs 2>"$WORK/report.log" | sed '/^$/d' || true)"
[ -n "$BOOT_OPTS_RAW" ] || { cat "$WORK/report.log"; die "Không đọc được cấu hình boot từ ISO gốc."; }
printf '%s\n' "$BOOT_OPTS_RAW" > "$WORK/boot-opts.txt"
# Phải có ít nhất một tùy chọn El Torito (BIOS hoặc EFI)
if ! grep -Eq -- '^(-b|-e|-eltorito-alt-boot)' "$WORK/boot-opts.txt"; then
  cat "$WORK/report.log"
  die "Cấu hình boot không có El Torito (BIOS/EFI) — xem work/boot-opts.txt"
fi
# output là các dòng đã viết sẵn theo cú pháp shell (vd: -V 'Linux Mint 27 Xfce 64-bit').
# eval để shell tách đúng token + giữ nguyên khoảng trắng trong nháy, không tách từng dòng.
eval "BOOT_OPTS=($BOOT_OPTS_RAW)"
log "Đọc được $((${#BOOT_OPTS[@]})) tùy chọn boot từ ISO gốc"

# Lưu ý v0.1: volume label giữ nguyên của Mint (đổi label mà chưa đồng bộ grub.cfg/casper có thể gãy boot).
# Việc đổi label + branding boot menu làm ở bước sau, có test riêng.
FINAL_ISO="$OUT/${OS_ID}-${OS_VERSION}-xfce-amd64.iso"
log "Đóng gói $FINAL_ISO ..."
xorriso -as mkisofs "${BOOT_OPTS[@]}" -output "$FINAL_ISO" "$ISO_DIR" > "$WORK/xorriso.log" 2>&1 \
  || { tail -20 "$WORK/xorriso.log"; die "xorriso thất bại — xem work/xorriso.log"; }
# GIỮ LẠI Base ISO (audit: không xóa — lần build sau dùng cache, tiết kiệm ~4 phút tải lại).
# Chỉ xóa khi BUILD_PROFILE=release để giải phóng dung lượng trước khi nén release.
if [ "${BUILD_PROFILE:-dev}" = "release" ]; then
  rm -f "$BASE_ISO"   # release: giải phóng dung lượng cho mksquashfs
  log "Đã xóa Base ISO (profile=release)"
else
  log "Giữ Base ISO cho lần build sau (profile=dev — xóa bằng tay nếu cần dung lượng)"
fi

# ---------- 14. Chia nhỏ (giới hạn 2 GB/file của GitHub Releases) + checksum ----------
log "Chia nhỏ ISO (1900 MB/phần) + tạo checksum ..."
( cd "$OUT"
  ISO_F="$(basename "$FINAL_ISO")"
  split -b 1900M -d "$ISO_F" "$ISO_F.part-"
  sha256sum "$ISO_F" > SHA256SUMS
  sha256sum "$ISO_F".part-* >> SHA256SUMS
  cat > GHEP-ISO.txt <<EOF
BytwX ${OS_VERSION} — hướng dẫn ghép file ISO đã chia nhỏ
==========================================================
1) Tải đủ các file ${ISO_F}.part-00, .part-01, ... và SHA256SUMS về cùng 1 thư mục.
2) Ghép lại:
   - Linux / macOS :  cat ${ISO_F}.part-* > ${ISO_F}
   - Windows (CMD) :  copy /b ${ISO_F}.part-* ${ISO_F}
3) Kiểm tra sau khi ghép:
   - Linux / macOS :  sha256sum -c SHA256SUMS
   - Windows       :  certutil -hashfile ${ISO_F} SHA256
EOF
)

# ---------- 14b. build-manifest.json — tái lập build (provenance) ----------
# Ghi lại ĐẦU VÀO chính xác của lần build: commit OS/Desktop, Release Packages,
# commit theme/icon, SHA256 font + ISO gốc. Nhờ đó biết ISO này tạo từ source nào
# và có thể so sánh/tái tạo lại. Mọi trường đều có fallback "unknown" (không gãy build).
os_commit()  { git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown; }
desktop_commit() { [ -n "${DESKTOP_DIR:-}" ] && git -C "$DESKTOP_DIR" rev-parse HEAD 2>/dev/null || echo unknown; }
src_commit() { git -C "$1" rev-parse HEAD 2>/dev/null || echo unknown; }
PKG_TAG="$(cat "$WORK/custom-debs/RELEASE-TAG" 2>/dev/null || echo unknown)"
PKG_SUMS_SHA="unknown"
for f in "$WORK/custom-debs"/SHA256SUMS.*; do
  [ -f "$f" ] && PKG_SUMS_SHA="$(sha256sum "$f" | awk '{print $1}')" && break
done
FONT_SHA="$(sha256sum "$ROOTFS/usr/share/fonts/truetype/be-vietnam-pro/"*.ttf 2>/dev/null | awk '{print "    " $1 " " $2 "\\n"}' | tr -d '\n' || echo "")"
cat > "$OUT/build-manifest.json" <<EOF
{
  "os": { "version": "${OS_VERSION}", "commit": "$(os_commit)" },
  "desktop": { "commit": "$(desktop_commit)" },
  "packages": {
    "release": "${PKG_TAG}",
    "sha256sums_sha256": "${PKG_SUMS_SHA}"
  },
  "base": {
    "distribution": "Linux Mint 27 \"Adrien\" XFCE",
    "iso_url": "${BASE_ISO_URL}",
    "sha256": "${ACTUAL}"
  },
  "sources": {
    "fluent-gtk-theme": "$(src_commit "$WORK/fluent-gtk-src")",
    "win11-icon-theme": "$(src_commit "$WORK/win11-icon-src")",
    "fluent-icon-theme": "$(src_commit "$WORK/fluent-icon-src")"
  },
  "font": {
    "family": "Be Vietnam Pro",
    "source": "https://raw.githubusercontent.com/google/fonts/main/ofl/bevietnampro",
    "files_sha256": "${FONT_SHA//\"/}"
  },
  "build": {
    "squashfs_compression": "zstd",
    "compression_level": "${LEVEL}",
    "built_at_utc": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  }
}
EOF
log "Đã tạo build-manifest.json (commit OS/Desktop, Release Packages, theme/icon/font, base ISO)"

# ---------- 15. Tổng kết ----------
log "HOÀN TẤT — sản phẩm trong $OUT:"
ls -lh "$OUT"
echo "----- SHA256 -----"
cat "$OUT/SHA256SUMS"
df -h /
