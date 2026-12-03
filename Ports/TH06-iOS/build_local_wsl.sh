#!/usr/bin/env bash
set -euo pipefail

# Local iOS arm64 (iPhone 6s / iOS 14+) cross-compilation script for WSL Linux + Theos
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT_DIR="$REPO_ROOT/Ports/TH06-iOS"
OUT_DIR="$REPO_ROOT/dist-th06"
VERSION="${1:-1.0.2-1}"
VERSION="${VERSION//$'\r'/}"

CACHE_DIR="$HOME/th06-ios-cache"
DEPS_PREFIX="$CACHE_DIR/deps"
CMAKE_DIR="$CACHE_DIR/cmake"
WORK_DIR="$CACHE_DIR/work"

TC="$HOME/theos/toolchain/linux/iphone/bin"
SDK="$(ls -d "$HOME/theos/sdks"/iPhoneOS*.sdk | sort -V | tail -n 1)"
JOBS="$(nproc 2>/dev/null || echo 4)"

if [ ! -x "$TC/clang++" ] || [ ! -d "$SDK" ]; then
  echo "ERROR: Theos Linux iOS toolchain or iPhoneOS SDK not found in ~/theos" >&2
  exit 1
fi

export PATH="$TC:$PATH"

echo "=== Local iOS arm64 Build Environment ==="
echo "Toolchain: $TC"
echo "iOS SDK:   $SDK"
echo "Cache:     $CACHE_DIR"
echo "Output:    $OUT_DIR"
echo "Jobs:      $JOBS"

mkdir -p "$CACHE_DIR" "$DEPS_PREFIX" "$WORK_DIR" "$OUT_DIR"

# 1. Ensure CMake is available (portable Linux x86_64 binary, no sudo needed)
CMAKE_BIN="$(command -v cmake || true)"
if [ -z "$CMAKE_BIN" ]; then
  if [ ! -x "$CMAKE_DIR/bin/cmake" ]; then
    echo "=== Downloading portable CMake 3.30.5 ==="
    mkdir -p "$CMAKE_DIR"
    curl -fsSL -L "https://github.com/Kitware/CMake/releases/download/v3.30.5/cmake-3.30.5-linux-x86_64.tar.gz" \
      | tar -xz --strip-components=1 -C "$CMAKE_DIR"
  fi
  CMAKE_BIN="$CMAKE_DIR/bin/cmake"
fi
echo "CMake:     $CMAKE_BIN"

# 2. Generate CMake iOS cross-compilation toolchain file for Theos LLVM
TOOLCHAIN_FILE="$CACHE_DIR/theos-ios-arm64.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF
set(CMAKE_SYSTEM_NAME iOS)
set(CMAKE_SYSTEM_PROCESSOR arm64)
set(APPLE TRUE)
set(IOS TRUE)
set(UNIX TRUE)

set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

set(CMAKE_C_COMPILER "$TC/clang")
set(CMAKE_CXX_COMPILER "$TC/clang++")
set(CMAKE_OBJC_COMPILER "$TC/clang")
set(CMAKE_OBJCXX_COMPILER "$TC/clang++")
set(CMAKE_AR "$TC/llvm-ar" CACHE FILEPATH "ar")
set(CMAKE_RANLIB "$TC/llvm-ranlib" CACHE FILEPATH "ranlib")
set(CMAKE_LINKER "$TC/ld" CACHE FILEPATH "ld")

set(CMAKE_OSX_SYSROOT "$SDK" CACHE PATH "iOS SDK")
set(CMAKE_OSX_ARCHITECTURES "arm64" CACHE STRING "arch")
set(CMAKE_OSX_DEPLOYMENT_TARGET "14.0" CACHE STRING "min iOS")

set(IOS_COMMON_FLAGS "-target arm64-apple-ios14.0 -isysroot $SDK -miphoneos-version-min=14.0 -Wno-deprecated-declarations")
set(CMAKE_C_FLAGS_INIT "\${IOS_COMMON_FLAGS}")
set(CMAKE_CXX_FLAGS_INIT "\${IOS_COMMON_FLAGS}")
set(CMAKE_OBJC_FLAGS_INIT "\${IOS_COMMON_FLAGS}")
set(CMAKE_OBJCXX_FLAGS_INIT "\${IOS_COMMON_FLAGS}")

