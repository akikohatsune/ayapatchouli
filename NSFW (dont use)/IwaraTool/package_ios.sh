#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 <path/to/App.app> <version> <output_dir>" >&2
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

APP_DST="$WORK_DIR/Payload/IwaraTool.app"
mkdir -p "$WORK_DIR/Payload"
cp -R "$APP_SRC" "$APP_DST"

# Ensure Info.plist exposes Documents to Files app and allows local loopback proxy
PLIST="$APP_DST/Info.plist"
if [ -f "$PLIST" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName IwaraTool" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string IwaraTool" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :UIFileSharingEnabled true" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :UIFileSharingEnabled bool true" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :LSSupportsOpeningDocumentsInPlace true" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :LSSupportsOpeningDocumentsInPlace bool true" "$PLIST"
fi

# Strip any stale _CodeSignature so ad-hoc signing is clean
find "$APP_DST" -name "_CodeSignature" -type d -exec rm -rf {} + 2>/dev/null || true

# Create iOS 15+ Dopamine Rootless / TrollStore entitlements (with proper container)
ENTITLEMENTS="$WORK_DIR/entitlements.plist"
cat > "$ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>application-identifier</key>
    <string>io.github.moeary.iwaratool</string>
    <key>com.apple.private.security.container-required</key>
    <string>io.github.moeary.iwaratool</string>
    <key>get-task-allow</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign using macOS native codesign (generates SHA-256 + DER entitlements required by iOS 15+ / Dopamine)
# Sign inner binaries/libraries first, then frameworks, then the main .app bundle with entitlements.
while IFS= read -r -d '' lib; do
  if file "$lib" | grep -q "Mach-O"; then
    chmod +x "$lib" || true
    codesign --force --sign - --timestamp=none "$lib"
  fi
done < <(find "$APP_DST" -type f \( -name "*.dylib" -o -name "*.so" \) -print0)

if [ -d "$APP_DST/Frameworks" ]; then
  for fw in "$APP_DST/Frameworks"/*.framework; do
    [ -d "$fw" ] || continue
    codesign --force --sign - --timestamp=none "$fw"
  done
fi

codesign --force --sign - --timestamp=none --entitlements "$ENTITLEMENTS" "$APP_DST"
codesign -dvv --entitlements :- "$APP_DST" 2>&1 | head -n 30 || true

# 1. Build .ipa (for TrollStore / AltStore / SideStore / Sideloadly)
IPA_PATH="$(cd "$OUT_DIR" && pwd)/IwaraTool-iOS-${VERSION}.ipa"
(cd "$WORK_DIR" && zip -qr "$IPA_PATH" Payload)
echo "Built IPA: $IPA_PATH"

# 2. Build Dopamine Rootless .deb (/var/jb/Applications/IwaraTool.app)
DEB_ROOT="$WORK_DIR/deb"
mkdir -p "$DEB_ROOT/DEBIAN" "$DEB_ROOT/var/jb/Applications"
cp -R "$APP_DST" "$DEB_ROOT/var/jb/Applications/IwaraTool.app"

INSTALLED_SIZE="$(du -sk "$DEB_ROOT/var/jb" | awk '{print $1}')"

cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: io.github.moeary.iwaratool
Name: IwaraTool
Version: ${VERSION}
Architecture: iphoneos-arm64
Section: NSFW (dont use)
Priority: optional
Installed-Size: ${INSTALLED_SIZE}
Author: Moeary (iOS port by akikohatsune)
Maintainer: akikohatsune
Description: Iwara video browser and batch downloader (Flet iOS port). Downloaded videos are saved in Files -> On My iPhone -> IwaraTool.
EOF

cat > "$DEB_ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ -x /var/jb/usr/bin/uicache ]; then
  /var/jb/usr/bin/uicache -p /var/jb/Applications/IwaraTool.app || true
fi
exit 0
EOF

cat > "$DEB_ROOT/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ -x /var/jb/usr/bin/uicache ]; then
  /var/jb/usr/bin/uicache -u /var/jb/Applications/IwaraTool.app || true
fi
exit 0
EOF

chmod 0755 "$DEB_ROOT/DEBIAN/postinst" "$DEB_ROOT/DEBIAN/postrm"

DEB_PATH="$(cd "$OUT_DIR" && pwd)/io.github.moeary.iwaratool_${VERSION}_iphoneos-arm64.deb"
dpkg-deb -Zgzip -b "$DEB_ROOT" "$DEB_PATH"
echo "Built Rootless DEB: $DEB_PATH"
