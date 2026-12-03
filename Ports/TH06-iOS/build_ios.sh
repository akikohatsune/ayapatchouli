#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 <staged_src_dir> <deps_prefix_dir> <out_app_dir>" >&2
  exit 1
fi

STAGED_DIR="$(cd "$1" && pwd)"
DEPS_PREFIX="$(mkdir -p "$2" && cd "$2" && pwd)"
OUT_APP="$3"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"
CLANGXX="$(xcrun --sdk iphoneos --find clang++)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

echo "iOS SDK: $IOS_SDK"
echo "Deps prefix: $DEPS_PREFIX"
echo "Jobs: $JOBS"

COMMON_CMAKE_FLAGS=(
  -DCMAKE_SYSTEM_NAME=iOS
  -DCMAKE_OSX_SYSROOT="$IOS_SDK"
  -DCMAKE_OSX_ARCHITECTURES=arm64
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_INSTALL_PREFIX="$DEPS_PREFIX"
  -DCMAKE_PREFIX_PATH="$DEPS_PREFIX"
  -DCMAKE_FIND_ROOT_PATH="$DEPS_PREFIX"
  -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH
  -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH
  -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
  -DCMAKE_C_FLAGS="-fembed-bitcode=off"
  -DCMAKE_CXX_FLAGS="-fembed-bitcode=off"
)

BUILD_TMP="$(mktemp -d)"
trap 'rm -rf "$BUILD_TMP"' EXIT

# 1. Build SDL2 static for iOS arm64
if [ ! -f "$DEPS_PREFIX/lib/libSDL2.a" ]; then
  echo "=== Building SDL2 2.30.11 for iOS arm64 ==="
  curl -fsSL -L "https://github.com/libsdl-org/SDL/releases/download/release-2.30.11/SDL2-2.30.11.tar.gz" \
    | tar -xz -C "$BUILD_TMP"
  cmake -S "$BUILD_TMP/SDL2-2.30.11" -B "$BUILD_TMP/build-sdl2" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DSDL_SHARED=OFF \
    -DSDL_STATIC=ON \
    -DSDL_TEST=OFF \
    -DSDL_TESTS=OFF \
    -DSDL_OPENGLES=ON \
    -DSDL_METAL=ON \
    -DSDL_HIDAPI=OFF
  cmake --build "$BUILD_TMP/build-sdl2" --parallel "$JOBS"
  cmake --install "$BUILD_TMP/build-sdl2"
fi

# 2. Build SDL2_image static (ImageIO backend) for iOS arm64
if [ ! -f "$DEPS_PREFIX/lib/libSDL2_image.a" ]; then
  echo "=== Building SDL2_image 2.8.4 for iOS arm64 ==="
  curl -fsSL -L "https://github.com/libsdl-org/SDL_image/releases/download/release-2.8.4/SDL2_image-2.8.4.tar.gz" \
    | tar -xz -C "$BUILD_TMP"
  cmake -S "$BUILD_TMP/SDL2_image-2.8.4" -B "$BUILD_TMP/build-sdl2-image" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DSDL2IMAGE_SAMPLES=OFF \
    -DSDL2IMAGE_TESTS=OFF \
    -DSDL2IMAGE_VENDORED=OFF \
    -DSDL2IMAGE_BACKEND_IMAGEIO=ON \
    -DSDL2IMAGE_AVIF=OFF \
    -DSDL2IMAGE_JXL=OFF \
    -DSDL2IMAGE_TIF=OFF \
    -DSDL2IMAGE_WEBP=OFF \
    -DSDL2IMAGE_PNG=ON \
    -DSDL2IMAGE_JPG=ON
  cmake --build "$BUILD_TMP/build-sdl2-image" --parallel "$JOBS"
  cmake --install "$BUILD_TMP/build-sdl2-image"
fi

# 3. Build FreeType static for iOS arm64
if [ ! -f "$DEPS_PREFIX/lib/libfreetype.a" ]; then
  echo "=== Building FreeType 2.13.3 for iOS arm64 ==="
  curl -fsSL -L "https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.gz" \
    | tar -xz -C "$BUILD_TMP"
  cmake -S "$BUILD_TMP/freetype-2.13.3" -B "$BUILD_TMP/build-freetype" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DFT_DISABLE_HARFBUZZ=ON \
    -DFT_DISABLE_BZIP2=ON \
    -DFT_DISABLE_PNG=ON \
    -DFT_DISABLE_BROTLI=ON \
    -DFT_DISABLE_ZLIB=OFF
  cmake --build "$BUILD_TMP/build-freetype" --parallel "$JOBS"
  cmake --install "$BUILD_TMP/build-freetype"
