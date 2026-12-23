#!/usr/bin/env bash
# language: bash · file: scripts/release-notes.sh · target: GitHub Actions (ubuntu-latest) / Linux cục bộ
# Tạo NỘI DUNG Release Notes cho 1 tag — dùng bởi GitHub Actions khi đẩy .deb / ISO lên Release.
#
#   scripts/release-notes.sh <tag>
#
# Quy ước của BytwX (AGENTS.md §7b):
#   Mỗi lần phát hành PHẢI có file `releases/<tag>.md` trong repo (viết tay trước khi đẩy tag),
#   gồm các mục: [Highlight] [Add] [Change] [Fix] [Remove] — có thể thêm [Security] [Known issues].
#   - Có file  -> in nguyên file (nội dung do Bytw/agent viết, chuẩn nhất).
#   - Thiếu file:
#       ALLOW_AUTO_NOTES=1  -> tự sinh từ commit (git log) chia theo mục, ghi rõ "tự sinh".
#       (mặc định)          -> THOÁT 1 => CI DỪNG, nhắc viết releases/<tag>.md.
set -euo pipefail

TAG="${1:?Dùng: release-notes.sh <tag> (vd: release-notes.sh v0.7.1)}"

section() { printf '\n### [%s]\n' "$1"; }

emit_manual() {
  cat "releases/${TAG}.md"
  exit 0
}

# ---------- 1) Ưu tiên file viết tay ----------
if [ -f "releases/${TAG}.md" ]; then
  emit_manual
fi

# ---------- 2) Chế độ nghiêm ngặt: THIẾU FILE => DỪNG ----------
if [ "${ALLOW_AUTO_NOTES:-0}" != "1" ]; then
  echo "[release-notes][LỖI] Thiếu releases/${TAG}.md — từ BytwX 0.2+, mọi Release PHẢI có nội dung" >&2
  echo "  các mục: [Highlight] [Add] [Change] [Fix] [Remove] (thêm được: [Security] [Known issues])." >&2
  echo "  Cách sửa: tạo file releases/${TAG}.md trong repo rồi đẩy lại tag (hoặc sửa file + gh release edit)." >&2
  exit 1
fi

# ---------- 3) Dự phòng: tự sinh từ commit (chỉ dùng khi build thử) ----------
PREV="$(git describe --tags --abbrev=0 "${TAG}^" 2>/dev/null || true)"
RANGE="${PREV:+${PREV}..${TAG}}"
RANGE="${RANGE:-${TAG}}"

declare -A SEC=()
while IFS= read -r subj; do
  [ -n "$subj" ] || continue
  low="$(printf '%s' "$subj" | tr '[:upper:]' '[:lower:]')"
  case "$low" in
    *them*|*add*|*feat*|*new*|*'ho tro'*)     SEC[add]+="- $subj"$'\n' ;;
    *sua*|*fix*|*bug*|*hotfix*|*loi*)         SEC[fix]+="- $subj"$'\n' ;;
    *'bo '*|*remove*|*xoa*|*drop*|*'go bo'*)  SEC[remove]+="- $subj"$'\n' ;;
    *)                                        SEC[change]+="- $subj"$'\n' ;;
  esac
done < <(git log --format='%s' $RANGE 2>/dev/null | grep -v '^BytwX packages v' || true)

printf '# BytwX %s\n\n' "$TAG"
printf '> Nội dung TỰ SINH từ commit (thiếu releases/%s.md — nên viết tay cho đầy đủ).\n' "$TAG"
printf '> Cài gói .deb kèm SHA256SUMS — BytwX-OS tải và xác minh qua scripts/fetch-custom-debs.sh.\n'

section "Highlight"
printf -- '- %s\n' "${PREV:-bản đầu} → ${TAG}: tổng hợp thay đổi bên dưới."

section "Add"
printf '%s' "${SEC[add]:-- (không có)}"

section "Change"
printf '%s' "${SEC[change]:-- (không có)}"

section "Fix"
printf '%s' "${SEC[fix]:-- (không có)}"

section "Remove"
printf '%s' "${SEC[remove]:-- (không có)}"