set(CMAKE_FIND_ROOT_PATH "$DEPS_PREFIX" "$SDK")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
EOF

COMMON_CMAKE_FLAGS=(
  -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$DEPS_PREFIX"
  -DCMAKE_PREFIX_PATH="$DEPS_PREFIX"
)

# 3. Build SDL2 2.30.11 static for iOS arm64
if [ ! -f "$DEPS_PREFIX/lib/libSDL2.a" ]; then
  echo "=== Building SDL2 2.30.11 (iOS arm64) ==="
  rm -rf "$WORK_DIR/SDL2-2.30.11" "$WORK_DIR/build-sdl2"
  curl -fsSL -L "https://github.com/libsdl-org/SDL/releases/download/release-2.30.11/SDL2-2.30.11.tar.gz" \
    | tar -xz -C "$WORK_DIR"
  "$CMAKE_BIN" -S "$WORK_DIR/SDL2-2.30.11" -B "$WORK_DIR/build-sdl2" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DSDL_SHARED=OFF \
    -DSDL_STATIC=ON \
    -DSDL_TEST=OFF \
    -DSDL_TESTS=OFF \
    -DSDL_OPENGLES=ON \
    -DSDL_METAL=ON \
    -DSDL_HIDAPI=OFF \
    -DSDL_LIBICONV=OFF
  "$CMAKE_BIN" --build "$WORK_DIR/build-sdl2" --parallel "$JOBS"
  "$CMAKE_BIN" --install "$WORK_DIR/build-sdl2"
fi

# 4. Build SDL2_image 2.8.4 static (STB backend for PNG/JPG — zero external deps)
if [ ! -f "$DEPS_PREFIX/lib/libSDL2_image.a" ]; then
  echo "=== Building SDL2_image 2.8.4 (iOS arm64) ==="
  rm -rf "$WORK_DIR/SDL2_image-2.8.4" "$WORK_DIR/build-sdl2-image"
  curl -fsSL -L "https://github.com/libsdl-org/SDL_image/releases/download/release-2.8.4/SDL2_image-2.8.4.tar.gz" \
    | tar -xz -C "$WORK_DIR"
  "$CMAKE_BIN" -S "$WORK_DIR/SDL2_image-2.8.4" -B "$WORK_DIR/build-sdl2-image" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DSDL2IMAGE_SAMPLES=OFF \
    -DSDL2IMAGE_TESTS=OFF \
    -DSDL2IMAGE_VENDORED=OFF \
    -DSDL2IMAGE_BACKEND_IMAGEIO=OFF \
    -DSDL2IMAGE_BACKEND_STB=ON \
    -DSDL2IMAGE_AVIF=OFF \
    -DSDL2IMAGE_JXL=OFF \
    -DSDL2IMAGE_TIF=OFF \
    -DSDL2IMAGE_WEBP=OFF \
    -DSDL2IMAGE_PNG=ON \
    -DSDL2IMAGE_JPG=ON
  "$CMAKE_BIN" --build "$WORK_DIR/build-sdl2-image" --parallel "$JOBS"
  "$CMAKE_BIN" --install "$WORK_DIR/build-sdl2-image"
fi

# 5. Build FreeType 2.13.3 static
if [ ! -f "$DEPS_PREFIX/lib/libfreetype.a" ]; then
  echo "=== Building FreeType 2.13.3 (iOS arm64) ==="
  rm -rf "$WORK_DIR/freetype-2.13.3" "$WORK_DIR/build-freetype"
  curl -fsSL -L "https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.gz" \
    | tar -xz -C "$WORK_DIR"
  "$CMAKE_BIN" -S "$WORK_DIR/freetype-2.13.3" -B "$WORK_DIR/build-freetype" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DFT_DISABLE_HARFBUZZ=ON \
    -DFT_DISABLE_BZIP2=ON \
    -DFT_DISABLE_PNG=ON \
    -DFT_DISABLE_BROTLI=ON \
    -DFT_DISABLE_ZLIB=OFF
  "$CMAKE_BIN" --build "$WORK_DIR/build-freetype" --parallel "$JOBS"
  "$CMAKE_BIN" --install "$WORK_DIR/build-freetype"
