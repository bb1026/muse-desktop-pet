#!/bin/zsh
# Muse 桌面宠物一键安装：curl -fsSL https://raw.githubusercontent.com/bb1026/muse-desktop-pet/main/install.sh | zsh
set -e
echo "正在下载 Muse 桌面宠物…"
TMP="$(mktemp -d)"
curl -fsSL -o "$TMP/pet.zip" "https://github.com/bb1026/muse-desktop-pet/releases/latest/download/Muse.zip"
cd "$TMP"
unzip -qo pet.zip
DIR="$(find . -maxdepth 1 -type d -name '*Muse*' | head -1)"
cd "$DIR"
echo "正在安装…"
zsh "安装.command" </dev/null || true
echo "完成。宠物在桌面上，菜单栏有爪子图标，右键宠物看全部功能。"
