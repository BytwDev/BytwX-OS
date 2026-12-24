#!/usr/bin/env bash
# language: bash · file: scripts/fetch-custom-debs.sh · target: GitHub Actions (ubuntu-latest) hoặc Linux cục bộ
# Tải + XÁC MINH các .deb tự build từ GitHub Releases của BytwX-Packages vào thư mục đích ($1).
#
# Chế độ mặc định (nghiêm ngặt — dùng cho build phát hành):
#   - Repo không có Release, Release không có .deb, thiếu SHA256SUMS, tải lỗi,
#     thiếu checksum hoặc checksum sai => THOÁT KHÁC 0 => build.sh DỪNG BUILD.
#   - Mọi .deb tải về phải khớp SHA256 với asset SHA256SUMS của cùng Release.
# Chỉ khi đặt ALLOW_MISSING_DEBS=1 (build thử nền, không dùng để phát hành)
# thì mới cho phép bỏ qua repo chưa có Release — và vẫn xác minh checksum
# cho bất kỳ .deb nào tải được.
#
# LƯU Ý: tên file lấy từ asset .name (không phải basename của browser_download_url)
# vì URL GitHub mã hóa dấu '+' thành '%2B' — nếu lấy từ URL, tên sẽ không khớp
# dòng trong SHA256SUMS (lỗi đã gặp ở run #8).

set -euo pipefail

DEST="${1:-work/custom-debs}"
# Danh sách repo lấy .deb, cách nhau bằng dấu cách — sửa nếu thêm nguồn
REPOS="${CUSTOM_DEB_REPOS:-BytwDev/BytwX-Packages}"
ALLOW_MISSING="${ALLOW_MISSING_DEBS:-0}"

log() { echo "[fetch-debs] $*"; }
die() { echo "[fetch-debs][LỖI] $*" >&2; exit 1; }

# Bắt buộc có ít nhất 1 repo nguồn (nhiều repo cách nhau bởi dấu cách)
REPOS="$(printf '%s' "$REPOS" | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//')"
[ -n "$REPOS" ] || die "CUSTOM_DEB_REPOS rỗng — không có nguồn .deb. Đặt CUSTOM_DEB_REPOS='BytwDev/BytwX-Packages' trong workflow hoặc môi trường (nhiều repo cách nhau bởi dấu cách)."

command -v jq >/dev/null 2>&1 || die "Thiếu jq (dùng để đọc JSON GitHub API)."
command -v sha256sum >/dev/null 2>&1 || die "Thiếu sha256sum."
command -v wget >/dev/null 2>&1 || die "Thiếu wget."

rm -rf "$DEST"
mkdir -p "$DEST"

