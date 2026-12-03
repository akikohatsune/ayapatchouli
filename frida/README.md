# Frida Diagnostic Scripts

Dùng các script này khi muốn kiểm tra trực tiếp tên class/method thật trên Facebook hoặc X (iOS jailbreak) trước khi tinh chỉnh thêm `Tweak.x`.

## Cài đặt nhanh
1. Trên iPhone: cài **Frida** từ repo `https://build.frida.re` trong Sileo/Zebra.
2. Trên Windows:
   ```powershell
   pip install frida-tools
   frida-ps -U
   ```

## Chạy script
- **Facebook (`FBAdBlocker`)**:
  ```powershell
  frida -U -n Facebook -l frida/fb_inspect.js
  ```
  Trong REPL có thể gõ `dumpFeedCells()` khi đang ở Bảng tin.

- **X / Twitter (`XAdBlocker`, `XSpeedBoost`, `XMediaMenu`)**:
  ```powershell
  frida -U -n X -l frida/x_inspect.js
  ```
