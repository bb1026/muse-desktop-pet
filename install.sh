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
# 覆盖为仓库最新源码，保证一键装到最新版
curl -fsSL -o "MusePet/main.swift" "https://raw.githubusercontent.com/bb1026/muse-desktop-pet/main/MusePet/main.swift?t=$(date +%s)"
curl -fsSL -o "安装.command" "https://raw.githubusercontent.com/bb1026/muse-desktop-pet/main/%E5%AE%89%E8%A3%85.command?t=$(date +%s)"
echo "正在安装…"
zsh "安装.command" </dev/null
echo "完成。宠物在桌面上，菜单栏有爪子图标，右键宠物看全部功能。"
