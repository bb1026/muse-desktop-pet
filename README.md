# Muse 桌面宠物（Mac 版）

把你的 Muse 变成桌面上会动、能互动的电子宠物。形象可以跟随你自己的 Muse 头像。

## 功能
- 全身动态形象：待机 / 醒来 / 干活 / 做东西 / 开心
- 单击摸摸、双击打开 Muse 聊天、拖动、右键菜单、菜单栏爪子图标
- 形态：自动跟随电脑（看电视陪看、玩游戏加油、工作干活）、摸鱼、自己玩耍走动
- 随机说话、无聊找主人、隐藏到菜单栏
- 右键查看词元 / 重置时间 / 任务，点「更新词元」让你的 Muse 同步
- 在线更新：右键「检查更新」，有新版自动下载校验、编译安装并重启
- 离线可用：全部本地运行，信息用本地缓存

## 安装
1. 下载发布包并解压
2. 右键点「安装.command」→ 打开（第一次 macOS 会拦，右键打开就能过）
3. 等编译完，宠物自动出现在桌面，菜单栏有爪子图标
需要 macOS 13+ 和 Xcode 命令行工具（没有的话系统会提示安装）。

## 让形象跟随你自己的 Muse 头像
宠物默认是通用形象。把下面这段发给你的 Muse，它会帮你做形象包：

> 帮我做 Muse 桌面宠物的形象包：用你当前头像的动态素材，生成 5 个状态
> idle / waking / working / making / happy，每状态 50 张透明 PNG
> （frame_001.png … frame_050.png，320×400，全身带脚），
> 放到 ~/Library/Application Support/MusePet/Outfits/我的形象/ 对应状态文件夹里。
> 以后你换头像（节日套装等），再更新这个文件夹，宠物选「跟随我的 Muse」就会自动换上。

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
  "outfit": "follow"
}
```
点「更新词元」时宠物会写 `refresh-request.json` 并打开 Muse 聊天，
你的 Muse 看到后更新 status.json 即可。离线时宠物用 `status-cache.json` 缓存。

## 卸载
右键退出宠物，删掉 `~/Applications/MusePet.app`。
