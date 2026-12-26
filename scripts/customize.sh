#!/usr/bin/env bash
# language: bash · file: scripts/customize.sh · target: chạy BÊN TRONG chroot do build.sh tạo (quyền root)
# BytwX 0.2 — tùy biến hệ thống trong chroot:
#   1) Branding an toàn: os-release (etc + usr/lib) bằng cách GHI ĐÈ ĐÚNG KHÓA (không trùng khóa),
#      lsb-release, issue, issue.net, motd, .desktop
#   2) Gói APT: bắt buộc (packages-add), gỡ (packages-remove), tùy chọn từng gói (packages-optional)
#   3) Gói .deb tự build (BytwX-Packages) + apt-mark hold
#   4) Giao diện mặc định LIGHT MODE kiểu Windows 11: theme BytwX-Fluent-Light (+ bản Tối để đổi),
#      icon MÀU Win11 (sáng) / Win11-dark (tối) làm mặc định, Fluent làm dự phòng,
#      con trỏ Bibata-Modern-Ice (từ mint-cursor-themes có sẵn trong ISO, GPL-3.0),
#      font Be Vietnam Pro/JetBrains Mono, gtk-4.0 symlink cho libadwaita, Qt theo GTK (gtk3)
#   5) zram (zstd) + sysctl bộ nhớ (dirty_ratio=10, inotify, BBR+fq) + sysctl bảo mật
#   6) Tối ưu SSD/log: fstrim.timer, journald 150 MB, EarlyOOM, power-profiles-daemon,
#      tắt dịch vụ thừa, bật UFW + AppArmor, GRUB menu 3 giây
#   7) Tiếng Việt + giờ Hà Nội: múi giờ Asia/Ho_Chi_Minh (kể cả TZ trong /etc/environment),
#      fcitx5-unikey (profile + phím Ctrl+Space + env + autostart), Starship prompt
#   7b) Cắt bớt ngôn ngữ: chỉ giữ Anh, Việt + 6 ngôn ngữ (Pháp, Đức, Tây Ban Nha, Nhật, Hàn, Trung giản thể)
#   8) Plymouth theme BytwX (logo trên nền SÁNG) + icon cache + dọn dẹp

set -euo pipefail

BYTWX_DIR="/tmp/bytwx"
# shellcheck source=/dev/null
[ -f "$BYTWX_DIR/os.env" ] && . "$BYTWX_DIR/os.env"

OS_NAME="${OS_NAME:-BytwX}"
OS_ID="${OS_ID:-bytwx}"
OS_VERSION="${OS_VERSION:-0.2}"
OS_REPO_URL="${OS_REPO_URL:-https://github.com/BytwDev/BytwX-OS}"

