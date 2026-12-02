# XMediaMenu (Dopamine Rootless - iOS 15+)

Tweak nhẹ cho app **X (Twitter)** trên iOS 15 (Dopamine rootless), thêm nút **`•••`** kèm **menu kéo xuống (`UIMenu`)** ở góc trên bên phải khi xem ảnh / GIF / video toàn màn hình để tải trực tiếp vào **Thư viện Ảnh** mà không cần mở Share Sheet.

## Tính năng
- **Nút `•••` gọn nhẹ** đồng bộ ẩn/hiện cùng giao diện xem media của X.
- **Menu nhỏ gốc iOS 15 (`UIMenu`)**:
  - **Ảnh**: Tải ảnh chất lượng gốc (`name=orig`), Sao chép link ảnh.
  - **GIF**: Tải GIF (lưu dạng Video MP4 vào Ảnh), Sao chép link GIF.
  - **Video**: Tải video chất lượng cao nhất, **Chọn độ phân giải** (liệt kê tất cả bản MP4 theo độ phân giải & bitrate), Sao chép link video.
- **Thanh trạng thái tải nổi (HUD)** hiển thị `%` tiến trình + nút **Huỷ**, lưu thẳng vào Ảnh qua `PHPhotoLibrary`.

## Cách bật Repo để cài qua Sileo & Zebra (GitHub Pages)

1. Tạo một repo **Public** trên GitHub (ví dụ `XMediaMenu`) và push toàn bộ thư mục này lên nhánh `main`:
   ```bash
   git init
   git add .
   git commit -m "Initial commit: XMediaMenu + APT Repo"
   git branch -M main
   git remote add origin https://github.com/<TEN_GITHUB_CUA_BAN>/<TEN_REPO>.git
   git push -u origin main
   ```
2. Vào repo trên GitHub → **Settings** → **Pages** → mục **Build and deployment / Source**, chọn **GitHub Actions**.
3. Vào tab **Actions** → chạy (hoặc đợi chạy xong) workflow **Build & Deploy APT Repo**.
4. Khi deploy xong, mở link repo trên Safari của iPhone:
   ```
   https://<TEN_GITHUB_CUA_BAN>.github.io/<TEN_REPO>/
   ```
   - Bấm **Thêm vào Sileo** hoặc **Thêm vào Zebra** (hoặc copy link dán trực tiếp vào Sources trong Sileo/Zebra).
   - Tìm **XMediaMenu** → **Get / Cài đặt** → tắt mở lại app X!

> **Mẹo cập nhật sau này**: Mỗi lần sửa code và tăng `Version:` trong `control` rồi `git push`, GitHub Actions sẽ tự động build `.deb` mới và cập nhật repo — Sileo & Zebra sẽ tự báo có bản cập nhật mới!
