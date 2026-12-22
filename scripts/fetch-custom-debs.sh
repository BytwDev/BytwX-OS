#!/usr/bin/env bash
# language: bash · file: scripts/fetch-custom-debs.sh · target: GitHub Actions (ubuntu-latest) hoặc Linux cục bộ
# Tải các .deb tự build từ GitHub Releases của các repo BytwX vào thư mục đích ($1, mặc định work/custom-debs).
# Nguyên tắc: chưa có Release / chưa có .deb => thoát 0 với ghi chú — KHÔNG làm gãy build ISO.

set -euo pipefail

DEST="${1:-work/custom-debs}"
# Danh sách repo lấy .deb, cách nhau bằng dấu cách — sửa nếu thêm nguồn
REPOS="${CUSTOM_DEB_REPOS:-BytwDev/BytwX-Packages}"

mkdir -p "$DEST"

FETCHED=0
for repo in $REPOS; do
  API="https://api.github.com/repos/${repo}/releases/latest"
  JSON="$(wget -q --timeout=30 --tries=2 -O - "$API" 2>/dev/null || true)"
  if [ -z "$JSON" ] || echo "$JSON" | grep -q '"message": *"Not Found"'; then
    echo "[fetch-debs] $repo: chưa có release nào — bỏ qua"
    continue
  fi
  URLS="$(echo "$JSON" | jq -r '.assets[]?.browser_download_url' | grep '\.deb$' || true)"
  if [ -z "$URLS" ]; then
    echo "[fetch-debs] $repo: release mới nhất không có asset .deb — bỏ qua"
    continue
  fi
  for url in $URLS; do
    NAME="$(basename "$url")"
    echo "[fetch-debs] $repo: tải $NAME"
    wget -q --timeout=60 --tries=3 -O "$DEST/$NAME" "$url"
    FETCHED=$((FETCHED + 1))
  done
done

echo "[fetch-debs] Tổng cộng: $FETCHED file .deb -> $DEST"
