#!/bin/zsh
# Muse 桌面宠物 v3.1 安装：本地编译成 App，装到 ~/Applications 并打开。
set -e
cd "$(dirname "$0")"

APP_DIR="$HOME/Applications/MusePet.app"
SUPPORT_DIR="$HOME/Library/Application Support/MusePet"
echo "正在做你的 Muse 桌面宠物 v3.1…"

# 关掉旧版
pkill -9 -f MusePet 2>/dev/null || true
killall -9 MusePet 2>/dev/null || true
sleep 2

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$SUPPORT_DIR/Outfits"
cp MusePet/Info.plist "$APP_DIR/Contents/Info.plist"
cp -R MusePet/Resources/Outfits "$APP_DIR/Contents/Resources/Outfits"
[ -f "$SUPPORT_DIR/status.json" ] || cp MusePet/status.json "$SUPPORT_DIR/status.json"

# 图标
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 64 128 256 512; do
  sips -z $size $size MusePet/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double MusePet/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

# 编译（按本机芯片）
ARCH="$(uname -m)"
swiftc -O -target "${ARCH}-apple-macos13.0" -framework AppKit -framework AVFoundation \
  MusePet/main.swift -o "$APP_DIR/Contents/MacOS/MusePet"

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
xattr -dr com.apple.quarantine "$APP_DIR" 2>/dev/null || true

echo "装好了，正在打开…"
open "$APP_DIR"
echo "完成。宠物在桌面上，菜单栏有爪子图标。右键宠物看全部功能。"
[ -t 0 ] && read -k 1 "?按任意键关闭这个窗口" || true
