#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH_DIR="/tmp/netsayac-build"
STAGE_DIR="/tmp/netsayac-stage"
DIST_DIR="$PROJECT_DIR/dist"
APP_NAME="NetSayac"
BUNDLE_PATH="$STAGE_DIR/$APP_NAME.app"
FINAL_BUNDLE_PATH="$DIST_DIR/$APP_NAME.app"

export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
export CLANG_MODULE_CACHE_PATH="/tmp/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="/tmp/swift-cache"

echo "1/4 Release binary derleniyor (Apple Silicon arm64)..."
cd "$PROJECT_DIR"
swift build \
    -c release \
    --disable-sandbox \
    --scratch-path "$SCRATCH_DIR" \
    --cache-path /tmp/swiftpm-cache \
    --config-path /tmp/swiftpm-config \
    --security-path /tmp/swiftpm-security

BIN_DIR="$(swift build -c release --disable-sandbox --scratch-path "$SCRATCH_DIR" --cache-path /tmp/swiftpm-cache --config-path /tmp/swiftpm-config --security-path /tmp/swiftpm-security --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"

if [[ ! -f "$EXECUTABLE" ]]; then
    echo "Hata: Derlenen binary bulunamadı: $EXECUTABLE" >&2
    exit 1
fi

echo "2/4 Uygulama ikonu (.icns) oluşturuluyor..."
rm -rf "$STAGE_DIR"
mkdir -p "$BUNDLE_PATH/Contents/MacOS" "$BUNDLE_PATH/Contents/Resources"

ICONSET_DIR="$STAGE_DIR/AppIcon.iconset"
swift "$PROJECT_DIR/Scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$BUNDLE_PATH/Contents/Resources/AppIcon.icns"

echo "3/4 NetSayac.app paketi hazırlanıyor..."
cp "$EXECUTABLE" "$BUNDLE_PATH/Contents/MacOS/$APP_NAME"
chmod +x "$BUNDLE_PATH/Contents/MacOS/$APP_NAME"

cat > "$BUNDLE_PATH/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>tr</string>
    <key>CFBundleDisplayName</key>
    <string>NetSayaç</string>
    <key>CFBundleExecutable</key>
    <string>NetSayac</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.netsayac.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NetSayaç</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
EOF

echo "4/4 Ad-hoc kod imzalama ve doğrulama..."
xattr -cr "$BUNDLE_PATH"
codesign --force --deep --sign - --timestamp=none "$BUNDLE_PATH"
codesign --verify --deep --strict "$BUNDLE_PATH"

mkdir -p "$DIST_DIR"
rm -rf "$FINAL_BUNDLE_PATH"
ditto "$BUNDLE_PATH" "$FINAL_BUNDLE_PATH"

echo "Tamamlandı! Uygulama hazır: $FINAL_BUNDLE_PATH"
