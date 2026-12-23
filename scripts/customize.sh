#!/usr/bin/env bash
# language: bash · file: scripts/customize.sh · target: chạy BÊN TRONG chroot do build.sh tạo (quyền root)
# BytwX 0.2 — tùy biến hệ thống trong chroot:
#   1) Branding an toàn: os-release (etc + usr/lib), lsb-release, issue, issue.net, motd, .desktop
#   2) Gói APT: bắt buộc (packages-add), gỡ (packages-remove), tùy chọn từng gói (packages-optional)
#   3) Gói .deb tự build (BytwX-Packages) + apt-mark hold
#   4) Theme Graphite-Dark + icon Papirus-Dark + font Inter/JetBrains Mono + con trỏ Bibata (có fallback)
#   5) zram (zstd) + sysctl bộ nhớ + sysctl bảo mật
#   6) Tối ưu SSD/log: fstrim.timer, journald 150 MB, tắt dịch vụ thừa, bật UFW mặc định
#   7) Tiếng Việt: locale, múi giờ, fcitx5-unikey (profile + env + autostart), Starship prompt
#   8) Plymouth theme BytwX (có fallback an toàn) + icon cache + dọn dẹp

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

[ "$(id -u)" = 0 ] || { echo "customize.sh phải chạy dưới root (bên trong chroot)"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

# ==========================================================================
# 1) Branding an toàn
# ==========================================================================
# KHÔNG thay nguyên file os-release: chỉ nối khối override vào cuối (giá trị sau ghi đè),
# giữ VERSION_ID / VERSION_CODENAME / UBUNTU_CODENAME / ID_LIKE của Mint cho APT + công cụ Mint.
brand_os_release() {
  local f="$1"
  [ -f "$f" ] || return 0
  if grep -q "^ID=${OS_ID}$" "$f"; then
    return 0
  fi
  [ -f "${f}.mint-original" ] || cp "$f" "${f}.mint-original"
  cat >> "$f" <<EOF

# --- BytwX branding (append-override: giá trị sau ghi đè giá trị trước) ---
NAME="${OS_NAME}"
ID="${OS_ID}"
ID_LIKE="ubuntu debian"
VERSION="${OS_VERSION} (Adrien)"
VERSION_CODENAME=adrien
UBUNTU_CODENAME=resolute
PRETTY_NAME="${OS_NAME} ${OS_VERSION}"
HOME_URL="${OS_REPO_URL}"
SUPPORT_URL="${OS_REPO_URL}"
BUG_REPORT_URL="${OS_REPO_URL}/issues"
PRIVACY_POLICY_URL="${OS_REPO_URL}"
EOF
}
brand_os_release /etc/os-release
brand_os_release /usr/lib/os-release
log "os-release: $(grep '^PRETTY_NAME=' /etc/os-release | tail -n1)"

if [ -f /etc/lsb-release ]; then
  sed -i "s/^DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION=\"${OS_NAME} ${OS_VERSION}\"/" /etc/lsb-release || true
fi

# issue / issue.net / motd
printf '%s %s \\n \\l\n\n' "$OS_NAME" "$OS_VERSION" > /etc/issue
printf '%s %s\n' "$OS_NAME" "$OS_VERSION" > /etc/issue.net
cat > /etc/motd <<EOF

  ${OS_NAME} ${OS_VERSION}  —  Linux Mint 27 "Adrien" XFCE remaster
  ------------------------------------------------------------------
  bytwx-info      thông tin hệ thống (kernel, RAM, zram, CPU, ổ đĩa)
  bytwx-center    trung tâm vận hành (cài app, dịch vụ, cập nhật, Timeshift)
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

# ==========================================================================
# 2) Gói APT
# ==========================================================================
list_pkgs() { grep -Ev '^\s*(#|$)' "$1" 2>/dev/null || true; }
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

# Hậu kiểm gói lõi — thiếu là DỪNG BUILD (không phát hành ISO thiếu tiếng Việt/theme/icon)
CORE_MISSING=""
for p in papirus-icon-theme fonts-inter fonts-noto-color-emoji fonts-jetbrains-mono \
         language-pack-vi fcitx5 fcitx5-unikey flameshot btop sassc clamav ufw timeshift; do
  dpkg -s "$p" >/dev/null 2>&1 || CORE_MISSING="$CORE_MISSING $p"
done
if [ -n "$CORE_MISSING" ]; then
  log "LỖI: thiếu gói lõi của BytwX 0.2:$CORE_MISSING — dừng build."
  exit 1
fi
log "Hậu kiểm gói lõi OK (icon, font, tiếng Việt, fcitx5, flameshot, btop)"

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
fi

# ==========================================================================
# 4) Theme / icon / font / con trỏ (có fallback nếu thiếu)
# ==========================================================================
THEME="Graphite-Dark"
ICON_THEME="Papirus-Dark"
CURSOR_THEME="Bibata-Modern-Ice"
FONT="Inter 10"
FONT_BOLD="Inter Bold 10"
MONO_FONT="JetBrains Mono 10"
TERM_FONT="JetBrains Mono 11"

# Graphite-Dark: source được build.sh chép vào /tmp/graphite (CI checkout vinceliuice/Graphite-gtk-theme)
if [ -f /tmp/graphite/install.sh ]; then
  log "Cài theme Graphite-Dark (tông xám than, bo rimless)..."
  if bash /tmp/graphite/install.sh -d /usr/share/themes -t default -c dark -s standard \
        --tweaks darker rimless > /tmp/graphite-install.log 2>&1; then
    # install.sh có cài kèm app "gnome-theme-switcher" của upstream — không cần cho BytwX
    rm -f /usr/bin/gnome-theme-switcher /usr/share/applications/org.gnome.GTK4ThemeSwitcher.desktop || true
    log "  Graphite-Dark đã cài"
  else
    warn "install.sh Graphite lỗi — xem log, sẽ fallback theme"
    tail -n 15 /tmp/graphite-install.log || true
  fi
fi
if [ ! -d /usr/share/themes/Graphite-Dark ]; then
  warn "Không có /usr/share/themes/Graphite-Dark — fallback Adwaita-dark"
  THEME="Adwaita-dark"
  FONT_BOLD="Sans Bold 10"
fi

if [ ! -d /usr/share/icons/Papirus-Dark ]; then
  warn "Không có Papirus-Dark — fallback Adwaita"
  ICON_THEME="Adwaita"
fi
if [ ! -d "/usr/share/icons/${CURSOR_THEME}" ]; then
  warn "Không có ${CURSOR_THEME} — fallback DMZ-White/Adwaita"
  if [ -d /usr/share/icons/DMZ-White ]; then CURSOR_THEME="DMZ-White"; else CURSOR_THEME="Adwaita"; fi
fi
if command -v fc-list >/dev/null 2>&1 && ! fc-list 2>/dev/null | grep -qi 'Inter'; then
  warn "Không thấy font Inter — fallback Noto Sans"
  FONT="Noto Sans 10"; FONT_BOLD="Noto Sans Bold 10"
fi
if command -v fc-list >/dev/null 2>&1 && ! fc-list 2>/dev/null | grep -qi 'JetBrains Mono'; then
  warn "Không thấy JetBrains Mono — fallback DejaVu Sans Mono"
  MONO_FONT="DejaVu Sans Mono 10"; TERM_FONT="DejaVu Sans Mono 11"
fi

# Con trỏ mặc định cho X11 (mọi toolkit đọc /usr/share/icons/default/index.theme)
mkdir -p /usr/share/icons/default
printf '[Icon Theme]\nInherits=%s\n' "$CURSOR_THEME" > /usr/share/icons/default/index.theme

# Áp giá trị cuối (hoặc fallback) vào cấu hình XFCE của /etc/skel + mọi home hiện có
for cfg in /etc/skel/.config /home/*/.config; do
  [ -d "$cfg" ] || continue
  for f in "$cfg"/xfce4/xfconf/xfce-perchannel-xml/*.xml; do
    [ -f "$f" ] || continue
    sed -i \
      -e "s/Graphite-Dark/${THEME}/g" \
      -e "s/Papirus-Dark/${ICON_THEME}/g" \
      -e "s/Bibata-Modern-Ice/${CURSOR_THEME}/g" \
      -e "s/Inter Bold 10/${FONT_BOLD}/g" \
      -e "s/\"Inter 10\"/\"${FONT}\"/g" \
      -e "s/JetBrains Mono 10/${MONO_FONT}/g" \
      "$f" || true
  done
  if [ -f "$cfg/xfce4/terminal/terminalrc" ]; then
    sed -i "s/^FontName=.*/FontName=${TERM_FONT}/" "$cfg/xfce4/terminal/terminalrc" || true
  fi
done

# LightDM slick-greeter: đồng bộ theme/cursor/font (nếu file do Desktop chép vào)
if [ -f /etc/lightdm/slick-greeter.conf ]; then
  sed -i \
    -e "s/^theme-name=.*/theme-name=${THEME}/" \
    -e "s/^icon-theme-name=.*/icon-theme-name=${ICON_THEME}/" \
    -e "s/^cursor-theme-name=.*/cursor-theme-name=${CURSOR_THEME}/" \
    -e "s/^font-name=.*/font-name=${FONT}/" \
    /etc/lightdm/slick-greeter.conf || true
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
  if [ -f /lib/systemd/system/zramswap.service ]; then
    systemctl enable zramswap.service >/dev/null 2>&1 || true
  else
    warn "không thấy zramswap.service — kiểm tra lại gói zram-tools"
  fi
else
  warn "BỎ QUA zram: zram-tools chưa được cài"
fi

log "Ghi /etc/sysctl.d/99-bytwx.conf (tối ưu zram + SSD)"
cat > /etc/sysctl.d/99-bytwx.conf <<'EOF'
# BytwX — tối ưu bộ nhớ cho máy ít RAM, đi cùng zram + SSD
# page-cluster=0       : không gộp trang khi swap vào zram (nén theo trang, truy cập nhanh hơn)
vm.page-cluster = 0
# swappiness=150       : chủ động swap vào zram (zram rẻ hơn đĩa; kernel >= 5.8 cho phép tới 200)
vm.swappiness = 150
# vfs_cache_pressure=60: giữ cache inode/dentry lâu hơn một chút cho XFCE mượt, không giữ quá lâu
vm.vfs_cache_pressure = 60
# Ghi đĩa theo lô vừa phải — giảm giật khi copy file lớn, vẫn bảo vệ dữ liệu
vm.dirty_background_ratio = 5
vm.dirty_ratio = 15
EOF
# Tinh chỉnh bảo mật đã nằm trong overlay/etc/sysctl.d/99-bytwx-security.conf (build.sh chép sẵn)
if [ ! -f /etc/sysctl.d/99-bytwx-security.conf ]; then
  cat > /etc/sysctl.d/99-bytwx-security.conf <<'EOF'
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.kexec_load_disabled = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.secure_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
net.ipv6.conf.all.accept_redirects = 0
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
kernel.yama.ptrace_scope = 1
EOF
fi
sysctl -p /etc/sysctl.d/99-bytwx.conf >/dev/null 2>&1 || true
sysctl -p /etc/sysctl.d/99-bytwx-security.conf >/dev/null 2>&1 || true

# ==========================================================================
# 6) Tối ưu SSD/log + dịch vụ nền + UFW mặc định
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

# Tắt dịch vụ RÕ RÀNG thừa trên máy bàn phổ thông; KHÔNG đụng NetworkManager,
# pipewire/pulseaudio, dbus, lightdm, bluetooth (bluetooth tắt/bật trong bytwx-center).
for unit in avahi-daemon cups-browsed ModemManager; do
  if [ -f "/lib/systemd/system/${unit}.service" ] || [ -f "/usr/lib/systemd/system/${unit}.service" ] \
     || [ -f "/etc/systemd/system/${unit}.service" ]; then
    systemctl disable "${unit}.service" >/dev/null 2>&1 || true
    log "Đã tắt dịch vụ nền '$unit' (có thể bật lại trong bytwx-center → Dịch vụ)"
  else
    log "Không thấy '$unit' — bỏ qua"
  fi
done

# UFW: bật sẵn tường lửa mặc định (chặn vào, cho ra)
if command -v ufw >/dev/null 2>&1; then
  ufw default deny incoming >/dev/null 2>&1 || true
  ufw default allow outgoing >/dev/null 2>&1 || true
  if ufw --force enable >/dev/null 2>&1; then
    log "UFW đã bật mặc định (deny incoming, allow outgoing)"
  else
    warn "ufw --force enable lỗi trong chroot — vẫn ghi ENABLED=yes vào /etc/ufw/ufw.conf"
    sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf 2>/dev/null || true
  fi
  systemctl enable ufw.service >/dev/null 2>&1 || true
else
  warn "không có lệnh ufw — bỏ qua bật tường lửa"
fi

# ==========================================================================
# 7) Tiếng Việt: múi giờ, locale, fcitx5-unikey, Starship
# ==========================================================================
log "Đặt múi giờ Asia/Ho_Chi_Minh"
ln -sf /usr/share/zoneinfo/Asia/Ho_Chi_Minh /etc/localtime
echo "Asia/Ho_Chi_Minh" > /etc/timezone

# Locale tiếng Việt
if command -v locale-gen >/dev/null 2>&1; then
  grep -q '^vi_VN.UTF-8' /etc/locale.gen 2>/dev/null || echo 'vi_VN.UTF-8 UTF-8' >> /etc/locale.gen
  sed -i 's/^# *vi_VN.UTF-8/vi_VN.UTF-8/' /etc/locale.gen 2>/dev/null || true
  locale-gen vi_VN.UTF-8 >/dev/null 2>&1 || locale-gen >/dev/null 2>&1 || true
fi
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
  log "Locale: vi_VN.UTF-8"
else
  warn "Không tạo được locale vi_VN.UTF-8 — giữ locale mặc định"
fi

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
# 8) Plymouth theme BytwX (logo BytwX trên nền đen phẳng) — có fallback an toàn
# ==========================================================================
if [ -d /usr/share/plymouth/themes ] && [ -s /usr/share/backgrounds/bytwx/bytwx-logo-256.png ]; then
  PTHEME=/usr/share/plymouth/themes/bytwx
  mkdir -p "$PTHEME"
  cp /usr/share/backgrounds/bytwx/bytwx-logo-256.png "$PTHEME/bytwx-logo.png"
  cat > "$PTHEME/bytwx.plymouth" <<'EOF'
[Plymouth Theme]
Name=BytwX
Description=BytwX boot splash — logo BytwX trên nền đen phẳng
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/bytwx
ScriptFile=/usr/share/plymouth/themes/bytwx/bytwx.script
EOF
  cat > "$PTHEME/bytwx.script" <<'EOF'
Window.SetBackgroundTopColor (0.04, 0.04, 0.05);
Window.SetBackgroundBottomColor (0.04, 0.04, 0.05);

logo.image = Image ("bytwx-logo.png");
logo.sprite = Sprite (logo.image);
logo.sprite.SetX (Window.GetWidth () / 2 - logo.image.GetWidth () / 2);
logo.sprite.SetY (Window.GetHeight () / 2 - logo.image.GetHeight () / 2);

message_sprite = Sprite ();
message_sprite.SetPosition (Window.GetWidth () / 2, Window.GetHeight () * 0.70, 1);

fun message_callback (text) {
    my_image = Image.Text (text, 0.82, 0.82, 0.84, 1, "Sans 12");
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
for icon_dir in /usr/share/icons/hicolor /usr/share/icons/Papirus-Dark; do
  if [ -d "$icon_dir" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "$icon_dir" >/dev/null 2>&1 \
      && log "Đã dựng lại icon cache: $icon_dir" \
      || warn "gtk-update-icon-cache lỗi: $icon_dir"
  fi
done
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications >/dev/null 2>&1 || true
fi

# ==========================================================================
# 10) Dọn dẹp trước khi nén
# ==========================================================================
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/* \
       /tmp/bytwx /tmp/graphite /tmp/graphite-install.log /tmp/opt-*.log /tmp/initramfs.log
log "Xong — rootfs BytwX ${OS_VERSION} sẵn sàng để nén lại."