log() { echo "[bytwx-chroot] $*"; }
warn() { echo "[bytwx-chroot][CẢNH BÁO] $*" >&2; }
die() { echo "[bytwx-chroot][LỖI] $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || { echo "customize.sh phải chạy dưới root (bên trong chroot)"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

# ==========================================================================
# 1) Branding an toàn — ghi đè TỪNG KHÓA trong os-release (không nối trùng khóa)
# ==========================================================================
# Giữ VERSION_ID / UBUNTU_CODENAME gốc của Mint cho APT + công cụ Mint; chỉ thay các khóa
# định danh. Mỗi khóa chỉ xuất hiện ĐÚNG MỘT LẦN (khóa cũ bị lọc bỏ, khối mới nối vào cuối).
brand_os_release() {
  local f="$1" tmp new
  [ -f "$f" ] || return 0
  if grep -qx "ID=${OS_ID}" "$f" && grep -qx "PRETTY_NAME=\"${OS_NAME} ${OS_VERSION}\"" "$f"; then
    return 0
  fi
  [ -f "${f}.mint-original" ] || cp "$f" "${f}.mint-original"
  tmp="$(mktemp)"
  cat > "$tmp" <<EOF
NAME="${OS_NAME}"
ID=${OS_ID}
ID_LIKE="ubuntu debian"
PRETTY_NAME="${OS_NAME} ${OS_VERSION}"
VERSION="${OS_VERSION} (Adrien)"
VERSION_CODENAME=adrien
HOME_URL="${OS_REPO_URL}"
SUPPORT_URL="${OS_REPO_URL}"
BUG_REPORT_URL="${OS_REPO_URL}/issues"
PRIVACY_POLICY_URL="${OS_REPO_URL}"
EOF
  # Lọc bỏ mọi dòng trong file gốc có khóa trùng với khối override, rồi nối khối override vào cuối
  new="$(mktemp)"
  awk '
    NR == FNR { split($0, a, "="); over[a[1]] = 1; next }
    {
      if (match($0, /^[A-Za-z_][A-Za-z0-9_]*=/)) {
        k = substr($0, 1, RLENGTH - 1)
        if (k in over) next
      }
      print
    }
  ' "$tmp" "$f" > "$new"
  cat "$tmp" >> "$new"
  mv "$new" "$f"
  rm -f "$tmp"
}
brand_os_release /etc/os-release
brand_os_release /usr/lib/os-release
log "os-release: $(grep '^PRETTY_NAME=' /etc/os-release | tail -n1)"

if [ -f /etc/lsb-release ]; then
  sed -i -e "s/^DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION=\"${OS_NAME} ${OS_VERSION}\"/" \
         -e "s/^DISTRIB_ID=.*/DISTRIB_ID=${OS_NAME}/" /etc/lsb-release || true
fi

# issue / issue.net / motd
printf '%s %s \\n \\l\n\n' "$OS_NAME" "$OS_VERSION" > /etc/issue
printf '%s %s\n' "$OS_NAME" "$OS_VERSION" > /etc/issue.net
cat > /etc/motd <<EOF

  ${OS_NAME} ${OS_VERSION}  —  Linux Mint 27 "Adrien" XFCE remaster
  ------------------------------------------------------------------
  bytwx-info      thông tin hệ thống (kernel, GPU, RAM, zram, SSD, mạng)
  bytwx-update    cập nhật hợp nhất (gói BytwX, APT, Flatpak, firmware, ClamAV)
  bytwx-center    trung tâm vận hành (thiết bị, gói việc làm, dịch vụ, Timeshift)
  bytwx-security  quét virus, tường lửa, AppArmor
  bytwx-clean     dọn rác 1 chạm
  bytwx-firstboot thiết lập ban đầu (chạy 1 lần sau khi cài)

EOF

# Thay chữ "Linux Mint" trong các file .desktop (menu ứng dụng) — giữ nguyên ID_LIKE/codename/kho APT
if [ -d /usr/share/applications ]; then
  grep -rlI 'Linux Mint' /usr/share/applications --include='*.desktop' 2>/dev/null \
    | while IFS= read -r f; do
        sed -i 's/Linux Mint/BytwX/g' "$f" || true
      done
  log "Đã rebrand menu .desktop còn chữ 'Linux Mint'"
fi

# Thay slideshow trình cài đặt (ubiquity-slideshow) bằng bộ BytwX: nền SÁNG, logo
# lục giác đen, nội dung tiếng Việt ngắn gọn — xóa sạch slide gốc của Mint
# ("Chào mừng bạn đến với Linux Mint", logo lm xanh). Một trang duy nhất tự xoay,
# không phụ thuộc engine l10n của slideshow.
SLIDE_DIR=/usr/share/ubiquity-slideshow/slides
if [ -d "$(dirname "$SLIDE_DIR")" ]; then
  rm -rf "$SLIDE_DIR"
  mkdir -p "$SLIDE_DIR"
  cp -f /usr/share/backgrounds/bytwx/bytwx-logo-256.png "$SLIDE_DIR/logo.png" 2>/dev/null \
    || cp -f /usr/share/backgrounds/bytwx/bytwx-logo-white-256.png "$SLIDE_DIR/logo.png" 2>/dev/null || true
  cat > "$SLIDE_DIR/index.html" <<'EOF'
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="utf-8">
<title>Chào mừng đến với BytwX</title>
<style>
  html, body { margin: 0; height: 100%; font-family: 'Be Vietnam Pro', 'Noto Sans', sans-serif;
               background: #f3f3f3; color: #1b1b1b; }
  #stage { position: relative; width: 100%; height: 100%; overflow: hidden; }
  .slide { position: absolute; inset: 0; display: none; flex-direction: column;
           align-items: center; justify-content: center; text-align: center; padding: 24px 48px; }
  .slide.on { display: flex; }
  .slide img.logo { width: 128px; height: 128px; margin-bottom: 18px; }
  h1 { font-size: 30px; margin: 0 0 10px; }
  h2 { font-size: 24px; margin: 0 0 12px; color: #0067c0; }
  p  { font-size: 16px; line-height: 1.55; margin: 6px 0; max-width: 560px; color: #3a3a3a; }
  ul { text-align: left; max-width: 520px; font-size: 15px; line-height: 1.6; color: #3a3a3a; }
  .dots { position: absolute; bottom: 16px; left: 0; right: 0; text-align: center; }
  .dot { display: inline-block; width: 9px; height: 9px; border-radius: 50%;
         background: #c9c9c9; margin: 0 4px; }
  .dot.on { background: #0067c0; }
</style>
</head>
<body>
<div id="stage">
  <div class="slide on">
    <img class="logo" src="logo.png" alt="BytwX">
    <h1>Chào mừng đến với BytwX 0.2.1</h1>
    <p>Hệ điều hành nhẹ mượt cho máy phổ thông — giao diện Fluent quen thuộc,
       tối ưu RAM cho máy 8 GB, mọi thứ hoạt động ngay sau khi cài.</p>
  </div>
  <div class="slide">
    <h2>Giao diện Windows 11 trên nền Linux</h2>
    <p>Thanh tác vụ giữa màn hình, menu Start dạng lưới, hiệu ứng mượt hoặc kính mờ.</p>
    <p>Sáng ↔ Tối đổi trong <b>Cài đặt BytwX › Cá nhân hoá</b> — áp dụng cho toàn hệ thống.</p>
  </div>
  <div class="slide">
    <h2>Công cụ BytwX có sẵn</h2>
    <ul>
      <li><b>Cài đặt BytwX</b> — trung tâm cài đặt toàn bộ hệ thống.</li>
      <li><b>BytwX Security</b> — quét virus, tường lửa, điểm an toàn.</li>
      <li><b>BytwX Update</b> — cập nhật hợp nhất một chạm.</li>
      <li><b>BytwX Restore</b> — khôi phục hệ thống từ mốc Timeshift.</li>
    </ul>
  </div>
  <div class="slide">
    <h2>Nhẹ RAM, nhanh và an toàn</h2>
    <p>Zram nén RAM, tối ưu SSD, tường lửa UFW + AppArmor bật sẵn,
       bộ gõ tiếng Việt fcitx5-unikey và giờ Hà Nội sẵn sàng.</p>
    <p><b>Chọn ngôn ngữ và bấm “Cài đặt” để bắt đầu.</b></p>
  </div>
  <div class="dots">
    <span class="dot on"></span><span class="dot"></span><span class="dot"></span><span class="dot"></span>
  </div>
</div>
<script>
  var slides = document.querySelectorAll('.slide'), dots = document.querySelectorAll('.dot'), i = 0;
  setInterval(function () {
    slides[i].classList.remove('on'); dots[i].classList.remove('on');
    i = (i + 1) % slides.length;
    slides[i].classList.add('on'); dots[i].classList.add('on');
  }, 8000);
</script>
</body>
</html>
EOF
  log "Đã thay slideshow trình cài đặt bằng bộ BytwX (tiếng Việt, nền sáng, logo đen)"
else
  log "Không thấy ubiquity-slideshow — bỏ qua thay slide"
fi

# Việt hóa các chuỗi còn tiếng Anh trong trình cài đặt (vd "Copying files..."):
# sửa trực tiếp bản dịch .mo khi có công cụ gettext (msgunfmt/msgfmt).
if command -v msgunfmt >/dev/null 2>&1 && command -v msgfmt >/dev/null 2>&1; then
  for mo in /usr/share/locale-langpack/vi/LC_MESSAGES/ubiquity.mo \
            /usr/share/locale/vi/LC_MESSAGES/ubiquity.mo; do
    [ -f "$mo" ] || continue
    tmpd="$(mktemp -d)"
    if msgunfmt "$mo" -o "$tmpd/u.po" 2>/dev/null && grep -q 'msgid "Copying files' "$tmpd/u.po"; then
      sed -i '/^msgid "Copying files/{n;s/^msgstr \".*\"/msgstr \"Đang sao chép các tệp...\"/;}' "$tmpd/u.po"
      if msgfmt "$tmpd/u.po" -o "$mo" 2>/dev/null; then
        log "Đã Việt hóa chuỗi sao chép tệp trong trình cài đặt ($(basename "$mo"))"
      fi
    fi
    rm -rf "$tmpd"
  done
else
  log "Thiếu msgunfmt/msgfmt — bỏ qua Việt hóa .mo của trình cài đặt"
fi

# ==========================================================================
# 2) Gói APT
# ==========================================================================
# Đọc danh sách gói: bỏ dòng #/rỗng VÀ bỏ comment cuối dòng ("pkg  # ghi chú" -> "pkg"),
# chỉ lấy cột tên gói đầu tiên — phòng khi file config có comment cùng dòng.
list_pkgs() { grep -Ev '^\s*(#|$)' "$1" 2>/dev/null | sed 's/#.*//' | awk '{print $1}' | grep -v '^$' || true; }
mapfile -t ADD_PKGS < <(list_pkgs "$BYTWX_DIR/packages-add.txt")
mapfile -t RM_PKGS  < <(list_pkgs "$BYTWX_DIR/packages-remove.txt")
mapfile -t OPT_PKGS < <(list_pkgs "$BYTWX_DIR/packages-optional.txt")

log "apt-get update ..."
apt-get update -y

if [ "${#ADD_PKGS[@]}" -gt 0 ]; then
  log "Cài thêm (bắt buộc): ${ADD_PKGS[*]}"
  apt-get install -y "${ADD_PKGS[@]}"
fi
if [ "${#RM_PKGS[@]}" -gt 0 ]; then
  log "Gỡ bỏ: ${RM_PKGS[*]}"
  apt-get remove -y --purge "${RM_PKGS[@]}"
fi

# Gói tùy chọn: cài TỪNG gói, gói nào lỗi chỉ cảnh báo (không gãy build)
for p in "${OPT_PKGS[@]}"; do
  if dpkg -s "$p" >/dev/null 2>&1; then
    log "  đã có sẵn: $p"
    continue
  fi
  if apt-get install -y --no-install-recommends "$p" > "/tmp/opt-${p}.log" 2>&1; then
    log "  + $p"
  else
    warn "không cài được gói tùy chọn '$p' (xem /tmp/opt-${p}.log)"
  fi
done

# Hậu kiểm gói lõi — thiếu là DỪNG BUILD (không phát hành ISO thiếu tiếng Việt/theme/icon/tối ưu)
CORE_MISSING=""
# fonts-inter đã bỏ (không dùng) — font giao diện là Be Vietnam Pro (build.sh tải từ google/fonts)
for p in zram-tools fonts-noto-color-emoji fonts-jetbrains-mono \
         language-pack-vi language-pack-gnome-vi fcitx5 fcitx5-unikey fcitx5-frontend-gtk3 \
         flameshot btop sassc clamav ufw apparmor timeshift earlyoom power-profiles-daemon \
  xfce4-clipman-plugin rofi tesseract-ocr tesseract-ocr-vie xclip qrencode xdotool wmctrl \
  redshift libnotify-bin linux-firmware inxi lshw dmidecode usbutils gparted \
  cups printer-driver-all system-config-printer \
  file-roller unrar gamemode mangohud simple-scan \
  xfce4-taskmanager orca espeak-ng fwupd \
  thunar-archive-plugin tumbler-plugins-extra heif-gdk-pixbuf webp-pixbuf-loader \
  exfatprogs ntfs-3g gnome-disk-utility celluloid; do
  dpkg -s "$p" >/dev/null 2>&1 || CORE_MISSING="$CORE_MISSING $p"
done
# 7z: p7zip-full là gói ảo chuyển tiếp trên Ubuntu 26.04 — hậu kiểm theo BINARY thật
if ! command -v 7z >/dev/null 2>&1 && ! command -v 7zz >/dev/null 2>&1; then
  CORE_MISSING="$CORE_MISSING 7zip"
fi
if [ -n "$CORE_MISSING" ]; then
  die "thiếu gói lõi của BytwX 0.2:$CORE_MISSING — dừng build."
fi
log "Hậu kiểm gói lõi OK (zram, font, tiếng Việt, fcitx5, Bibata, máy in, nén, game, trợ năng, bảo mật, tiện ích UX)"

# ==========================================================================
# 3) Gói .deb tự build từ BytwX-Packages + apt-mark hold
# ==========================================================================
if compgen -G "/tmp/custom-debs/*.deb" > /dev/null; then
  log "Cài các gói .deb tự build:"
  if ! dpkg -i /tmp/custom-debs/*.deb; then
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get -f install -y
  fi
  for f in /tmp/custom-debs/*.deb; do
    PKG_NAME="$(dpkg-deb -f "$f" Package)"
    apt-mark hold "$PKG_NAME" && log "apt-mark hold: $PKG_NAME"
  done
  # Hậu kiểm BẮT BUỘC: app BytwX mới phải thật sự có trong rootfs (thiếu => DỪNG BUILD)
  # LƯU Ý: "bytwx-extras" là TÊN GÓI (không có binary cùng tên) — không đưa vào đây.
  for t in bytwx-center bytwx-clean bytwx-update bytwx-info bytwx-firstboot bytwx-security \
           bytwx-doctor bytwx-restore bytwx-startup bytwx-profile bytwx-uninstaller \
           bytwx-thunar-actions bytwx-spotlight bytwx-spotlight-mode bytwx-ocr bytwx-boost \
           bytwx-focus bytwx-nightlight bytwx-dns bytwx-wifi-qr bytwx-privacy \
           bytwx-notify-watch bytwx-shortcuts bytwx-analyze-disk bytwx-clipboard \
           bytwx-snap bytwx-widgets bytwx-exe-helper bytwx-record-screen; do
    command -v "$t" >/dev/null 2>&1 || die "Thiếu công cụ BytwX '$t' sau khi cài .deb custom — kiểm tra BytwX-Packages."
  done
  log "Hậu kiểm công cụ BytwX OK (29 lệnh trong /usr/bin)"
fi

# ==========================================================================
# 4) Giao diện Fluent (Windows 11-style): theme, icon, con trỏ, font, gtk-4.0
# ==========================================================================
# Mặc định LIGHT MODE (nền trắng) — người dùng vẫn đổi Sáng ↔ Tối bằng bytwx-layout.
THEME="BytwX-Fluent-Light"
THEME_DARK="BytwX-Fluent-Dark"
ICON_THEME="Win11"          # bộ icon màu bản sáng (Win11-icon-theme, GPL-3.0)
ICON_THEME_DARK="Win11-dark" # bản tối để bytwx-layout dark dùng
ICON_FALLBACK="Fluent"       # dự phòng khi thiếu Win11 (Fluent-icon-theme, GPL-3.0)
ICON_FALLBACK_DARK="Fluent-dark"
# Con trỏ mặc định: BytwX-White (bộ chuột TRẮNG riêng của BytwX — BytwX-Desktop/icons/,
# chuyển từ mẫu .cur/.ani do Bytw cung cấp). Fallback: BytwX-Black / Bibata (mint-cursor-themes).
CURSOR_THEME="BytwX-White"
FONT="Be Vietnam Pro 10"
FONT_BOLD="Be Vietnam Pro Bold 10"
MONO_FONT="JetBrains Mono 10"
TERM_FONT="JetBrains Mono 11"

# --- 4a) Theme Fluent: build Fluent-Dark + Fluent-Light từ /tmp/fluent-gtk (build.sh tải về) ---
# Không fallback im lặng: thiếu theme Fluent là DỪNG BUILD vì giao diện là bộ nhận diện BytwX.
[ -f /tmp/fluent-gtk/install.sh ] || die "Thiếu /tmp/fluent-gtk/install.sh — build.sh chưa nạp mã nguồn Fluent-gtk-theme."
log "Đang build theme Fluent-Dark + Fluent-Light (cần sassc)..."
if ! bash /tmp/fluent-gtk/install.sh -d /usr/share/themes -n Fluent -c dark light -s standard \
      > /tmp/fluent-gtk-install.log 2>&1; then
  tail -n 25 /tmp/fluent-gtk-install.log || true
  die "install.sh của Fluent-gtk-theme lỗi (xem log phía trên)."
fi
# install.sh của upstream có thể cài kèm tiện ích "gnome-theme-switcher" cho GNOME — không cần cho XFCE
rm -f /usr/bin/gnome-theme-switcher /usr/share/applications/org.gnome.GTK4ThemeSwitcher.desktop || true
[ -d /usr/share/themes/Fluent-Dark ] && [ -f /usr/share/themes/Fluent-Dark/gtk-3.0/gtk.css ] \
  || { tail -n 25 /tmp/fluent-gtk-install.log || true; die "Không thấy /usr/share/themes/Fluent-Dark sau khi build."; }
# Tên BytwX trỏ tới theme Fluent (xfce-settings/slick-greeter dùng BytwX-Fluent-*)
ln -sfn Fluent-Dark /usr/share/themes/BytwX-Fluent-Dark
if [ -d /usr/share/themes/Fluent-Light ]; then
  ln -sfn Fluent-Light /usr/share/themes/BytwX-Fluent-Light
else
  warn "Không thấy Fluent-Light — quay về mặc định TỐI (BytwX-Fluent-Dark)."
  THEME="${THEME_DARK}"   # bản sáng là mặc định: thiếu theme sáng phải đổi fallback rõ ràng
fi
log "  Theme mặc định: ${THEME} (đổi Sáng/Tối bằng bytwx-layout light|dark)"

# --- 4b) Icon Fluent: Fluent (sáng), Fluent-dark (tối), bỏ Fluent-light để ISO gọn ---
[ -f /tmp/fluent-icon/install.sh ] || die "Thiếu /tmp/fluent-icon/install.sh — build.sh chưa nạp mã nguồn Fluent-icon-theme."
log "Đang cài icon Fluent (standard)..."
if ! bash /tmp/fluent-icon/install.sh -d /usr/share/icons standard > /tmp/fluent-icon-install.log 2>&1; then
  tail -n 25 /tmp/fluent-icon-install.log || true
  die "install.sh của Fluent-icon-theme lỗi (xem log phía trên)."
fi
rm -rf /usr/share/icons/Fluent-light /usr/share/icons/.Fluent-light-base
[ -d /usr/share/icons/Fluent-dark ] && [ -d /usr/share/icons/Fluent ] \
  || { tail -n 25 /tmp/fluent-icon-install.log || true; die "Không thấy /usr/share/icons/Fluent-dark (hoặc Fluent) sau khi cài."; }
log "  Icon dự phòng: Fluent (sáng) + Fluent-dark (tối) — đã bỏ Fluent-light"

# --- 4b-2) Icon Win11: bản sáng "Win11" + bản tối "Win11-dark" — bộ icon màu MẶC ĐỊNH của BytwX.
# Nguồn: yeyushengfan258/Win11-icon-theme (GPL-3.0); '-t default' = bộ màu chuẩn của Win11
# (install.sh tạo thư mục Win11 và Win11-dark — đã kiểm chứng tên trong mã nguồn install.sh).
[ -f /tmp/win11-icon/install.sh ] || die "Thiếu /tmp/win11-icon/install.sh — build.sh chưa nạp mã nguồn Win11-icon-theme."
log "Đang cài icon Win11 (sáng + tối)..."
if ! bash /tmp/win11-icon/install.sh -d /usr/share/icons -t default > /tmp/win11-icon-install.log 2>&1; then
  tail -n 25 /tmp/win11-icon-install.log || true
  die "install.sh của Win11-icon-theme lỗi (xem log phía trên)."
fi
[ -d /usr/share/icons/Win11 ] && [ -d /usr/share/icons/Win11-dark ] \
  || { tail -n 25 /tmp/win11-icon-install.log || true; die "Không thấy /usr/share/icons/Win11 (hoặc Win11-dark) sau khi cài."; }
log "  Icon: BytwX overlay (app badge bytwx-*) + Win11 (nền sáng) / Win11-dark (tối) + Fluent dự phòng"
# An toàn: nếu vì lý do nào đó bộ Win11 không dùng được, quay về Fluent và cảnh báo rõ
if [ ! -f /usr/share/icons/Win11/index.theme ] || [ ! -f /usr/share/icons/Win11-dark/index.theme ]; then
  warn "Bộ icon Win11 thiếu index.theme — dùng Fluent làm mặc định."
  ICON_THEME="${ICON_FALLBACK}"; ICON_THEME_DARK="${ICON_FALLBACK_DARK}"
fi

# Logo/thương hiệu BytwX trong hicolor phải thắng icon trùng tên của Win11/Fluent
# (distributor-logo, start-here...) — 1 logo duy nhất: bản ĐEN cho Light, TRẮNG cho Dark
for itheme in Win11-dark Win11 Fluent-dark Fluent; do
  for sz in 32x32 48x48 64x64 128x128 256x256 512x512; do
    src="/usr/share/icons/hicolor/$sz/apps"
    [ -d "$src" ] || continue
    [ -L "/usr/share/icons/$itheme/$sz" ] && continue
    mkdir -p "/usr/share/icons/$itheme/$sz/apps"
    for n in bytwx-logo bytwx-logo-white distributor-logo start-here xfce4-logo linuxmint-logo linuxmint-logo-ring linuxmint-logo-badge; do
      [ -f "$src/$n.png" ] && cp -f "$src/$n.png" "/usr/share/icons/$itheme/$sz/apps/$n.png" || true
    done
  done
done

# --- 4a-2) Bảng màu Fluent Dark/Light của BytwX (nền #202020, sidebar #1c1c1c, thẻ #2b2b2b,
#           nhấn #60cdff, bo góc 9/6) + CSS hiệu ứng nhỏ (hover mượt, chỉ báo taskbar kiểu Win 11).
#           Nguồn: BytwX-Desktop/configs/bytwx-palette*.css -> /etc/xdg/bytwx/ (build.sh chép vào).
#           Chỉ thêm khi chưa có (marker), không đụng phần CSS gốc của theme.
for pair in "Fluent-Dark:/etc/xdg/bytwx/bytwx-palette.css" "Fluent-Light:/etc/xdg/bytwx/bytwx-palette-light.css"; do
  th="${pair%%:*}"
  pal="${pair#*:}"
  cssf="/usr/share/themes/$th/gtk-3.0/gtk.css"
  [ -f "$cssf" ] || continue
  if ! grep -q 'BytwX-palette-css' "$cssf"; then
    if [ -s "$pal" ]; then
      {
        printf '\n/* --- BytwX-palette-css (begin): %s --- */\n' "$(basename "$pal")"
        cat "$pal"
        printf '\n/* --- BytwX-palette-css (end) --- */\n'
      } >> "$cssf"
      log "  Đã nối bảng màu $(basename "$pal") vào $th/gtk-3.0/gtk.css"
    else
      warn "Thiếu $pal — giữ CSS gốc của $th (không có bảng màu BytwX)"
    fi
  fi
  if ! grep -q 'BytwX-effects-css' "$cssf"; then
    cat >> "$cssf" <<'BYTWXCSS'

/* --- BytwX-effects-css (begin) --- */
button { transition: all 120ms ease-out; }
switch, checkbutton, notebook tab { transition: all 120ms ease-out; }
combobox button, entry { transition: all 120ms ease-out; }
/* Thanh chỉ báo cửa sổ đang mở trên taskbar kiểu Win 11 — #68C9FF (r/xfce tham số thật) */
.xfce4-panel button:checked, .tasklist button:checked {
  box-shadow: inset 0 -2px 0 #68C9FF;
}
/* --- BytwX-effects-css (end) --- */
BYTWXCSS
  fi
done
log "  Bảng màu Fluent + CSS hiệu ứng (hover mượt + chỉ báo taskbar) đã thêm"

# --- 4c) Con trỏ: BytwX-White mặc định; thiếu thì fallback BytwX-Black / Bibata ---
if [ -d "/usr/share/icons/${CURSOR_THEME}/cursors" ] \
   && [ -n "$(find "/usr/share/icons/${CURSOR_THEME}/cursors" -maxdepth 1 -type f -print -quit 2>/dev/null)" ]; then
  log "  Con trỏ ${CURSOR_THEME} đã có (cursors đầy đủ)"
else
  for fb in BytwX-Black Bibata-Modern-Ice Bibata-Modern-Classic; do
    if [ -d "/usr/share/icons/$fb/cursors" ] \
       && [ -n "$(find "/usr/share/icons/$fb/cursors" -maxdepth 1 -type f -print -quit 2>/dev/null)" ]; then
      CURSOR_THEME="$fb"
      warn "Không có BytwX-White — fallback con trỏ: $fb"
      break
    fi
  done
  [ -d "/usr/share/icons/${CURSOR_THEME}/cursors" ] \
    || die "Thiếu bộ con trỏ (BytwX-White / Bibata) — kiểm tra BytwX-Desktop/icons/ — dừng build."
fi
# Gắn đủ tên con trỏ chuẩn (Xcursor) mà một số bản Bibata thiếu, để mọi toolkit hiển thị đồng nhất
ALIAS_PAIRS="copy:copy alias:alias cell:copy context-menu:left_ptr vertical-text:xterm \
zoom-in:zoom-in zoom-out:zoom-out dnd-copy:copy dnd-link:alias dnd-ask:question_arrow \
bottom_right_corner:bd_double_arrow bottom_left_corner:fd_double_arrow \
top_left_corner:bd_double_arrow top_right_corner:fd_double_arrow \
right_side:h_double_arrow left_side:h_double_arrow \
bottom_side:v_double_arrow top_side:v_double_arrow \
nwse-resize:bd_double_arrow nesw-resize:fd_double_arrow \
ew-resize:h_double_arrow ns-resize:v_double_arrow \
sb_h_double_arrow:h_double_arrow sb_v_double_arrow:v_double_arrow \
col-resize:h_double_arrow row-resize:v_double_arrow \
fleur:move grab:hand2 grabbing:closedhand"
for pair in $ALIAS_PAIRS; do
  name="${pair%%:*}"; target="${pair#*:}"
  if [ ! -e "/usr/share/icons/${CURSOR_THEME}/cursors/${name}" ] \
     && [ -e "/usr/share/icons/${CURSOR_THEME}/cursors/${target}" ]; then
    ln -sfn "${target}" "/usr/share/icons/${CURSOR_THEME}/cursors/${name}"
  fi
done
log "  Con trỏ ${CURSOR_THEME}: đã chuẩn hoá alias (copy, alias, cell, context-menu, vertical-text, zoom…)"

# --- 4d) Font: /etc/fonts/local.conf + refresh cache trước khi kiểm tra ---
# (build.sh đã tải Be Vietnam Pro vào rootfs; overlay/etc/fonts/local.conf thường có sẵn
#  từ build.sh — chỉ ghi bù khi thiếu, cùng bộ tham số hinting/rgba/lcdfilter)
if [ ! -f /etc/fonts/local.conf ]; then
  mkdir -p /etc/fonts
  cat > /etc/fonts/local.conf <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <!-- BytwX: render mảnh, rõ nét cho màn hình LCD (Be Vietnam Pro + JetBrains Mono) -->
  <match target="font">
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
    <edit name="rgba" mode="assign"><const>rgb</const></edit>
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
  </match>
</fontconfig>
EOF
  log "Đã tạo /etc/fonts/local.conf (hinting=true, hintstyle=hintslight, rgba=rgb, lcdfilter=lcddefault)"
fi
command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1 || true
if command -v fc-list >/dev/null 2>&1 && ! fc-list 2>/dev/null | grep -qi 'Be Vietnam Pro'; then
  warn "Không thấy font Be Vietnam Pro — fallback Noto Sans"
  FONT="Noto Sans 10"; FONT_BOLD="Noto Sans Bold 10"
fi
if command -v fc-list >/dev/null 2>&1 && ! fc-list 2>/dev/null | grep -qi 'JetBrains Mono'; then
  warn "Không thấy JetBrains Mono — fallback DejaVu Sans Mono"
  MONO_FONT="DejaVu Sans Mono 10"; TERM_FONT="DejaVu Sans Mono 11"
fi

# Con trỏ mặc định cho X11 (mọi toolkit đọc /usr/share/icons/default/index.theme).
# Chuỗi Inherits có DỰ PHÒNG: thiếu tên con trỏ nào ở theme chính (vd zoom-in/out
# mà BytwX-White chưa có) sẽ rơi xuống Bibata thay vì hiện con trỏ mặc định xấu.
mkdir -p /usr/share/icons/default
CURSOR_INHERITS="$CURSOR_THEME"
[ "$CURSOR_THEME" != "Bibata-Modern-Ice" ] && [ -d /usr/share/icons/Bibata-Modern-Ice/cursors ] \
  && CURSOR_INHERITS="$CURSOR_THEME,Bibata-Modern-Ice"
printf '[Icon Theme]\nInherits=%s\n' "$CURSOR_INHERITS" > /usr/share/icons/default/index.theme
# Bản sao cho root + /etc/skel + mọi home hiện có (XFCE đọc ~/.icons/default trước)
for d in /root/.icons/default /etc/skel/.icons/default; do
  mkdir -p "$d"
  cp -f /usr/share/icons/default/index.theme "$d/index.theme"
done
for h in /home/*; do
  [ -d "$h" ] || continue
  mkdir -p "$h/.icons/default"
  cp -f /usr/share/icons/default/index.theme "$h/.icons/default/index.theme"
  chown -R "$(stat -c '%u:%g' "$h")" "$h/.icons" 2>/dev/null || true
done

# Áp giá trị cuối (hoặc fallback) vào cấu hình XFCE của /etc/skel + mọi home hiện có
for cfg in /etc/skel/.config /home/*/.config; do
  [ -d "$cfg" ] || continue
  for f in "$cfg"/xfce4/xfconf/xfce-perchannel-xml/*.xml; do
    [ -f "$f" ] || continue
    sed -i \
      -e "s/BytwX-Fluent-Dark/${THEME}/g" \
      -e "s/BytwX-Fluent-Light/${THEME}/g" \
      -e "s/Graphite-Dark/${THEME}/g" \
      -e "s/Win11/${ICON_THEME}/g" \
      -e 's/"BytwX"/"${ICON_THEME}"/g' \
      -e "s/Fluent-dark/${ICON_THEME}/g" \
      -e "s/Papirus-Dark/${ICON_THEME}/g" \
      -e "s/BytwX-Cursor-Dark/${CURSOR_THEME}/g" \
      -e "s/BytwX-Cursor-Light/${CURSOR_THEME}/g" \
      -e "s/Bibata-Modern-Ice/${CURSOR_THEME}/g" \
      -e "s/BytwX-White/${CURSOR_THEME}/g" \
      -e "s/Inter Bold 10/${FONT_BOLD}/g" \
      -e "s/Be Vietnam Pro Bold 10/${FONT_BOLD}/g" \
      -e "s/\"Be Vietnam Pro 10\"/\"${FONT}\"/g" \
      -e "s/\"Inter 10\"/\"${FONT}\"/g" \
      -e "s/JetBrains Mono 10/${MONO_FONT}/g" \
      "$f" || true
  done
  if [ -f "$cfg/xfce4/terminal/terminalrc" ]; then
    sed -i "s/^FontName=.*/FontName=${TERM_FONT}/" "$cfg/xfce4/terminal/terminalrc" || true
  fi
done

# Chốt chặn font/con trỏ ở cấp HỆ THỐNG: gói Mint (mintdesktop…) có thể chứa
# /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml với Noto Sans / con trỏ khác —
# bản user trong skel luôn thắng, nhưng ghi đè luôn bản hệ thống để KHÔNG có cấu hình cũ
# sót lại (font quay về Noto Sans, monospace về DejaVu, icon về Fluent-dark).
SYS_XFCONF=/etc/xdg/xfce4/xfconf/xfce-perchannel-xml
SKEL_XFCONF=/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml
if [ -f "$SKEL_XFCONF/xsettings.xml" ]; then
  mkdir -p "$SYS_XFCONF"
  cp -f "$SKEL_XFCONF/xsettings.xml" "$SYS_XFCONF/xsettings.xml"
  log "Đã ghi đè xsettings.xml cấp hệ thống (font Be Vietnam Pro + JetBrains Mono + icon + con trỏ BytwX)"
fi
if [ -f "$SKEL_XFCONF/xfwm4.xml" ]; then
  mkdir -p "$SYS_XFCONF"
  cp -f "$SKEL_XFCONF/xfwm4.xml" "$SYS_XFCONF/xfwm4.xml"
fi

# GTK4 / libadwaita: symlink assets + gtk.css + gtk-dark.css vào ~/.config/gtk-4.0
# (không dùng cờ -l của install.sh vì lệnh đó chỉ ghi vào HOME lúc build)
GTK4_SRC="/usr/share/themes/${THEME}/gtk-4.0"
if [ -d "$GTK4_SRC" ]; then
  link_gtk4() {
    local home="$1" owner="${2:-}" g4="$1/.config/gtk-4.0" f
    [ -d "$home" ] || return 0
    mkdir -p "$g4"
    for f in assets gtk.css gtk-dark.css; do
      [ -e "$GTK4_SRC/$f" ] && ln -sfn "$GTK4_SRC/$f" "$g4/$f"
    done
    if [ -n "$owner" ]; then chown -R "$owner" "$g4" 2>/dev/null || true; fi
  }
  [ -d /etc/skel ] && link_gtk4 /etc/skel
  for h in /home/*; do
    [ -d "$h" ] || continue
    link_gtk4 "$h" "$(stat -c '%u:%g' "$h")"
  done
  log "  Đã tạo symlink GTK4 (libadwaita) cho /etc/skel + /home/*"
else
  warn "Không thấy $GTK4_SRC — bỏ qua symlink GTK4"
fi

# --- 4f) Thư mục người dùng chuẩn (Thunar + hộp thoại lưu/mở tệp) ---
# Dùng TÊN TIẾNG ANH ASCII (Desktop, Downloads, Documents…) theo quyết định test
# runtime v0.2.5: bản dịch tiếng Việt của xdg-user-dirs trên ISO bị lỗi encoding
# ("Mả°«u", "Nhá°¡c") và lẫn tiếng Anh. Tên ASCII an toàn với mọi app + CLI.
# Đồng thời MASK autostart user-dirs-update-gtk để đổi ngôn ngữ KHÔNG tự đổi tên
# thư mục (né luôn toàn bộ lớp bug encoding/đổi-tên).
write_user_dirs() {
  local home="$1" owner="${2:-}"
  [ -d "$home" ] || return 0
  mkdir -p "$home/.config"
  cat > "$home/.config/user-dirs.dirs" <<'EOF'
# BytwX — thư mục người dùng chuẩn tiếng Anh ASCII (xdg-user-dirs)
XDG_DESKTOP_DIR="$HOME/Desktop"
XDG_DOWNLOAD_DIR="$HOME/Downloads"
XDG_TEMPLATES_DIR="$HOME/Templates"
XDG_PUBLICSHARE_DIR="$HOME/Public"
XDG_DOCUMENTS_DIR="$HOME/Documents"
XDG_MUSIC_DIR="$HOME/Music"
XDG_PICTURES_DIR="$HOME/Pictures"
XDG_VIDEOS_DIR="$HOME/Videos"
EOF
  printf 'en_US\n' > "$home/.config/user-dirs.locale"
  for d in Desktop Downloads Templates Public Documents Music Pictures Videos; do
    mkdir -p "$home/$d"
  done
  # Thư mục tiếng Việt cũ (nếu có từ rootfs gốc) — chuyển thành symlink trỏ sang tên mới
  for pair in "Tải về:Downloads" "Mẫu:Templates" "Chia sẻ:Public" "Tài liệu:Documents" \
              "Nhạc:Music" "Ảnh:Pictures" "Video:Videos"; do
    old="${pair%%:*}"; new="${pair#*:}"
    if [ -d "$home/$old" ] && [ ! -L "$home/$old" ]; then
      (shopt -s nullglob dotglob; f=("$home/$old"/*); [ ${#f[@]} -eq 0 ] \
        && rmdir "$home/$old" 2>/dev/null \
        || { cp -a "$home/$old"/. "$home/$new/" 2>/dev/null; rm -rf "$home/$old"; }) \
        && ln -sfn "$new" "$home/$old" || true
    fi
  done
  [ -n "$owner" ] && chown -R "$owner" "$home/.config" "$home/Desktop" \
    "$home/Downloads" "$home/Templates" "$home/Public" "$home/Documents" \
    "$home/Music" "$home/Pictures" "$home/Videos" 2>/dev/null || true
}
write_user_dirs /etc/skel
for h in /home/*; do
  [ -d "$h" ] || continue
  write_user_dirs "$h" "$(stat -c '%u:%g' "$h")"
done
# Mask autostart đổi-tên thư mục theo ngôn ngữ: giữ tên ASCII ổn định vĩnh viễn
AS=/etc/xdg/autostart/user-dirs-update-gtk.desktop
if [ -f "$AS" ]; then
  printf '[Desktop Entry]\nType=Application\nHidden=true\nName=user-dirs-update-gtk (masked by BytwX)\n\n' > /etc/xdg/autostart/user-dirs-update-gtk.desktop
  log "  Đã mask user-dirs-update-gtk (thư mục người dùng giữ tên English ASCII)"
fi
log "Đã chuẩn hóa thư mục người dùng English ASCII (Desktop, Downloads, Documents, Pictures, Videos, Music, Public, Templates)"

# LightDM slick-greeter: đồng bộ theme/icon/cursor/font kiểu UPSERT —
# khóa có hoạt động thì thay; khóa thiếu/bị comment thì bỏ comment/thêm ở cuối
# (sed s/^key=/ chỉ khớp dòng hoạt động nên khóa bị comment sẽ bị bỏ qua — lỗi thầm lặng).
if [ -f /etc/lightdm/slick-greeter.conf ]; then
  python3 - /etc/lightdm/slick-greeter.conf "$THEME" "$ICON_THEME" "$CURSOR_THEME" "$FONT" <<'PYGREETER'
import io, sys
path, theme, icon, cursor, font = sys.argv[1:6]
updates = {
    "theme-name": theme,
    "icon-theme-name": icon,
    "background-color": "#f3f3f3",
    "cursor-theme-name": cursor,
    "font-name": font,
}
lines = io.open(path, encoding="utf-8", errors="replace").read().splitlines()
out, seen, has_section = [], set(), False
for ln in lines:
    s = ln.strip()
    if s.startswith("[") and s.endswith("]"):
        has_section = True
    commented = s.startswith("#")
    body = s.lstrip("#").strip() if commented else s
    key = body.split("=", 1)[0].strip() if "=" in body else None
    if commented and key in updates:
        continue                            # bản comment của khóa cần upsert -> bỏ (thêm bản hoạt động ở cuối)
    if not commented and key in updates:
        if key not in seen:                 # khóa hoạt động đầu tiên -> thay bằng giá trị mới
            seen.add(key)
            out.append("%s=%s" % (key, updates[key]))
        continue                            # khóa trùng -> bỏ
    out.append(ln)
missing = [k for k in updates if k not in seen]
if missing and not has_section:
    out.append("")                          # file không có section nào -> mở [Greeter] trước khi ghi khóa
    out.append("[Greeter]")
for k in missing:
    out.append("%s=%s" % (k, updates[k]))
io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
PYGREETER
  log "slick-greeter.conf: upsert theme/icon/cursor/font + màu nền sáng (theme=${THEME}, icon=${ICON_THEME})"
fi
log "Theme=${THEME} · Icon=${ICON_THEME} · Cursor=${CURSOR_THEME} · Font=${FONT} · Mono=${MONO_FONT}"

# ==========================================================================
# 5) zram (zstd) + sysctl
# ==========================================================================
if dpkg -s zram-tools >/dev/null 2>&1; then
  log "Cấu hình zram: ALGO=zstd, PERCENT=50"
  cat > /etc/default/zramswap <<'EOF'
# BytwX — swap nén trên RAM: thuật toán zstd, kích thước 50% RAM, ưu tiên cao hơn swap đĩa
ALGO=zstd
PERCENT=50
PRIORITY=100
EOF
  if [ -f /lib/systemd/system/zramswap.service ] || [ -f /usr/lib/systemd/system/zramswap.service ]; then
    systemctl enable zramswap.service >/dev/null 2>&1 || true
  else
    warn "không thấy zramswap.service — kiểm tra lại gói zram-tools"
  fi
else
  warn "BỎ QUA zram: zram-tools chưa được cài"
fi

log "Ghi /etc/sysctl.d/99-bytwx.conf (tối ưu zram + SSD + inotify + BBR)"
cat > /etc/sysctl.d/99-bytwx.conf <<'EOF'
# BytwX — tối ưu hệ thống cho máy ít RAM (8 GB), SSD/NVMe, mạng 4G/WiFi, IDE
# page-cluster=0       : không gộp trang khi swap vào zram (nén theo trang, truy cập nhanh hơn)
vm.page-cluster = 0
# swappiness=150       : chủ động swap vào zram (zram rẻ hơn đĩa; kernel >= 5.8 cho phép tới 200)
vm.swappiness = 150
# vfs_cache_pressure=60: giữ cache inode/dentry lâu hơn một chút cho XFCE mượt, không giữ quá lâu
vm.vfs_cache_pressure = 60
# Ghi đĩa theo lô vừa phải — giảm giật khi copy file lớn, vẫn bảo vệ dữ liệu (dirty_ratio=10)
vm.dirty_background_ratio = 5
vm.dirty_ratio = 10
# Hạn mức inotify đủ cho IDE / watcher (VS Code, node, Flatpak) — vẫn có trần giới hạn
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 1024
# Mạng: BBR + fq giảm nghẽn trên đường truyền yếu (4G / WiFi)
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
# Tinh chỉnh bảo mật nằm trong overlay/etc/sysctl.d/99-bytwx-security.conf (build.sh chép sẵn);
# nếu vì lý do nào đó overlay chưa tới rootfs thì ghi bù ĐÚNG bộ khóa như bytwx-hardening-setup.
if [ ! -f /etc/sysctl.d/99-bytwx-security.conf ]; then
  warn "Thiếu overlay 99-bytwx-security.conf — ghi bù bộ khóa bảo mật mặc định"
  cat > /etc/sysctl.d/99-bytwx-security.conf <<'EOF'
# BytwX — tinh chỉnh bảo mật cơ bản (an toàn cho máy bàn cá nhân)
# Ẩn địa chỉ kernel và hạn chế đọc dmesg
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
# Tắt nạp module kexec sau khi boot — giảm bề mặt tấn công
kernel.kexec_load_disabled = 1
# ASLR đầy đủ + không ghi core dump của tiến trình setuid
kernel.randomize_va_space = 2
fs.suid_dumpable = 0
# Chống SYN flood + chống giả mạo nguồn + không nhận/gửi chuyển hướng ICMP + log gói lạ
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_rfc1337 = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.default.secure_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
# Bảo vệ hardlink/symlink và ptrace (Yama)
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
kernel.yama.ptrace_scope = 1
# CHÚ Ý: inotify + BBR/fq nằm ở 99-bytwx.conf (tính năng, không phải bảo mật) —
# không đặt trùng ở đây để tránh một khóa bị ghi 2 lần trong sysctl.d.
EOF
fi
# Trong chroot chưa có đủ module mạng (BBR) — lỗi sysctl ở đây không được làm gãy build;
# các khóa sẽ được kernel nạp lại đầy đủ ở lần khởi động thật (systemd-sysctl).
sysctl -p /etc/sysctl.d/99-bytwx.conf >/dev/null 2>&1 || true
sysctl -p /etc/sysctl.d/99-bytwx-security.conf >/dev/null 2>&1 || true

# ==========================================================================
# 6) Tối ưu SSD/log + dịch vụ nền + UFW/AppArmor + EarlyOOM + PPD + GRUB
# ==========================================================================
# Giới hạn log journald (nếu overlay chưa có thì ghi bù)
if [ ! -f /etc/systemd/journald.conf.d/99-bytwx.conf ]; then
  mkdir -p /etc/systemd/journald.conf.d
  cat > /etc/systemd/journald.conf.d/99-bytwx.conf <<'EOF'
[Journal]
Storage=persistent
SystemMaxUse=150M
SystemMaxFileSize=20M
RuntimeMaxUse=50M
MaxRetentionSec=2week
MaxFileSec=1week
EOF
fi

# fstrim.timer: dọn ô nhớ SSD hằng tuần
if [ -f /lib/systemd/system/fstrim.timer ] || [ -f /usr/lib/systemd/system/fstrim.timer ]; then
  systemctl enable fstrim.timer >/dev/null 2>&1 || true
  log "Đã bật fstrim.timer (TRIM SSD hằng tuần)"
else
  warn "không thấy fstrim.timer — bỏ qua"
fi

# EarlyOOM: khi RAM + zram gần cạn, kill tiến trình ngốn RAM nhất (mặc định của gói: <10% RAM trống)
if [ -f /lib/systemd/system/earlyoom.service ] || [ -f /usr/lib/systemd/system/earlyoom.service ]; then
  systemctl enable earlyoom.service >/dev/null 2>&1 || true
  log "Đã bật earlyoom.service (chống treo cứng máy khi hết RAM)"
else
  warn "không thấy earlyoom.service — bỏ qua"
fi

# power-profiles-daemon: Hiệu năng / Cân bằng / Tiết kiệm (laptop) — hiện trong XFCE Power Manager
if [ -f /lib/systemd/system/power-profiles-daemon.service ] || [ -f /usr/lib/systemd/system/power-profiles-daemon.service ]; then
  systemctl enable power-profiles-daemon.service >/dev/null 2>&1 || true
  log "Đã bật power-profiles-daemon.service"
else
  warn "không thấy power-profiles-daemon.service — bỏ qua"
fi

# Tắt dịch vụ RÕ RÀNG thừa trên máy bàn phổ thông; KHÔNG đụng NetworkManager,
# pipewire/pulseaudio, dbus, lightdm, bluetooth (bluetooth tắt/bật trong bytwx-center).
# avahi-daemon + cups-browsed GIỮ NGUYÊN: tìm máy in/máy quét qua mạng LAN (mDNS/Bonjour)
# phụ thuộc chúng — tắt là "Gần máy in" không thấy máy in mạng nữa.
# ModemManager tắt: chỉ dùng cho USB 3G/4G/LTE — máy bàn phổ thông không có, tiết kiệm RAM.
for unit in ModemManager; do
  if [ -f "/lib/systemd/system/${unit}.service" ] || [ -f "/usr/lib/systemd/system/${unit}.service" ] \
     || [ -f "/etc/systemd/system/${unit}.service" ]; then
    systemctl disable "${unit}.service" >/dev/null 2>&1 || true
    log "Đã tắt dịch vụ nền '$unit' (USB 3G/4G — có thể bật lại trong bytwx-center → Dịch vụ)"
  else
    log "Không thấy '$unit' — bỏ qua"
  fi
done
log "Giữ nguyên avahi-daemon + cups-browsed (tìm máy in mạng LAN)"

# Tắt gửi báo cáo lỗi + quét virus thường trú (tiết kiệm RAM; ClamAV chỉ quét theo yêu cầu trong bytwx-security)
for unit in whoopsie.service apport.service clamav-daemon.service clamav-daemon.socket \
            clamd.service; do
  if systemctl list-unit-files "$unit" 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$unit"; then
    systemctl disable "$unit" >/dev/null 2>&1 || true
    systemctl mask "$unit" >/dev/null 2>&1 || true
    log "Đã tắt + khoá dịch vụ '$unit' (bật lại: systemctl unmask $unit)"
  fi
done

# clamav-freshclam.timer: VẪN GIỮ để DB virus tự cập nhật nhẹ 1 lần/ngày
# (clamav-daemon đã tắt nên không tốn RAM thường trú; DB cũ làm điểm an toàn bị trừ điểm).
if systemctl list-unit-files clamav-freshclam.timer 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx 'clamav-freshclam.timer'; then
  systemctl unmask clamav-freshclam.timer >/dev/null 2>&1 || true
  systemctl unmask clamav-freshclam.service >/dev/null 2>&1 || true
  systemctl enable clamav-freshclam.timer >/dev/null 2>&1 || true
  log "Đã bật clamav-freshclam.timer (DB virus tự cập nhật 1 lần/ngày, không tốn RAM thường trú)"
elif systemctl list-unit-files clamav-freshclam.service 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx 'clamav-freshclam.service'; then
  # Một số bản gói chỉ có .service không có .timer — vẫn bật để DB không bị bỏ rơi
  systemctl unmask clamav-freshclam.service >/dev/null 2>&1 || true
  systemctl enable clamav-freshclam.service >/dev/null 2>&1 || true
  log "Không có clamav-freshclam.timer — đã bật clamav-freshclam.service (cập nhật DB lúc boot)"
else
  log "Không thấy clamav-freshclam.timer/.service — bỏ qua (chạy tay: sudo freshclam)"
fi

# AppArmor: bật sẵn (Ubuntu/Mint thường đã bật; đây là lớp bảo vệ bổ sung cho bytwx-security)
if [ -f /lib/systemd/system/apparmor.service ] || [ -f /usr/lib/systemd/system/apparmor.service ]; then
  systemctl enable apparmor.service >/dev/null 2>&1 || true
  log "Đã bật apparmor.service (hồ sơ AppArmor có hiệu lực sau khi khởi động)"
else
  log "Không thấy apparmor.service — bỏ qua (gói apparmor vẫn được cài)"
fi

# UFW: bật sẵn tường lửa mặc định (chặn vào, cho ra) — BẢO ĐẢM có hiệu lực sau khi boot
if command -v ufw >/dev/null 2>&1; then
  ufw default deny incoming >/dev/null 2>&1 || true
  ufw default allow outgoing >/dev/null 2>&1 || true
  # Cổng LocalSend (gửi tệp với điện thoại trong Wi-Fi nội bộ) — CHỈ trong mạng LAN,
  # không mở cho Internet. Dọn rule toàn cục cũ (nếu có) rồi thêm 3 dải mạng riêng × TCP/UDP.
  ufw delete allow 53317/tcp >/dev/null 2>&1 || true
  ufw delete allow 53317/udp >/dev/null 2>&1 || true
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    ufw allow from "$net" to any port 53317 proto tcp >/dev/null 2>&1 || true
    ufw allow from "$net" to any port 53317 proto udp >/dev/null 2>&1 || true
  done
  if ufw --force enable >/dev/null 2>&1; then
    log "UFW đã bật mặc định (deny incoming, allow outgoing)"
    log "Đã mở cổng 53317 cho LocalSend — chỉ trong mạng LAN (192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12)"
  else
    warn "ufw --force enable lỗi trong chroot — ghi ENABLED=yes vào /etc/ufw/ufw.conf"
  fi
  # Bảo đảm chắc chắn ENABLED=yes (kể cả khi ufw --force enable không ghi được)
  if [ -f /etc/ufw/ufw.conf ]; then
    if grep -q '^ENABLED=' /etc/ufw/ufw.conf; then
      sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf || true
    else
      printf '\nENABLED=yes\n' >> /etc/ufw/ufw.conf || true
    fi
  else
    mkdir -p /etc/ufw
    printf 'ENABLED=yes\n' > /etc/ufw/ufw.conf || true
  fi
  # ufw.service: enable qua systemctl + symlink dự phòng vào multi-user.target.wants
  systemctl enable ufw.service >/dev/null 2>&1 || true
  UFW_UNIT=""
  for u in /lib/systemd/system/ufw.service /usr/lib/systemd/system/ufw.service; do
    [ -f "$u" ] && UFW_UNIT="$u" && break
  done
  if [ -n "$UFW_UNIT" ]; then
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sf "$UFW_UNIT" /etc/systemd/system/multi-user.target.wants/ufw.service || true
    log "Đã bật ufw.service lúc khởi động (symlink multi-user.target.wants)"
  else
    warn "không thấy unit ufw.service — UFW vẫn bật nhờ ENABLED=yes + lệnh ufw khi cần"
  fi
else
  warn "không có lệnh ufw — bỏ qua bật tường lửa"
fi

# GRUB: menu 3 giây, tên phân phối BytwX, thêm quiet splash nếu thiếu (giữ nguyên nhân kernel cũ làm fallback)
if [ -f /etc/default/grub ]; then
  [ -f /etc/default/grub.bytwx-original ] || cp /etc/default/grub /etc/default/grub.bytwx-original
  if grep -q '^GRUB_TIMEOUT=' /etc/default/grub; then
    sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=3/' /etc/default/grub
  else
    echo 'GRUB_TIMEOUT=3' >> /etc/default/grub
  fi
  if grep -q '^GRUB_TIMEOUT_STYLE=' /etc/default/grub; then
    sed -i 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=menu/' /etc/default/grub
  else
    echo 'GRUB_TIMEOUT_STYLE=menu' >> /etc/default/grub
  fi
  if grep -q '^GRUB_DISTRIBUTOR=' /etc/default/grub; then
    sed -i 's/^GRUB_DISTRIBUTOR=.*/GRUB_DISTRIBUTOR="BytwX"/' /etc/default/grub
  else
    echo 'GRUB_DISTRIBUTOR="BytwX"' >> /etc/default/grub
  fi
  # quiet splash: kiểm tra ĐỘC LẬP từng cờ — thiếu cờ nào thêm cờ đó (Plymouth cần splash,
  # boot êm cần quiet; có thể thiếu riêng một cờ trên một số cấu hình).
  if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub; then
    cur="$(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub | tail -n1 \
      | sed 's/^GRUB_CMDLINE_LINUX_DEFAULT=//; s/^"//; s/"$//')"
    new="$cur"
    case " $new " in *" quiet "*) : ;; *) new="quiet $new" ;; esac
    case " $new " in *" splash "*) : ;; *) new="$new splash" ;; esac
    if [ "$new" != "$cur" ]; then
      sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=.*|GRUB_CMDLINE_LINUX_DEFAULT=\"$new\"|" /etc/default/grub || true
      log "GRUB: đã bổ sung cờ boot còn thiếu vào GRUB_CMDLINE_LINUX_DEFAULT ($cur -> $new)"
    fi
  else
    echo 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"' >> /etc/default/grub
  fi
  if command -v update-grub >/dev/null 2>&1; then
    if update-grub > /tmp/update-grub.log 2>&1; then
      log "Đã cập nhật GRUB (menu 3 giây, thương hiệu BytwX)"
    else
      warn "update-grub lỗi trong chroot (xem /tmp/update-grub.log) — cấu hình /etc/default/grub đã ghi, sẽ áp dụng khi cập nhật kernel"
    fi
  else
    log "Không có update-grub trong rootfs — cấu hình GRUB sẽ được dùng khi grub-mkconfig chạy trên máy thật"
  fi
fi

# ==========================================================================
# 7) Tiếng Việt + giờ Hà Nội: múi giờ, locale, fcitx5-unikey, Starship
# ==========================================================================
log "Đặt múi giờ Asia/Ho_Chi_Minh (giờ Hà Nội, UTC+7)"
ln -sf /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
echo "Asia/Ho_Chi_Minh" > /etc/timezone
# timedatectl có thể không chạy trong chroot (systemd không hoạt động) — symlink ở trên là đủ
command -v timedatectl >/dev/null 2>&1 && timedatectl set-timezone Asia/Ho_Chi_Minh >/dev/null 2>&1 || true

# Ghi/ghi đè 1 khóa trong /etc/environment (đọc bởi PAM cho mọi phiên GUI/terminal)
set_env_file() {
  local key="$1" val="$2" f=/etc/environment
  touch "$f"
  if grep -q "^${key}=" "$f" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${val}|" "$f"
  else
    printf '%s=%s\n' "$key" "$val" >> "$f"
  fi
}
# TZ: bảo đảm mọi ứng dụng (kể cả phiên live) thấy giờ Hà Nội dù /etc/localtime bị ghi đè
set_env_file TZ Asia/Ho_Chi_Minh
# Qt theo giao diện GTK Fluent (dùng plugin gtk3 của qt5-gtk-platformtheme/qt6-gtk-platformtheme nếu có)
set_env_file QT_QPA_PLATFORMTHEME gtk3
# Con trỏ chuột thống nhất cho mọi toolkit (GTK, Qt, Electron/Flatpak, XWayland…)
set_env_file XCURSOR_THEME "$CURSOR_THEME"
set_env_file XCURSOR_SIZE 24

# --- 7a) Cắt bớt ngôn ngữ: chỉ giữ 8 locale ---
# Tiếng Anh + Tiếng Việt + 6 ngôn ngữ phổ biến: Pháp, Đức, Tây Ban Nha, Nhật, Hàn, Trung (giản thể)
KEEP_LOCALES=(
  "en_US.UTF-8"
  "vi_VN.UTF-8"
  "fr_FR.UTF-8"
  "de_DE.UTF-8"
  "es_ES.UTF-8"
  "ja_JP.UTF-8"
  "ko_KR.UTF-8"
  "zh_CN.UTF-8"
)
KEEP_LOCALE_RE='^(en|vi|fr|de|es|ja|ko)(_[A-Za-z0-9]+)?(@[A-Za-z0-9]+)?$|^zh_(CN|SG|Hans)(@.*|_.*)?$'
KEEP_LANGPK_RE='^(en|vi|fr|de|es|ja|ko|zh-hans|zh-hant|zh)(-base)?$'

# 1) Gỡ các gói language-pack-* không nằm trong danh sách giữ
mapfile -t RM_LANG_PKGS < <(
  dpkg-query -W -f='${Package}\n' 'language-pack-*' 2>/dev/null | while IFS= read -r p; do
    rest="${p#language-pack-}"
    rest="${rest#gnome-}"
    rest="${rest#kde-}"
    if [[ ! "$rest" =~ $KEEP_LANGPK_RE ]]; then echo "$p"; fi
  done
)
if [ "${#RM_LANG_PKGS[@]}" -gt 0 ]; then
  log "Gỡ ${#RM_LANG_PKGS[@]} gói ngôn ngữ không dùng: ${RM_LANG_PKGS[*]}"
  apt-get purge -y "${RM_LANG_PKGS[@]}" >/tmp/lang-purge.log 2>&1 \
    || warn "gỡ một số gói language-pack-* thất bại (xem /tmp/lang-purge.log) — vẫn tiếp tục lọc file dịch"
fi

# 2) Sinh lại locale chỉ với 8 ngôn ngữ giữ lại
if command -v locale-gen >/dev/null 2>&1; then
  if [ -f /etc/locale.gen ] && [ ! -f /etc/locale.gen.mint-original ]; then
    cp /etc/locale.gen /etc/locale.gen.mint-original
  fi
  {
    echo "# BytwX — chỉ giữ 8 ngôn ngữ: English, Tiếng Việt, Français, Deutsch, Español, 日本語, 한국어, 中文(简体)"
    for l in "${KEEP_LOCALES[@]}"; do echo "$l UTF-8"; done
  } > /etc/locale.gen
  if ! locale-gen --purge >/tmp/locale-gen.log 2>&1; then
    locale-gen >/tmp/locale-gen.log 2>&1 || warn "locale-gen lỗi (xem /tmp/locale-gen.log) — vẫn tiếp tục"
  fi
fi

# 3) Lọc bản dịch/hướng dẫn/man của các ngôn ngữ không giữ (chỉ xóa thư mục ngôn ngữ, giữ file gốc)
prune_lang_dirs() {
  local root="$1" keep_re="$2" label="$3"
  [ -d "$root" ] || return 0
  local removed=0 d name
  while IFS= read -r -d '' d; do
    name="$(basename "$d")"
    if [[ ! "$name" =~ $keep_re ]]; then
      rm -rf "$d" && removed=$((removed + 1))
    fi
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
  log "  lọc ngôn ngữ $label: bỏ $removed thư mục không dùng"
}
prune_lang_dirs /usr/share/locale          "$KEEP_LOCALE_RE" "/usr/share/locale"
prune_lang_dirs /usr/share/locale-langpack "$KEEP_LOCALE_RE" "/usr/share/locale-langpack"
prune_lang_dirs /usr/share/help            '^(C|en.*|vi.*|fr.*|de.*|es.*|ja.*|ko.*|zh_CN.*|zh_Hans.*)$' "/usr/share/help"
prune_lang_dirs /usr/share/man             '^(man[0-9a-z]*|(en|vi|fr|de|es|ja|ko)([._@].*)?|zh_(CN|SG|Hans).*)$' "/usr/share/man"
log "Ngôn ngữ giữ lại (8): English, Tiếng Việt, Français, Deutsch, Español, 日本語, 한국어, 中文(简体)"

# Locale tiếng Việt
if locale -a 2>/dev/null | grep -qi '^vi_VN\.utf-\?8$'; then
  cat > /etc/default/locale <<'EOF'
LANG=vi_VN.UTF-8
LANGUAGE=vi:en
LC_NUMERIC=vi_VN.UTF-8
LC_TIME=vi_VN.UTF-8
LC_MONETARY=vi_VN.UTF-8
LC_PAPER=vi_VN.UTF-8
LC_NAME=vi_VN.UTF-8
LC_ADDRESS=vi_VN.UTF-8
LC_TELEPHONE=vi_VN.UTF-8
LC_MEASUREMENT=vi_VN.UTF-8
EOF
  log "Locale mặc định: vi_VN.UTF-8"
else
  warn "Không tạo được locale vi_VN.UTF-8 — giữ locale mặc định"
fi

# Biến môi trường ngôn ngữ + bộ gõ cho mọi phiên (GUI, terminal, Flatpak)
set_env_file LANG vi_VN.UTF-8
set_env_file LANGUAGE vi:en
set_env_file GTK_IM_MODULE fcitx
set_env_file QT_IM_MODULE fcitx
set_env_file XMODIFIERS @im=fcitx
set_env_file SDL_IM_MODULE fcitx

# fcitx5: biến môi trường + autostart + profile Unikey cho mọi user
if [ -x /usr/bin/fcitx5 ]; then
  cat > /etc/X11/Xsession.d/70bytwx-im <<'EOF'
# BytwX — bộ gõ tiếng Việt fcitx5 (Unikey) cho mọi phiên X
if [ -x /usr/bin/fcitx5 ]; then
  export GTK_IM_MODULE=fcitx
  export QT_IM_MODULE=fcitx
  export XMODIFIERS=@im=fcitx
  export SDL_IM_MODULE=fcitx
  export GLFW_IM_MODULE=ibus
fi
EOF
  cat > /etc/xdg/autostart/bytwx-fcitx5.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Fcitx 5 (BytwX)
Comment=Bộ gõ tiếng Việt Unikey
Exec=fcitx5 -d --replace
Icon=fcitx
Terminal=false
NoDisplay=true
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
EOF
  write_fcitx_profile() {
    local home="$1" owner="${2:-}"
    [ -d "$home" ] || return 0
    mkdir -p "$home/.config/fcitx5"
    cat > "$home/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=unikey

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=unikey
Layout=

[GroupOrder]
0=Default
EOF
    # Bật sẵn bộ gõ + phím chuyển Anh/Việt: Ctrl+Space (và Super+Space)
    cat > "$home/.config/fcitx5/config" <<'EOF'
[Behavior]
ActiveByDefault=True
ShareInputState=No
PreeditEnabledByDefault=True
ShowInputMethodInformation=True
CompactInputMethodInformation=True

[Hotkey]
EnumerateWithTriggerKeys=True

[Hotkey/TriggerKeys]
0=Control+space
1=Super+space
EOF
    if [ -n "$owner" ]; then
      chown -R "$owner" "$home/.config/fcitx5" || true
    fi
  }
  if [ -d /etc/skel ]; then
    write_fcitx_profile /etc/skel
  fi
  for h in /home/*; do
    [ -d "$h" ] || continue
    owner="$(stat -c '%u:%g' "$h")"
    write_fcitx_profile "$h" "$owner"
  done
  log "Đã cấu hình fcitx5 + Unikey (profile, env, autostart)"
else
  warn "Không thấy /usr/bin/fcitx5 — bỏ qua cấu hình bộ gõ"
fi

# Starship prompt (binary do build.sh tải vào /usr/bin/starship; thiếu thì bỏ qua)
STARSHIP_LINE='if [ -x /usr/bin/starship ] && [ -n "$PS1" ]; then eval "$(/usr/bin/starship init bash)"; fi'
add_starship_to_bashrc() {
  local rc="$1"
  [ -f "$rc" ] || return 0
  grep -q 'BytwX — Starship prompt' "$rc" && return 0
  printf '\n# BytwX — Starship prompt\n%s\n' "$STARSHIP_LINE" >> "$rc"
}
add_starship_to_bashrc /etc/skel/.bashrc
add_starship_to_bashrc /root/.bashrc
for h in /home/*; do
  [ -d "$h" ] || continue
  add_starship_to_bashrc "$h/.bashrc"
  chown "$(stat -c '%u:%g' "$h")" "$h/.bashrc" 2>/dev/null || true
done

# ==========================================================================
# 8) Plymouth theme BytwX (logo BytwX trên nền SÁNG phẳng) — có fallback an toàn
# ==========================================================================
if [ -d /usr/share/plymouth/themes ] && [ -s /usr/share/backgrounds/bytwx/bytwx-logo-256.png ]; then
  PTHEME=/usr/share/plymouth/themes/bytwx
  mkdir -p "$PTHEME"
  # Logo ĐEN trên nền sáng (khớp mặc định LIGHT MODE của hệ thống; bản trắng dành cho Dark)
  if [ -s /usr/share/backgrounds/bytwx/bytwx-logo-256.png ]; then
    cp /usr/share/backgrounds/bytwx/bytwx-logo-256.png "$PTHEME/bytwx-logo.png"
  else
    cp /usr/share/backgrounds/bytwx/bytwx-logo-white-256.png "$PTHEME/bytwx-logo.png"
  fi
  cat > "$PTHEME/bytwx.plymouth" <<'EOF'
[Plymouth Theme]
Name=BytwX
Description=BytwX boot splash — logo BytwX trên nền sáng phẳng
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/bytwx
ScriptFile=/usr/share/plymouth/themes/bytwx/bytwx.script
EOF
  cat > "$PTHEME/bytwx.script" <<'EOF'
Window.SetBackgroundTopColor (0.953, 0.953, 0.953);
Window.SetBackgroundBottomColor (0.894, 0.894, 0.898);

logo.image = Image ("bytwx-logo.png");
logo.sprite = Sprite (logo.image);
logo.sprite.SetX (Window.GetWidth () / 2 - logo.image.GetWidth () / 2);
logo.sprite.SetY (Window.GetHeight () / 2 - logo.image.GetHeight () / 2);

message_sprite = Sprite ();
message_sprite.SetPosition (Window.GetWidth () / 2, Window.GetHeight () * 0.70, 1);

fun message_callback (text) {
    my_image = Image.Text (text, 0.12, 0.12, 0.14, 1, "Sans 12");
    message_sprite.SetImage (my_image);
    message_sprite.SetX (Window.GetWidth () / 2 - my_image.GetWidth () / 2);
}
Plymouth.SetMessageFunction (message_callback);

fun display_normal_callback () { message_sprite.SetOpacity (0); }
fun display_password_callback (prompt, bullets) {
    message_sprite.SetOpacity (1);
    message_callback (prompt);
}
Plymouth.SetDisplayNormalFunction (display_normal_callback);
Plymouth.SetDisplayPasswordFunction (display_password_callback);
EOF
  # Đăng ký theme vào update-alternatives với ưu tiên cao (200) TRƯỚC khi rebuild initramfs,
  # để Plymouth không quay về theme mặc định (text/spinner) khi gói plymouth cập nhật.
  if command -v update-alternatives >/dev/null 2>&1; then
    if update-alternatives --install /usr/share/plymouth/themes/default.plymouth \
         default.plymouth "$PTHEME/bytwx.plymouth" 200 >/dev/null 2>&1; then
      update-alternatives --set default.plymouth "$PTHEME/bytwx.plymouth" >/dev/null 2>&1 || true
      log "Đã đăng ký Plymouth theme bytwx vào update-alternatives (ưu tiên 200)"
    else
      warn "update-alternatives default.plymouth thất bại — vẫn thử plymouth-set-default-theme"
    fi
  fi
  if [ -x /usr/sbin/plymouth-set-default-theme ]; then
    if /usr/sbin/plymouth-set-default-theme bytwx >/dev/null 2>&1; then
      log "Đã đặt Plymouth theme = bytwx (rebuild initramfs...)"
      if update-initramfs -u -k all > /tmp/initramfs.log 2>&1; then
        log "Đã rebuild initramfs với Plymouth theme BytwX"
      else
        warn "update-initramfs lỗi (xem /tmp/initramfs.log) — theme đã đặt nhưng có thể chỉ hiện sau khi cập nhật kernel"
      fi
    else
      warn "plymouth-set-default-theme thất bại — giữ theme Plymouth cũ"
    fi
  else
    # không có plymouth-set-default-theme: ghi thẳng cấu hình
    mkdir -p /etc/plymouth
    if [ -f /etc/plymouth/plymouthd.conf ] && grep -q '^Theme=' /etc/plymouth/plymouthd.conf; then
      sed -i 's/^Theme=.*/Theme=bytwx/' /etc/plymouth/plymouthd.conf
    else
      printf '\n[Daemon]\nTheme=bytwx\n' >> /etc/plymouth/plymouthd.conf 2>/dev/null || true
    fi
  fi
else
  warn "Bỏ qua Plymouth theme (thiếu thư mục theme hoặc logo BytwX)"
fi

# ==========================================================================
# 9) Icon cache + desktop database
# ==========================================================================
for icon_dir in /usr/share/icons/hicolor /usr/share/icons/BytwX /usr/share/icons/BytwX-dark \
                /usr/share/icons/Win11 /usr/share/icons/Win11-dark \
                /usr/share/icons/Fluent-dark /usr/share/icons/Fluent \
                /usr/share/icons/Bibata-Modern-Ice /usr/share/icons/Bibata-Modern-Classic; do
  if [ -d "$icon_dir" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "$icon_dir" >/dev/null 2>&1 \
      && log "Đã dựng lại icon cache: $icon_dir" \
      || warn "gtk-update-icon-cache lỗi: $icon_dir"
  fi
done
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications >/dev/null 2>&1 || true
fi

# Ứng dụng mặc định cho tệp Windows (.exe): trợ lý bytwx-exe-helper (chỉ áp dụng khi gói đã cài)
if [ -x /usr/bin/bytwx-exe-helper ]; then
  MA=/etc/xdg/mimeapps.list
  touch "$MA"
  [ -f "$MA.bytwx-original" ] || cp "$MA" "$MA.bytwx-original" 2>/dev/null || true
  python3 - "$MA" <<'PYEOF'
import io, sys
path = sys.argv[1]
want = {
    "application/x-ms-dos-executable": "bytwx-exe-helper.desktop",
    "application/x-msdownload": "bytwx-exe-helper.desktop",
    "application/vnd.microsoft.portable-executable": "bytwx-exe-helper.desktop",
}
lines = io.open(path, encoding="utf-8", errors="replace").read().splitlines()
out = []
in_default = False      # theo dõi section hiện tại — CHỈ đụng [Default Applications]
have_default = False
for ln in lines:
    s = ln.strip()
    if s.startswith("[") and s.endswith("]"):
        if s == "[Default Applications]":
            if have_default:
                in_default = True   # header trùng lặp: bỏ header, vẫn lọc khóa dưới nó
                continue
            have_default = True
            in_default = True
        else:
            in_default = False
        out.append(ln)
        continue
    # Chỉ lọc khóa của mình trong [Default Applications]; Added Associations giữ nguyên
    if in_default and "=" in ln and ln.split("=", 1)[0].strip() in want:
        continue
    out.append(ln)
if not have_default:
    out.append("[Default Applications]")
idx = next(i for i, l in enumerate(out) if l.strip() == "[Default Applications]") + 1
for k, v in want.items():
    out.insert(idx, "%s=%s" % (k, v))
    idx += 1
io.open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
PYEOF
  log "Đã đặt bytwx-exe-helper làm ứng dụng mặc định cho tệp .exe (/etc/xdg/mimeapps.list)"
fi

# ==========================================================================
# 10) Dọn dẹp trước khi nén
# ==========================================================================
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/* \
       /tmp/bytwx /tmp/fluent-gtk /tmp/win11-icon /tmp/fluent-icon /tmp/graphite* \
       /tmp/fluent-gtk-install.log /tmp/win11-icon-install.log /tmp/fluent-icon-install.log \
       /tmp/opt-*.log /tmp/initramfs.log /tmp/update-grub.log \
       /tmp/lang-purge.log /tmp/locale-gen.log
log "Xong — rootfs BytwX ${OS_VERSION} sẵn sàng để nén lại."