fi

# 6. Build SDL2_ttf 2.24.0 static
if [ ! -f "$DEPS_PREFIX/lib/libSDL2_ttf.a" ]; then
  echo "=== Building SDL2_ttf 2.24.0 (iOS arm64) ==="
  rm -rf "$WORK_DIR/SDL2_ttf-2.24.0" "$WORK_DIR/build-sdl2-ttf"
  curl -fsSL -L "https://github.com/libsdl-org/SDL_ttf/releases/download/release-2.24.0/SDL2_ttf-2.24.0.tar.gz" \
    | tar -xz -C "$WORK_DIR"
  "$CMAKE_BIN" -S "$WORK_DIR/SDL2_ttf-2.24.0" -B "$WORK_DIR/build-sdl2-ttf" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DSDL2TTF_SAMPLES=OFF \
    -DSDL2TTF_VENDORED=OFF \
    -DSDL2TTF_HARFBUZZ=OFF \
    -DFREETYPE_LIBRARY="$DEPS_PREFIX/lib/libfreetype.a" \
    -DFREETYPE_INCLUDE_DIRS="$DEPS_PREFIX/include/freetype2"
  "$CMAKE_BIN" --build "$WORK_DIR/build-sdl2-ttf" --parallel "$JOBS"
  "$CMAKE_BIN" --install "$WORK_DIR/build-sdl2-ttf"
fi

# 7. Clone upstream GensokyoClub/th06 (portable) & patch for iOS
UPSTREAM_DIR="$CACHE_DIR/th06-upstream"
STAGED_DIR="$WORK_DIR/th06-staged"
if [ ! -d "$UPSTREAM_DIR/.git" ]; then
  echo "=== Cloning GensokyoClub/th06 (portable branch) ==="
  git clone --depth 1 -b portable https://github.com/GensokyoClub/th06.git "$UPSTREAM_DIR"
fi

echo "=== Staging & patching Touhou 6 for iOS ==="
python3 "$PORT_DIR/patch_ios.py" "$UPSTREAM_DIR" "$STAGED_DIR"

# 8. Compile Touhou 6 + iOS touch bridge
echo "=== Compiling Touhou 6 for iOS arm64 ==="
OBJ_DIR="$WORK_DIR/obj"
rm -rf "$OBJ_DIR"
mkdir -p "$OBJ_DIR"

CPP_FILES=(
  src/AnmManager.cpp
  src/AsciiManager.cpp
  src/BombData.cpp
  src/BulletData.cpp
  src/BulletManager.cpp
  src/Chain.cpp
  src/Controller.cpp
  src/EclManager.cpp
  src/EffectManager.cpp
  src/Ending.cpp
  src/EnemyEclInstr.cpp
  src/EnemyManager.cpp
  src/FileSystem.cpp
  src/GameErrorContext.cpp
  src/GameManager.cpp
  src/GameWindow.cpp
  src/Gui.cpp
  src/ItemManager.cpp
  src/main.cpp
  src/MainMenu.cpp
  src/MidiOutput.cpp
  src/MusicRoom.cpp
  src/Player.cpp
  src/ReplayManager.cpp
  src/ResultScreen.cpp
  src/Rng.cpp
  src/ScreenEffect.cpp
  src/SoundPlayer.cpp
  src/Stage.cpp
  src/Supervisor.cpp
  src/TextHelper.cpp
  src/ZunMath.cpp
  src/utils.cpp
  src/ZunTimer.cpp
  src/graphics/GLFunc.cpp
  src/graphics/WebGL.cpp
  src/graphics/Software.cpp
  src/pbg3/FileAbstraction.cpp
  src/pbg3/IPbg3Parser.cpp
  src/pbg3/Pbg3Archive.cpp
  src/pbg3/Pbg3Parser.cpp
  src/thirdparty/sjis_converter.cpp
  src/midi/MidiDefault.cpp
)

CXXFLAGS=(
  -target arm64-apple-ios14.0
  -isysroot "$SDK"
  -miphoneos-version-min=14.0
  -std=c++20
  -O3
  -DNDEBUG
  -D__IPHONEOS__=1
  -I"$STAGED_DIR/src"
  -I"$DEPS_PREFIX/include"
  -I"$DEPS_PREFIX/include/SDL2"
  -Wno-gnu-anonymous-struct
  -Wno-deprecated-declarations
  -Wno-unused-variable
  -Wno-unused-function
)

