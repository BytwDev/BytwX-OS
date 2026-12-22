#!/usr/bin/env bash
# language: bash · file: scripts/customize.sh · target: chạy BÊN TRONG chroot do build.sh tạo (quyền root)
# v0.1 — tùy biến tối thiểu, đúng phạm vi Bytw chốt:
#   1/5 Branding os-release / lsb-release -> BytwX
#   2/5 Cài/gỡ gói theo config/packages-*.txt
#   3/5 Cài các gói .deb tự build (BytwX-Packages) + apt-mark hold
#   4/5 Bật zram (zstd)
#   5/5 Ghi sysctl tối ưu bộ nhớ /etc/sysctl.d/99-bytwx.conf
#   6/6 System Integration: tắt dịch vụ nền thừa (thận trọng, có kiểm tra unit)

set -euo pipefail

BYTWX_DIR="/tmp/bytwx"
# shellcheck source=/dev/null
[ -f "$BYTWX_DIR/os.env" ] && . "$BYTWX_DIR/os.env"

OS_NAME="${OS_NAME:-BytwX}"
OS_ID="${OS_ID:-bytwx}"
OS_VERSION="${OS_VERSION:-0.1}"
OS_REPO_URL="${OS_REPO_URL:-https://github.com/BytwDev/BytwX-OS}"

log() { echo "[bytwx-chroot] $*"; }