FETCHED=0
for repo in $REPOS; do
  API="https://api.github.com/repos/${repo}/releases/latest"
  JSON="$(wget -q --timeout=30 --tries=3 -O - "$API" 2>/dev/null)" \
    || die "$repo: không gọi được GitHub API ($API)."

  if echo "$JSON" | jq -e '.message == "Not Found"' >/dev/null 2>&1; then
    if [ "$ALLOW_MISSING" = "1" ]; then
      log "$repo: chưa có release nào — bỏ qua (ALLOW_MISSING_DEBS=1)"
      continue
    fi
    die "$repo: chưa có Release nào. Hãy đẩy tag v* lên BytwX-Packages để CI tạo Release, hoặc đặt ALLOW_MISSING_DEBS=1 nếu chỉ build thử nền."
  fi
  echo "$JSON" | jq -e '.assets' >/dev/null 2>&1 \
    || die "$repo: phản hồi API không hợp lệ (thiếu trường assets)."

  RELEASE_TAG="$(echo "$JSON" | jq -r '.tag_name // "?"')"
  SUMS_URL="$(echo "$JSON" | jq -r '.assets[]? | select(.name == "SHA256SUMS") | .browser_download_url' | head -n 1)"
  # Mỗi dòng: <tên file thật>\t<url tải>  — tên file lấy từ asset .name (không bị URL-encode)
  DEB_LINES="$(echo "$JSON" | jq -r '.assets[]? | select(.name | endswith(".deb")) | [.name, .browser_download_url] | @tsv')"

  if [ -z "$DEB_LINES" ]; then
    if [ "$ALLOW_MISSING" = "1" ]; then
      log "$repo ($RELEASE_TAG): Release không có asset .deb — bỏ qua (ALLOW_MISSING_DEBS=1)"
      continue
    fi
    die "$repo ($RELEASE_TAG): Release không có gói .deb nào — không thể tích hợp."
  fi
  [ -n "$SUMS_URL" ] || die "$repo ($RELEASE_TAG): Release thiếu asset SHA256SUMS — không thể xác minh .deb."

  SAFE_REPO="$(printf '%s' "$repo" | tr '/' '_')"
  SUMS_FILE="$DEST/SHA256SUMS.$SAFE_REPO"
  wget -q --timeout=60 --tries=3 -O "$SUMS_FILE" "$SUMS_URL" \
    || die "$repo ($RELEASE_TAG): không tải được SHA256SUMS."

  # Xác minh chữ ký SHA256SUMS.sig (nếu Release có): minisign hoặc gpg với public key
  # đặt sẵn ở SHA256SUMS_PUBKEY. Có .sig mà không xác minh được => DỪNG (supply-chain).
  SIG_URL="$(echo "$JSON" | jq -r '.assets[]? | select(.name == "SHA256SUMS.sig") | .browser_download_url' | head -n 1)"
  if [ -n "$SIG_URL" ]; then
    PUBKEY="${SHA256SUMS_PUBKEY:-}"
    SIG_FILE="$DEST/SHA256SUMS.$SAFE_REPO.sig"
    wget -q --timeout=60 --tries=3 -O "$SIG_FILE" "$SIG_URL" \
      || die "$repo ($RELEASE_TAG): không tải được SHA256SUMS.sig."
    if [ -n "$PUBKEY" ] && [ -f "$PUBKEY" ] && command -v minisign >/dev/null 2>&1; then
      minisign -Vm "$SUMS_FILE" -p "$PUBKEY" -s "$SIG_FILE" >/dev/null 2>&1 \
        || die "$repo ($RELEASE_TAG): chữ ký minisign KHÔNG hợp lệ cho SHA256SUMS."
      log "$repo ($RELEASE_TAG): chữ ký minisign hợp lệ."
    elif [ -n "$PUBKEY" ] && [ -f "$PUBKEY" ] && command -v gpg >/dev/null 2>&1; then
      GNUPG_TMP="$(mktemp -d)"
      gpg --batch --homedir "$GNUPG_TMP" --import "$PUBKEY" >/dev/null 2>&1 \
        || die "$repo ($RELEASE_TAG): không nhập được public key GPG ($PUBKEY)."
      gpg --batch --homedir "$GNUPG_TMP" --verify "$SIG_FILE" "$SUMS_FILE" >/dev/null 2>&1 \
        || { rm -rf "$GNUPG_TMP"; die "$repo ($RELEASE_TAG): chữ ký GPG KHÔNG hợp lệ cho SHA256SUMS."; }
      rm -rf "$GNUPG_TMP"
      log "$repo ($RELEASE_TAG): chữ ký GPG hợp lệ."
    else
      die "$repo ($RELEASE_TAG): Release có SHA256SUMS.sig nhưng chưa cấu hình xác minh — đặt SHA256SUMS_PUBKEY=<đường dẫn public key> và cài minisign hoặc gpg, hoặc bỏ asset .sig khỏi Release."
    fi
    rm -f "$SIG_FILE"
  else
    log "$repo ($RELEASE_TAG): chưa có asset SHA256SUMS.sig — chỉ xác minh SHA256 (thêm key sau khi có chữ ký)."
  fi

  REPO_DEBS=0
  while IFS=$'\t' read -r NAME url; do
    [ -n "$NAME" ] || continue
    EXPECTED="$(awk -v f="$NAME" '$2==f || $2=="*"f {print $1; exit}' "$SUMS_FILE")"
    [ -n "$EXPECTED" ] || die "$repo ($RELEASE_TAG): SHA256SUMS không có dòng cho $NAME."

    log "$repo ($RELEASE_TAG): tải $NAME"
    wget -q --timeout=120 --tries=3 -O "$DEST/$NAME.part" "$url" \
      || die "$repo ($RELEASE_TAG): tải thất bại $NAME"
    ACTUAL="$(sha256sum "$DEST/$NAME.part" | awk '{print $1}')"
    EXPECTED_LC="$(printf '%s' "$EXPECTED" | tr 'A-Z' 'a-z')"
    if [ "$ACTUAL" != "$EXPECTED_LC" ]; then
      rm -f "$DEST/$NAME.part"
      die "$repo ($RELEASE_TAG): SHA256 KHÔNG khớp cho $NAME (mong đợi $EXPECTED_LC, nhận $ACTUAL)."
    fi
    mv "$DEST/$NAME.part" "$DEST/$NAME"
    log "  ✓ SHA256 khớp: $NAME"
    FETCHED=$((FETCHED + 1))
    REPO_DEBS=$((REPO_DEBS + 1))
  done <<< "$DEB_LINES"
  rm -f "$SUMS_FILE"
  log "$repo ($RELEASE_TAG): đã xác minh $REPO_DEBS gói."
done

[ "$FETCHED" -gt 0 ] || die "Không tải được gói .deb nào — dừng build để không phát hành ISO thiếu ứng dụng BytwX."
log "Tổng cộng: $FETCHED gói .deb đã tải + xác minh SHA256 -> $DEST"
