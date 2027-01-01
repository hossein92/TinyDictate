#!/bin/bash
# Builds tinyasr (Rust, static lib) and TinyDictate.app.
# Needs: Rust (brew install rust) and the Xcode command line tools.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
TINYASR="${TINYASR_DIR:-$ROOT/vendor/tinyasr}"
BUILD="$ROOT/build"
APP="$BUILD/TinyDictate.app"

if [ ! -d "$TINYASR/src" ]; then
    echo "Getting tinyasr source into $TINYASR"
    git clone --depth 1 --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "$TINYASR"
    (cd "$TINYASR" && git sparse-checkout set src include)
fi

echo "==> Building libtinyasr.a"
(cd "$TINYASR" && RUSTFLAGS="-C target-cpu=apple-m1" cargo build --release --features c-api)
mkdir -p "$BUILD/lib"
cp "$TINYASR/target/release/libtinyasr.a" "$BUILD/lib/"
cp "$TINYASR/include/tinyasr.h" "$TINYASR/include/tinylid.h" "$ROOT/include/"

echo "==> Compiling Swift"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
    -import-objc-header "$ROOT/include/Bridging.h" -I "$ROOT/include" \
    -L "$BUILD/lib" -ltinyasr \
    -framework AppKit -framework SwiftUI -framework AVFoundation -framework ServiceManagement \
    "$ROOT"/Sources/*.swift "$ROOT"/Sources/Mochi/*.swift -o "$BUILD/TinyDictate"

echo "==> Packaging $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/TinyDictate" "$APP/Contents/MacOS/"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/"

echo "==> App icon (drawn by the app itself)"
ICONSET="$BUILD/AppIcon.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
"$BUILD/TinyDictate" --render-icon "$BUILD/icon-1024.png"
for s in 16 32 128 256 512; do
    sips -z $s $s "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - --identifier local.tinydictate.app "$APP"
echo "Done: $APP"
