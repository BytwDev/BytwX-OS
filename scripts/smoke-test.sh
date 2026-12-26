#!/usr/bin/env bash
# language: bash · file: BytwX-OS/scripts/smoke-test.sh · target: Linux cục bộ (có QEMU) — KHÔNG chạy trên CI
# Smoke test ISO: boot BIOS và UEFI trong QEMU headless, chờ màn hình đăng nhập LightDM.
# Cách dùng:
#   bash scripts/smoke-test.sh bytwx-0.2.4-xfce-amd64.iso          # boot UEFI (mặc định 90s)
#   bash scripts/smoke-test.sh bytwx-0.2.4-xfce-amd64.iso bios     # boot BIOS/SeaBIOS
#   TIMEOUT=180 bash scripts/smoke-test.sh ...                      # chờ lâu hơn
# Điều kiện: qemu-system-x86_64 + OVMF (/usr/share/OVMF/OVMF_CODE.fd) + KVM (khuyến nghị).
# Kết quả: ảnh chụp màn hình VNC lưu work/smoke-*.ppm + mã thoát (0 = thấy LightDM).
set -euo pipefail

ISO="${1:?Dùng: smoke-test.sh <file.iso> [uefi|bios]}"
MODE="${2:-uefi}"
TIMEOUT="${TIMEOUT:-90}"

command -v qemu-system-x86_64 >/dev/null 2>&1 || { echo "[!] Thiếu qemu-system-x86_64 (apt install qemu-system-x86)"; exit 1; }
[ -s "$ISO" ] || { echo "[!] Không thấy ISO: $ISO"; exit 1; }

WORK="$(mktemp -d)"
SHOT="$WORK/smoke.ppm"
KVM=""; [ -w /dev/kvm ] && KVM="-enable-kvm -cpu host"

QEMU_ARGS=(-m 2048 -smp 2 -display none -vnc none
           -monitor unix:"$WORK/mon.sock",server,nowait
           -serial file:"$WORK/serial.log"
           -device virtio-net-pci,netdev=n0 -netdev user,id=n0
           -drive file="$ISO",media=cdrom,readonly=on)

if [ "$MODE" = "uefi" ]; then
  OVMF="/usr/share/OVMF/OVMF_CODE.fd"
  [ -f "$OVMF" ] || { echo "[!] Thiếu OVMF: $OVMF (apt install ovmf)"; exit 1; }
  cp /usr/share/OVMF/OVMF_VARS.fd "$WORK/vars.fd"
  QEMU_ARGS+=(-drive if=pflash,format=raw,readonly=on,file="$OVMF"
              -drive if=pflash,format=raw,file="$WORK/vars.fd")
fi

echo "[smoke] Boot $MODE trong $TIMEOUT s…"
qemu-system-x86_64 "${QEMU_ARGS[@]}" $KVM &
QP=$!
trap 'kill $QP 2>/dev/null || true' EXIT

FOUND=0
for i in $(seq 1 "$TIMEOUT"); do
  sleep 1
  # Đọc serial: LightDM in "lightdm" khi khởi động; đăng nhập live = "mintlogin"/getty
  if grep -qiE "lightdm|Starting LightDM" "$WORK/serial.log" 2>/dev/null; then
    FOUND=1
    echo "[smoke] ✅ Phát hiện LightDM sau ${i}s (serial log)"
    break
  fi
done

# Chụp màn hình qua QEMU monitor (screendump PPM) — xem bằng mắt để xác nhận UI
echo screendump "$SHOT" | timeout 10 socat - unix:"$WORK/mon.sock" 2>/dev/null || true
if [ -f "$SHOT" ]; then
  echo "[smoke] Ảnh chụp: $SHOT"
fi

if [ "$FOUND" = "1" ]; then
  echo "[smoke] ✅ PASS: ISO $MODE boot tới màn hình đăng nhập"
else
  echo "[smoke] ❌ FAIL: không thấy LightDM trong $TIMEOUT s — xem serial: $WORK/serial.log"
fi
kill $QP 2>/dev/null || true
[ "$FOUND" = "1" ]