fi

# 4. Build SDL2_ttf static for iOS arm64
if [ ! -f "$DEPS_PREFIX/lib/libSDL2_ttf.a" ]; then
  echo "=== Building SDL2_ttf 2.24.0 for iOS arm64 ==="
  curl -fsSL -L "https://github.com/libsdl-org/SDL_ttf/releases/download/release-2.24.0/SDL2_ttf-2.24.0.tar.gz" \
    | tar -xz -C "$BUILD_TMP"
  cmake -S "$BUILD_TMP/SDL2_ttf-2.24.0" -B "$BUILD_TMP/build-sdl2-ttf" \
    "${COMMON_CMAKE_FLAGS[@]}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DSDL2TTF_SAMPLES=OFF \
    -DSDL2TTF_VENDORED=OFF \
    -DSDL2TTF_HARFBUZZ=OFF \
    -DFREETYPE_LIBRARY="$DEPS_PREFIX/lib/libfreetype.a" \
    -DFREETYPE_INCLUDE_DIRS="$DEPS_PREFIX/include/freetype2"
  cmake --build "$BUILD_TMP/build-sdl2-ttf" --parallel "$JOBS"
  cmake --install "$BUILD_TMP/build-sdl2-ttf"
fi

# 5. Compile Touhou 6 (EoSD-portable) for iOS arm64
echo "=== Compiling Touhou 6 for iOS arm64 ==="
OBJ_DIR="$BUILD_TMP/obj"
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
  -arch arm64
  -isysroot "$IOS_SDK"
  -miphoneos-version-min=14.0
  -std=c++20
  -O3
  -DNDEBUG
  -D__IPHONEOS__=1
  -I"$STAGED_DIR/src"
  -I"$DEPS_PREFIX/include"
  -I"$DEPS_PREFIX/include/SDL2"
  -Wall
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
  "$CLANGXX" "${CXXFLAGS[@]}" -c "$STAGED_DIR/$src" -o "$obj" &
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
"$CLANGXX" "${CXXFLAGS[@]}" -ObjC++ -fobjc-arc -c "$STAGED_DIR/src/ios_bridge.mm" -o "$BRIDGE_OBJ"
OBJS+=("$BRIDGE_OBJ")

# 6. Assemble TH06.app bundle and link executable
rm -rf "$OUT_APP"
mkdir -p "$OUT_APP"

echo "=== Linking TH06 executable ==="
"$CLANGXX" \
  -arch arm64 \
  -isysroot "$IOS_SDK" \
  -miphoneos-version-min=14.0 \
  -ObjC \
  -o "$OUT_APP/TH06" \
  "${OBJS[@]}" \
  "$DEPS_PREFIX/lib/libSDL2main.a" \
  "$DEPS_PREFIX/lib/libSDL2_ttf.a" \
  "$DEPS_PREFIX/lib/libSDL2_image.a" \
  "$DEPS_PREFIX/lib/libSDL2.a" \
  "$DEPS_PREFIX/lib/libfreetype.a" \
  -lz -lm -liconv \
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
  -framework ImageIO \
  -framework MobileCoreServices \
  -framework Metal \
  -framework CoreVideo

cp "$SCRIPT_DIR/Info.plist" "$OUT_APP/Info.plist"
if [ -f "$STAGED_DIR/NotoSans-Regular.ttf" ]; then
  cp "$STAGED_DIR/NotoSans-Regular.ttf" "$OUT_APP/NotoSans-Regular.ttf"
fi

# Generate crimson scarlet-moon App Icons (120x120 @2x for iPhone 6s & 180x180 @3x)
python3 - "$OUT_APP" <<'PYEOF'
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
            # Deep scarlet night gradient background
            bg_r = int(28 + 38 * (1.0 - y / size))
            bg_g = int(8 + 10 * (1.0 - y / size))
            bg_b = int(18 + 20 * (1.0 - y / size))
            if d < r_moon:
                # Glowing crimson moon
                t = max(0.0, 1.0 - (d / r_moon) ** 2)
                r = int(175 + 75 * t)
                g = int(24 + 52 * t)
                b = int(38 + 44 * t)
                # Subtle golden ring
                if abs(d - r_inner) < size * 0.018:
                    r, g, b = 248, 214, 130
            else:
                # Soft red aura outside moon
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

ls -lh "$OUT_APP"
echo "Successfully built $OUT_APP"
