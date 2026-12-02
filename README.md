# CodexWallpaperEngine

CodexWallpaperEngine 是一个非官方 macOS 菜单栏助手，可以把本地图片、视频和Wallpaper engine壁纸库设为 Codex 聊天界面的背景。所有壁纸均在本机播放或渲染。

## 功能

- 从菜单栏选择本地照片或静音循环视频，支持 HEIC 和 HEIF 照片。
- 从 WallpaperMachine 壁纸库选择视频或场景。默认目录为 `~/Library/Application Support/WallpaperMachine/Library`，也可以选择其他目录。场景由 WebWallGL 实时渲染。
- WallpaperMachine是macOS端的Wallpaper Engine壁纸软件，虽然非官方，但是功能很丰富。下载地址：[WallpaperMachine](https://www.wallpapermachine.app/zh/)
- 分别调节壁纸亮度和黑色遮罩强度。默认外观预设为输入框和消息气泡加入浅色玻璃效果。
- 保存壁纸和外观设置，在连接可用时自动恢复已启用的背景。

## 致谢

本项目参考了以下两个项目。感谢原项目的作者、维护者和贡献者为开发与维护投入的时间和劳动。大家可以为他们点点Star。

- [CodexBackdrop](https://github.com/zczshahaha-del/CodexBackdrop)
- [dsh-wallpaper-engine](https://github.com/elysia395/dsh-wallpaper-engine)

## 软件界面

![雪夜房间壁纸下的 Codex 新对话界面](imgs/Steam%20Winter%20Sale%202024%20%3A%20Snowy%20Sanctuary%204K.png)

<details>
<summary>更多壁纸效果</summary>

![少女与猫壁纸下的 Codex 聊天界面](imgs/Girl%20and%20Cat%20%28Adjustable%3B%204k%29%20MX.png)

![蓝色动漫壁纸下的 Codex 聊天界面](imgs/%E5%8A%A8%E6%BC%AB.png)

![带时钟的蒙眼少女动态壁纸下的 Codex 聊天界面](imgs/%E8%92%99%E7%9C%BC%E5%B0%91%E5%A5%B3%204K%E5%8A%A8%E6%80%81%E5%A3%81%E7%BA%B8.png)

</details>

## 系统要求

- macOS 14 或更新版本，Apple Silicon（M1 或更新）或 Intel Mac。安装包含 Codex 的 ChatGPT 桌面应用，并将它放在「应用程序」中。 [OpenAI 官方系统要求](https://help.openai.com/en/articles/9275200-downloading-the-chatgpt-macos-app)
- 使用 DMG 安装时，助手会使用桌面端内置的 Node.js。从源码构建还需要 Xcode Command Line Tools 和 Node.js 22 或更新版本，构建脚本优先使用桌面端内置的 Node.js，也可通过 `NODE_BIN` 指定。

## 安装

### 从 GitHub Releases 安装

1. 安装包发布后，在所选版本的 **Assets** 中下载 `CodexWallpaperEngine-<版本>-macOS-universal.dmg`。 [GitHub Releases](https://github.com/rookieaw/CodexWallpaperEngine/releases)
2. 打开 DMG，将 `CodexWallpaperEngine.app` 拖到「应用程序」，然后启动。

如果首次打开时提示无法验证开发者，在「系统设置」→「隐私与安全性」中点击「仍要打开」。 [Apple 首次打开说明](https://support.apple.com/zh-cn/102445)

### 从源码安装

在本项目源码根目录运行。

```sh
bash scripts/run.sh
```

打开 `dist/` 中生成的通用 DMG，将 `CodexWallpaperEngine.app` 拖到「应用程序」，然后启动。

## 使用

点击菜单栏的星光图标，选择照片、视频或壁纸库中的场景。如果 Codex 已在运行但尚未开启背景连接，助手会在你确认后重启 Codex 并应用背景。 [完整使用说明](docs/使用说明.txt)


## 开源许可

本项目源码采用 Apache License 2.0 开源许可。
