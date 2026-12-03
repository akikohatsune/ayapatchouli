#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 <path/to/TH06.app> <version> <output_dir>" >&2
  exit 1
fi

APP_SRC="$1"
VERSION="$2"
OUT_DIR="$3"

if [ ! -d "$APP_SRC" ]; then
  echo "App bundle not found: $APP_SRC" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

mkdir -p "$OUT_DIR"

APP_DST="$WORK_DIR/Payload/TH06.app"
mkdir -p "$WORK_DIR/Payload"
cp -R "$APP_SRC" "$APP_DST"

# Update version in Info.plist
PLIST="$APP_DST/Info.plist"
if [ -f "$PLIST" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION%%-*}" "$PLIST" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${VERSION}" "$PLIST" 2>/dev/null || true
fi

# Strip any stale _CodeSignature so ad-hoc signing is clean
find "$APP_DST" -name "_CodeSignature" -type d -exec rm -rf {} + 2>/dev/null || true

# iOS 15+ Dopamine Rootless / TrollStore entitlements
ENTITLEMENTS="$WORK_DIR/entitlements.plist"
cat > "$ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>application-identifier</key>
    <string>com.gensokyoclub.th06</string>
    <key>com.apple.private.security.container-required</key>
    <string>com.gensokyoclub.th06</string>
    <key>get-task-allow</key>
    <true/>
</dict>
</plist>
EOF

chmod +x "$APP_DST/TH06"
codesign --force --sign - --timestamp=none --entitlements "$ENTITLEMENTS" "$APP_DST"
codesign -dvv --entitlements :- "$APP_DST" 2>&1 | head -n 25 || true

# 1. Build .ipa (for TrollStore / AltStore / SideStore / Sideloadly)
IPA_PATH="$(cd "$OUT_DIR" && pwd)/TH06-iOS-${VERSION}.ipa"
(cd "$WORK_DIR" && zip -qr "$IPA_PATH" Payload)
echo "Built IPA: $IPA_PATH"

# 2. Build Dopamine Rootless .deb (/var/jb/Applications/TH06.app)
DEB_ROOT="$WORK_DIR/deb"
mkdir -p "$DEB_ROOT/DEBIAN" "$DEB_ROOT/var/jb/Applications"
cp -R "$APP_DST" "$DEB_ROOT/var/jb/Applications/TH06.app"

INSTALLED_SIZE="$(du -sk "$DEB_ROOT/var/jb" | awk '{print $1}')"

cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: com.gensokyoclub.th06
Name: Touhou 6 (EoSD)
Version: ${VERSION}
Architecture: iphoneos-arm64
Section: Games
Priority: optional
Installed-Size: ${INSTALLED_SIZE}
Author: GensokyoClub (iOS port by akikohatsune)
Maintainer: akikohatsune
Description: Touhou Koumakyou ~ the Embodiment of Scarlet Devil (EoSD-portable) native iOS arm64 port with OpenGL ES 2.0 and touch controls. Copy your Touhou 6 v1.02h .DAT files and bgm/ folder into Files -> On My iPhone -> Touhou 6.
EOF

cat > "$DEB_ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ -x /var/jb/usr/bin/uicache ]; then
  /var/jb/usr/bin/uicache -p /var/jb/Applications/TH06.app || true
fi
exit 0
EOF

cat > "$DEB_ROOT/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ -x /var/jb/usr/bin/uicache ]; then
  /var/jb/usr/bin/uicache -u /var/jb/Applications/TH06.app || true
fi
exit 0
EOF

chmod 0755 "$DEB_ROOT/DEBIAN/postinst" "$DEB_ROOT/DEBIAN/postrm"

DEB_PATH="$(cd "$OUT_DIR" && pwd)/com.gensokyoclub.th06_${VERSION}_iphoneos-arm64.deb"
dpkg-deb -Zgzip -b "$DEB_ROOT" "$DEB_PATH"
echo "Built Rootless DEB: $DEB_PATH"