[ "$(id -u)" = 0 ] || { echo "customize.sh phải chạy dưới root (bên trong chroot)"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

# ---------- 1/4 Branding ----------
# KHÔNG thay nguyên file os-release: giữ các trường gốc của Mint (VERSION_ID,
# VERSION_CODENAME, UBUNTU_CODENAME, ID_LIKE...) để kho APT và công cụ Mint không vỡ.
# os-release ưu tiên GIÁ TRỊ XUẤT HIỆN SAU, nên chỉ cần nối khối override vào cuối file.
if ! grep -q "^ID=${OS_ID}$" /etc/os-release; then
  cp /etc/os-release /etc/os-release.mint-original
  cat >> /etc/os-release <<EOF

# --- BytwX branding (append-override: giá trị sau ghi đè giá trị trước) ---
NAME="${OS_NAME}"
ID="${OS_ID}"
VERSION="${OS_VERSION} (Adrien)"
PRETTY_NAME="${OS_NAME} ${OS_VERSION}"
HOME_URL="${OS_REPO_URL}"
SUPPORT_URL="${OS_REPO_URL}"
EOF
  # lsb-release: chỉ đổi dòng mô tả, giữ DISTRIB_ID / DISTRIB_CODENAME gốc
  # (mintsources, mintupdate... đọc các trường đó để chọn kho đúng)
  if [ -f /etc/lsb-release ]; then
    sed -i "s/^DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION=\"${OS_NAME} ${OS_VERSION}\"/" /etc/lsb-release
  fi
  log "Đã branding: $(grep PRETTY_NAME /etc/os-release)"
else
  log "os-release đã là BytwX — bỏ qua bước branding"
fi

# ---------- 2/5 Cài/gỡ gói theo config ----------
list_pkgs() { grep -Ev '^\s*(#|$)' "$1" 2>/dev/null || true; }
mapfile -t ADD_PKGS < <(list_pkgs "$BYTWX_DIR/packages-add.txt")
mapfile -t RM_PKGS  < <(list_pkgs "$BYTWX_DIR/packages-remove.txt")

if [ "${#ADD_PKGS[@]}" -gt 0 ] || [ "${#RM_PKGS[@]}" -gt 0 ]; then
  log "apt-get update ..."
  apt-get update -y
fi
if [ "${#ADD_PKGS[@]}" -gt 0 ]; then
  log "Cài thêm: ${ADD_PKGS[*]}"
  apt-get install -y "${ADD_PKGS[@]}"
fi
if [ "${#RM_PKGS[@]}" -gt 0 ]; then
  log "Gỡ bỏ: ${RM_PKGS[*]}"
  apt-get remove -y --purge "${RM_PKGS[@]}"
fi

# ---------- 3/5 Gói .deb tự build từ BytwX-Packages ----------
# build.sh đã nạp sẵn vào /tmp/custom-debs. Cài xong BẮT BUỘC apt-mark hold
# để "apt upgrade" không ghi đè mất bản custom (ràng buộc số 8 của agents.md).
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

# ---------- 4/5 zram (zstd) ----------
if dpkg -s zram-tools >/dev/null 2>&1; then
  log "Cấu hình zram: ALGO=zstd, PERCENT=50"
  cat > /etc/default/zramswap <<'EOF'
# BytwX — swap nén trên RAM: thuật toán zstd, kích thước 50% RAM, ưu tiên cao hơn swap đĩa
ALGO=zstd
PERCENT=50
PRIORITY=100
EOF
  # Chỉ enable khi unit thật sự tồn tại — script không gãy trên biến thể zram-tools
  if [ -f /lib/systemd/system/zramswap.service ]; then
    systemctl enable zramswap.service
  else
    log "CẢNH BÁO: không thấy zramswap.service — kiểm tra lại gói zram-tools"
  fi
else
  log "BỎ QUA zram: zram-tools chưa được cài (thêm 'zram-tools' vào config/packages-add.txt nếu muốn)"
fi

# ---------- 5/6 sysctl tối ưu bộ nhớ ----------
log "Ghi /etc/sysctl.d/99-bytwx.conf"
cat > /etc/sysctl.d/99-bytwx.conf <<'EOF'
# BytwX — tối ưu bộ nhớ cho máy ít RAM, đi cùng zram
# page-cluster=0       : không gộp trang khi swap vào zram (nén theo trang, truy cập nhanh hơn)
vm.page-cluster = 0
# swappiness=180       : chủ động swap vào zram (zram rẻ hơn đĩa nhiều; kernel >= 5.8 cho phép tới 200)
vm.swappiness = 180
# vfs_cache_pressure=50: giữ cache inode/dentry lâu hơn một chút cho XFCE mượt
vm.vfs_cache_pressure = 50
EOF

# ---------- 6/6 System Integration: dịch vụ nền (v0.1 — thận trọng) ----------
# Chỉ tắt dịch vụ RÕ RÀNG là thừa, luôn kiểm tra unit tồn tại trước (agents.md 6.1).
# TUYỆT ĐỐI không đụng: NetworkManager, pipewire/pulseaudio, dbus, lightdm, bluetooth.
for unit in avahi-daemon cups-browsed; do
  if [ -f "/lib/systemd/system/${unit}.service" ] || [ -f "/etc/systemd/system/${unit}.service" ]; then
    systemctl disable "${unit}.service" 2>/dev/null || true
    log "System Integration: đã tắt dịch vụ thừa '$unit'"
  else
    log "System Integration: không thấy '$unit' — bỏ qua"
  fi
done

# ---------- 7/7 Icon cache (logo BytwX cho nút menu Whisker) ----------
# build.sh đã xóa icon-theme.cache cũ của hicolor trước khi vào chroot; dựng lại cache
# để GTK/XFCE tìm thấy 'bytwx-logo' ngay từ lần đăng nhập đầu. Nếu thiếu tool thì
# KHÔNG fail build: không có cache, GTK vẫn tự quét thư mục icon.
if [ -d /usr/share/icons/hicolor ]; then
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    if gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1; then
      log "Đã dựng lại icon cache hicolor (bytwx-logo)"
    else
      log "CẢNH BÁO: gtk-update-icon-cache lỗi — GTK sẽ tự quét thư mục icon"
    fi
  else
    log "BỎ QUA icon cache: không có gtk-update-icon-cache — GTK sẽ tự quét thư mục icon"
  fi
fi

# ---------- Dọn dẹp trước khi nén ----------
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /tmp/bytwx
log "Xong — rootfs sẵn sàng để nén lại."