OBJS=()
PIDS=()
for src in "${CPP_FILES[@]}"; do
  obj="$OBJ_DIR/$(echo "$src" | tr '/' '_').o"
  OBJS+=("$obj")
  "$TC/clang++" "${CXXFLAGS[@]}" -c "$STAGED_DIR/$src" -o "$obj" &
  PIDS+=($!)
  if [ "${#PIDS[@]}" -ge "$JOBS" ]; then
    wait "${PIDS[0]}"
    PIDS=("${PIDS[@]:1}")
  fi
done
for pid in "${PIDS[@]}"; do
  wait "$pid"
done

# Compile Objective-C++ iOS bridge
BRIDGE_OBJ="$OBJ_DIR/ios_bridge.o"
"$TC/clang++" "${CXXFLAGS[@]}" -ObjC++ -fobjc-arc -c "$STAGED_DIR/src/ios_bridge.mm" -o "$BRIDGE_OBJ"
OBJS+=("$BRIDGE_OBJ")

# 9. Link TH06.app/TH06
APP_BUNDLE="$WORK_DIR/Payload/TH06.app"
rm -rf "$WORK_DIR/Payload"
mkdir -p "$APP_BUNDLE"

echo "=== Linking TH06 executable ==="
"$TC/clang++" \
  -target arm64-apple-ios14.0 \
  -isysroot "$SDK" \
  -miphoneos-version-min=14.0 \
  -ObjC \
  -o "$APP_BUNDLE/TH06" \
  "${OBJS[@]}" \
  "$DEPS_PREFIX/lib/libSDL2main.a" \
  "$DEPS_PREFIX/lib/libSDL2_ttf.a" \
  "$DEPS_PREFIX/lib/libSDL2_image.a" \
  "$DEPS_PREFIX/lib/libSDL2.a" \
  "$DEPS_PREFIX/lib/libfreetype.a" \
  -lz -lm \
  -framework UIKit \
  -framework Foundation \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework OpenGLES \
  -framework AudioToolbox \
  -framework CoreAudio \
  -framework AVFoundation \
  -framework GameController \
  -framework CoreHaptics \
  -framework CoreMotion \
  -framework Metal \
  -framework CoreVideo

cp "$PORT_DIR/Info.plist" "$APP_BUNDLE/Info.plist"
if [ -f "$STAGED_DIR/NotoSans-Regular.ttf" ]; then
  cp "$STAGED_DIR/NotoSans-Regular.ttf" "$APP_BUNDLE/NotoSans-Regular.ttf"
fi

# Generate crimson scarlet-moon App Icons (120x120 @2x for iPhone 6s & 180x180 @3x)
python3 - "$APP_BUNDLE" <<'PYEOF'
import math, struct, sys, zlib
from pathlib import Path

def write_png(path: Path, size: int) -> None:
    raw = bytearray()
    cx = cy = size * 0.5
    r_moon = size * 0.34
    r_inner = size * 0.25
    for y in range(size):
        raw.append(0)
        for x in range(size):
            dx = x - cx
            dy = y - cy
            d = math.hypot(dx, dy)
            bg_r = int(28 + 38 * (1.0 - y / size))
            bg_g = int(8 + 10 * (1.0 - y / size))
            bg_b = int(18 + 20 * (1.0 - y / size))
            if d < r_moon:
                t = max(0.0, 1.0 - (d / r_moon) ** 2)
                r = int(175 + 75 * t)
                g = int(24 + 52 * t)
                b = int(38 + 44 * t)
                if abs(d - r_inner) < size * 0.018:
                    r, g, b = 248, 214, 130
            else:
                aura = math.exp(-((d - r_moon) / (size * 0.14)) ** 2)
                r = min(255, int(bg_r + 115 * aura))
                g = min(255, int(bg_g + 16 * aura))
                b = min(255, int(bg_b + 26 * aura))
            raw.extend((r, g, b, 255))

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)

out = Path(sys.argv[1])
write_png(out / "AppIcon60x60@2x.png", 120)
write_png(out / "AppIcon60x60@3x.png", 180)
PYEOF

