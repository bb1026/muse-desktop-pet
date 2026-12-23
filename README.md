# Muse 桌面宠物（Mac 版）

把你的 Muse 变成桌面上会动、能互动的电子宠物。形象可以跟随你自己的 Muse 头像。

> 本项目已停更，不再更新。使用者可以自由开发、修改和分发。

## 功能
- 全身动态形象：待机 / 醒来 / 干活 / 做东西 / 开心
- 单击摸摸、双击打开 Muse 聊天、拖动、右键菜单、菜单栏爪子图标
- 形态：自动跟随电脑（看电视陪看、玩游戏加油、工作干活）、摸鱼、自己玩耍走动
- 随机说话、无聊找主人、隐藏到菜单栏
- 右键查看词元 / 重置时间 / 任务，点「更新词元」让你的 Muse 同步
- 在线更新：右键「检查更新」，有新版自动下载校验、编译安装并重启
- 离线可用：全部本地运行，信息用本地缓存

## 安装
一键安装（推荐）：打开「终端」，粘贴这一行回车，不用下载解压，也不会被 macOS 拦：
```bash
curl -fsSL https://raw.githubusercontent.com/bb1026/muse-desktop-pet/main/install.sh | zsh
```

手动安装：
1. 在 Releases 下载发布包并解压
2. 双击「安装.command」，等编译完，宠物自动出现在桌面，菜单栏有爪子图标
需要 macOS 13+ 和 Xcode 命令行工具（没有的话系统会提示安装）。

### 第一次打开被 macOS 拦了怎么办
安装脚本没有 Apple 签名，第一次打开可能弹窗：
「未打开“安装.command”，Apple 无法验证是否包含恶意软件」。
这不是包坏了，是 macOS 对外来文件的例行拦截。两种放行方法，任选一种：

方法一（系统设置放行）：
1. 点弹窗里的「完成」
2. 打开「系统设置 → 隐私与安全性」，拉到下面
3. 点「仍要打开」旁边的按钮，再双击「安装.command」

方法二（终端一行命令）：
打开「终端」，粘贴下面这行回车（路径换成你解压出来的文件夹），再双击安装：
```bash
xattr -dr com.apple.quarantine ~/Desktop/Muse桌面宠物公开版
```

放行一次就够了。以后版本更新走宠物右键「检查更新」在线更新，
不再需要重新下载安装包，也不会再被拦。

## 让形象跟随你自己的 Muse 头像
宠物会自动读取 Muse 软件本地的头像缓存，生成完整身形的动态形象，换头像自动跟随，不用手动导入。
如果自动获取不到，再用下面的手动形象包方法。把下面这段发给你的 Muse，它会帮你做形象包：

> 帮我做 Muse 桌面宠物的形象包：用你当前头像的动态素材，生成 5 个状态
> idle / waking / working / making / happy，每状态 50 张透明 PNG
> （frame_001.png … frame_050.png，320×400，全身带脚），
> 放到 ~/Library/Application Support/MusePet/Outfits/我的形象/ 对应状态文件夹里。
> 以后你换头像（节日套装等），再更新这个文件夹，宠物选「跟随我的 Muse」就会自动换上。

也可以把形象包打成 zip（里面是形象名文件夹），放进 `~/Library/Application Support/MusePet/Outfits/`，重启宠物自动导入。
放好后右键宠物 → 更换装扮 → 跟随我的 Muse。

## 信息同步接口（给你的 Muse）
宠物每 5 秒读 `~/Library/Application Support/MusePet/status.json`：
```json
{
  "updatedAt": "2026-01-01 12:00",
  "tokensText": "免费周额度已用 5%，额外词元还剩 …",
  "resetText": "2026-01-08 13:21 重置周额度",
  "tasks": [{"name": "每日任务", "status": "每天 10:07"}],
  "alert": "有新提醒时写这里，宠物会气泡提示",
  "outfit": "follow",
  "spaces": ["我的空间1", "我的空间2"]
}
```
`spaces` 写你自己的空间名（每人不一样），宠物右键「查看空间」就会显示你的空间，
点击打开 Muse 并提示打开哪个。点「更新词元」时宠物会写 `refresh-request.json` 并打开 Muse 聊天，
你的 Muse 看到后更新 status.json 即可。离线时宠物用 `status-cache.json` 缓存。

## 更新日志
每个版本的修改记录见 [CHANGELOG.md](CHANGELOG.md)，Release 页面也有对应说明。

## 卸载
右键退出宠物，删掉 `~/Applications/MusePet.app`。

## 让你的 Muse 知道你有桌面宠物

装好后，在 Muse 聊天里发这一句：

> 我装了 Muse 桌面宠物。以后定期把台词、互动问题、词元、任务、空间同步到我 Mac 的 `~/Library/Application Support/MusePet/status.json`，性格语气跟随你在软件里的设置；换形象时生成形象包 zip 放进 `~/Library/Application Support/MusePet/Outfits/`。

你的 Muse 会记住，之后自动同步，宠物随机抽台词和问题跟你互动。
