# releases/ — Nội dung Release Notes của BytwX-OS (ISO)

**Quy ước (AGENTS.md §7b):** mỗi lần phát hành ISO (tag `v<phiên bản>` hoặc
workflow_dispatch có upload) PHẢI có file `releases/v<phiên-bản>.md`. Workflow
`Build BytwX ISO` đọc file này làm **nội dung Release**; thiếu ⇒ **DỪNG trước khi publish**.

**Tag bất biến:** build theo tag bắt buộc tag == `v${OS_VERSION}` (config/os.env) và
Release đã tồn tại ⇒ **CI DỪNG** (không ghi đè asset — đồng bộ chính sách với
BytwX-Packages). Muốn sửa lỗi: tăng `OS_VERSION`, viết `releases/v<ver>.md`, đẩy tag mới.
Mỗi Release kèm `build-manifest.json` ghi nguồn build (commit OS/Desktop, Release
Packages, commit theme/icon, SHA256 font + ISO gốc) để tái lập.

## Định dạng bắt buộc

```markdown
# BytwX <phiên bản> — ISO

<1–2 câu tóm tắt>

### [Highlight]
- ...

### [Add]
- ...

### [Change]
- ...

### [Fix]
- ...

### [Remove]
- ...

### [Security]     (tùy chọn)
- ...

### [Known issues] (tùy chọn)
- ...

### [Test]         (tùy chọn — checklist VM/Live USB)
- ...
```

## Quy tắc

1. Tên file trùng `TAG` sẽ publish: `releases/v0.2.md` cho tag `v0.2` (TAG = `v${OS_VERSION}` trong `config/os.env`).
2. Không được **bịa checksum/URL** — phần tải về để Release tự gắn (`SHA256SUMS`, `GHEP-ISO.txt`, `CUSTOM-DEBS-SHA256SUMS`).
3. Kiểm tra trước khi đẩy tag: `bash scripts/release-notes.sh v0.2` (thoát 1 nếu thiếu file).
4. Giữ mọi file `releases/*.md` làm lịch sử — nội dung trùng với Release trên GitHub.