# 10. Ad-hoc sign with ldid + iOS 15+ Dopamine/TrollStore entitlements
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

chmod 0755 "$APP_BUNDLE/TH06"
"$TC/ldid" -S"$ENTITLEMENTS" "$APP_BUNDLE/TH06"

# 10b. Bundle game data (.DAT archives + 192kbps AAC .m4a BGM) directly inside TH06.app/gamedata if available
GAME_DATA_DIR="${GAME_DATA_DIR:-/mnt/d/Touhou_6_Embodiment_of_Scarlet_Devil_Win_R_EN.JP}"
if [ -d "$GAME_DATA_DIR" ]; then
  echo "=== Bundling Touhou 6 game data from $GAME_DATA_DIR ==="
  mkdir -p "$APP_BUNDLE/gamedata/bgm"
  cp -f "$GAME_DATA_DIR"/*.DAT "$APP_BUNDLE/gamedata/" 2>/dev/null || true
  cp -f "$GAME_DATA_DIR"/*.dat "$APP_BUNDLE/gamedata/" 2>/dev/null || true
  rm -f "$APP_BUNDLE/gamedata/score.dat"

  if [ -d "$GAME_DATA_DIR/bgm" ]; then
    FFMPEG_BIN="$(command -v ffmpeg || true)"
    if [ -z "$FFMPEG_BIN" ]; then
      if [ ! -x "$CACHE_DIR/ffmpeg/bin/ffmpeg" ]; then
        echo "=== Downloading static FFmpeg for AAC BGM encoding ==="
        mkdir -p "$CACHE_DIR/ffmpeg"
        curl -fsSL -L "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-linux64-gpl.tar.xz" \
          | tar -xJ --strip-components=1 -C "$CACHE_DIR/ffmpeg"
      fi
      FFMPEG_BIN="$CACHE_DIR/ffmpeg/bin/ffmpeg"
    fi

    BGM_CACHE="$CACHE_DIR/bgm-m4a"
    mkdir -p "$BGM_CACHE"
    BGM_PIDS=()
    for wav in "$GAME_DATA_DIR/bgm"/*.wav; do
      [ -f "$wav" ] || continue
      base="$(basename "${wav%.*}")"
      m4a="$BGM_CACHE/${base}.m4a"
      if [ ! -f "$m4a" ]; then
        "$FFMPEG_BIN" -nostdin -y -loglevel error -i "$wav" -c:a aac -b:a 192k -ar 44100 -ac 2 -movflags +faststart "$m4a" &
        BGM_PIDS+=($!)
      fi
    done
    for pid in "${BGM_PIDS[@]}"; do
      wait "$pid"
    done
    cp -f "$BGM_CACHE"/*.m4a "$APP_BUNDLE/gamedata/bgm/"
  fi
  du -sh "$APP_BUNDLE/gamedata"
fi

# 11. Package .ipa (TrollStore / Sideloadly / AltStore)
IPA_PATH="$OUT_DIR/TH06-iOS-${VERSION}.ipa"
rm -f "$IPA_PATH"
(cd "$WORK_DIR" && zip -1qr "$IPA_PATH" Payload)
echo "=== Built IPA: $IPA_PATH ==="

# 12. Package Dopamine Rootless .deb (/var/jb/Applications/TH06.app)
DEB_ROOT="$WORK_DIR/deb"
rm -rf "$DEB_ROOT"
mkdir -p "$DEB_ROOT/DEBIAN" "$DEB_ROOT/var/jb/Applications"
mv "$APP_BUNDLE" "$DEB_ROOT/var/jb/Applications/TH06.app"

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
Description: Touhou Koumakyou ~ the Embodiment of Scarlet Devil (All-in-One English iOS arm64 port with bundled v1.02h data + WAV BGM, OpenGL ES 2.0, and touch controls).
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

DEB_PATH="$OUT_DIR/com.gensokyoclub.th06_${VERSION}_iphoneos-arm64.deb"
rm -f "$DEB_PATH"
dpkg-deb --root-owner-group -Zgzip -z1 -b "$DEB_ROOT" "$DEB_PATH"
echo "=== Built Rootless DEB: $DEB_PATH ==="
ls -lh "$OUT_DIR"
