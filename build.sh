#!/bin/bash
# Builds TinyDictate.app: tinyasr (Rust) + Swift menu-bar app + bundled models (fully offline at runtime).
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
VENDOR="$ROOT/vendor/tinyasr"
MODELS="$ROOT/models"
OUT="$ROOT/build"
APP="$OUT/TinyDictate.app"

# 1. tinyasr static library (source only; its repo also holds all models, so skip those)
if [ ! -d "$VENDOR/src" ]; then
  mkdir -p "$ROOT/vendor"
  git clone --depth 1 --filter=blob:limit=2m --no-checkout https://github.com/dkaraush/tinyasr.git "$VENDOR"
  git -C "$VENDOR" sparse-checkout set --no-cone '/*' '!/models/' '!/benchmark.html'
  git -C "$VENDOR" checkout
fi
if [ ! -f "$VENDOR/target/release/libtinyasr.a" ]; then
  CARGO="$(command -v cargo || ls ~/.cargo/bin/cargo ~/.rustup/toolchains/*/bin/cargo 2>/dev/null | head -1 || true)"
  [ -n "$CARGO" ] || { echo "Rust is required: https://rustup.rs" >&2; exit 1; }
  (cd "$VENDOR" && PATH="$(dirname "$CARGO"):$PATH" "$CARGO" build --release --features c-api)
fi
cp "$VENDOR"/include/tinyasr.h "$VENDOR"/include/tinylid.h "$ROOT/include/"

# 2. Models (downloaded once; the app never goes online)
mkdir -p "$MODELS"
for f in fa.tzf en-ru-uk.tzf silero_vad.onnx tinylid.bin; do
  if [ ! -f "$MODELS/$f" ]; then
    curl -fL --retry 3 -o "$MODELS/$f.gz" "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/$f.gz"
    gunzip -f "$MODELS/$f.gz"
  fi
done

# 3. Swift app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/models"
swiftc -O -target arm64-apple-macos13.0 \
  -import-objc-header include/Bridge.h \
  Sources/*.swift \
  -L "$VENDOR/target/release" -ltinyasr \
  -framework AppKit -framework AVFoundation -framework ServiceManagement -framework ApplicationServices \
  -o "$APP/Contents/MacOS/TinyDictate"

cp "$MODELS"/{fa.tzf,en-ru-uk.tzf,silero_vad.onnx,tinylid.bin} "$APP/Contents/Resources/models/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>TinyDictate</string>
  <key>CFBundleDisplayName</key><string>TinyDictate</string>
  <key>CFBundleIdentifier</key><string>local.tinydictate</string>
  <key>CFBundleExecutable</key><string>TinyDictate</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>TinyDictate صدای شما را روی همین مک (کاملاً آفلاین) به متن تبدیل می‌کند.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - --entitlements /dev/stdin "$APP" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
ENT

echo "Built: $APP"
