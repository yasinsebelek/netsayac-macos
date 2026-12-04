#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="$PROJECT_DIR/dist/NetSayac.app"
DEST_APP="/Applications/NetSayac.app"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS_DIR/com.netsayac.app.plist"

if [[ ! -d "$SOURCE_APP" ]]; then
    echo "dist/NetSayac.app bulunamadı, önce derleniyor..."
    "$PROJECT_DIR/Scripts/build_app.sh"
fi

echo "Çalışan eski NetSayaç örnekleri kapatılıyor..."
pkill -x NetSayac 2>/dev/null || true
sleep 0.5

echo "NetSayac.app -> /Applications/NetSayac.app kopyalanıyor..."
rm -rf "$DEST_APP"
ditto "$SOURCE_APP" "$DEST_APP"
xattr -cr "$DEST_APP" 2>/dev/null || true

echo "Otomatik başlatma (LaunchAgent) yapılandırılıyor..."
mkdir -p "$LAUNCH_AGENTS_DIR"
cat > "$PLIST_PATH" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.netsayac.app</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/NetSayac.app/Contents/MacOS/NetSayac</string>
        <string>--background</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ProcessType</key>
    <string>Background</string>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
EOF

echo "Kurulum tamamlandı!"
echo "Uygulamayı başlatmak için: open /Applications/NetSayac.app"
