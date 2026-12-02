# CodexWallpaperEngine

给 macOS Codex 桌面应用添加动态背景、照片或视频的本地菜单栏助手。当前版本为 1.0.1。

这是个人开发的非官方增强，不修改 Codex 的安装文件，也不上传背景文件。Codex 更新后可能需要修复连接或重新适配界面。

## 功能

- 本地照片与循环视频背景，支持 HEIC/HEIF 照片转换。
- 「WallpaperMachine 壁纸库」默认从 `~/Library/Application Support/WallpaperMachine/Library` 读取视频和打包场景。在子菜单选择「选择壁纸目录…」可切换目录，助手会记住选择并显示新列表。场景以 30 FPS 为上限静音渲染，壁纸留在原目录。
- 在菜单栏切换背景。壁纸始终保持清晰，可独立调节亮度。
- 「外观预设」默认选中「预设1(默认)」，包含输入框和消息气泡的浅色玻璃及输入框前景配色。助手会记住选中的预设。
- 「壁纸遮罩强度」独立调节壁纸上的黑色遮罩，范围为 0%（透明）到 100%（纯黑）。
- 保存壁纸和外观设置；连接可用时自动恢复丢失的背景。

## 安装

使用前请先安装含 Codex 的 ChatGPT 桌面端。当前官方桌面端要求 macOS 14 或更新版本。 [系统要求](https://help.openai.com/en/articles/9275200-downloading-the-chatgpt-macos-app)

### 1. 从 GitHub Releases 下载 DMG

1. 打开发布页，在所选版本的 **Assets** 中下载 `CodexWallpaperEngine-<版本>-macOS-universal.dmg`。如果该版本没有 DMG，可以按下方步骤从源码构建。 [GitHub Releases](https://github.com/rookieaw/CodexWallpaperEngine/releases)
2. 双击打开 DMG，把「CodexWallpaperEngine」拖到「应用程序」。
3. 从「应用程序」打开「CodexWallpaperEngine」。

从「Codex 动态背景」升级时，先退出旧版助手，再将旧版 `.app` 移到废纸篓。新版会继续使用原有的壁纸设置。

下载和安装无需自行签名或另装 Node.js。安装包未经过 Apple 公证。如果 macOS 在首次打开时提示无法验证开发者，先关闭提示，再前往「系统设置」→「隐私与安全性」→「安全性」，找到对应的应用提示，点击「仍要打开」，并在弹窗中确认。 [Apple 首次打开说明](https://support.apple.com/zh-cn/102445)

### 2. 从源码构建 DMG

构建需要 macOS 13 或更新版本、Xcode Command Line Tools 和 Node.js 22 或更新版本。脚本优先使用已安装桌面端内置的 Node，也可通过 `NODE_BIN` 指定。

在仓库根目录运行以下命令。

```sh
bash scripts/run.sh
```

脚本会构建 Apple Silicon 和 Intel 通用的 `.app`，自动做 ad-hoc 签名，再生成并校验 DMG。

在 `dist/` 找到生成的 `CodexWallpaperEngine-<版本>-macOS-universal.dmg`，按上面的步骤拖入安装。`.app` 和 ZIP 也会保存在 `dist/`。重新打包同一版本前，请先移走同名 DMG。

## 使用

点击菜单栏星光图标选择背景。连接正常时直接应用，Codex 尚未运行时会正常打开。Codex 正在运行但背景连接未开启时，菜单显示「重启 Codex 以连接助手…」。确认后，助手退出并重新打开 Codex，再恢复已启用的背景。主动关闭的背景保持关闭。连接正常但背景待恢复时，菜单显示「重新应用背景」。背景正常显示时隐藏该操作。

完整操作见 [使用说明](docs/使用说明.txt)。

## 检查

```sh
bash scripts/check.sh
```

原生菜单、透明度更新与连接修复的回归检查使用模拟依赖，不会重启 Codex，也不会改变用户设置：

```sh
bash scripts/test-menu.sh
```

新建对话与已有对话的输入框分层回归使用离线 WebKit 页面，不读取 Codex 聊天或修改背景，需要正常的 macOS 图形会话：

```sh
bash scripts/test-composer.sh
```

Codex 正在运行时，可以用未占用的端口模拟背景连接未开启。以下检查验证「重启 Codex 以连接助手」和应用背景的确认流程，模拟取消后检查 Codex 进程和独立测试设置。

```sh
CODEXWALLPAPERENGINE_SMOKE_TEST_PORT=59917 dist/CodexWallpaperEngine.app/Contents/MacOS/CodexWallpaperEngine --cancel-repair-smoke-test
```

内置渲染器的回归测试会临时切换背景。请在已开启背景连接的测试窗口中，从命令行应用测试背景后运行：

```sh
NODE_BIN="/Applications/ChatGPT.app/Contents/Resources/cua_node/bin/node"
mkdir -p build/qa
"$NODE_BIN" src/helper.mjs apply-effect 9224 gradient
"$NODE_BIN" tests/test-light-effects.mjs 9224 build/qa
```

截图保存在被 Git 忽略的 `build/qa/`，可能包含聊天内容，请勿上传。测试完成后恢复测试前的效果和透明度。

可选 `--restore` 会测试菜单栏助手的自动恢复，要求助手正在运行且其保存的模式、透明度与测试前页面一致：

```sh
"$NODE_BIN" tests/test-light-effects.mjs 9224 build/qa --restore
```

不保证 Intel 实机表现；目前只验证了双架构编译，实际功能测试在 Apple Silicon Mac 上完成。

## 安全边界

- 通过本机 `127.0.0.1:9224` 的远程调试连接加载背景，不需要账号令牌或 API Key。
- 该调试连接也能访问 Codex 页面；只在可信电脑上使用，不要将端口代理到外网。
- 「关闭动态背景」只移除效果，不会关闭调试端口。需要关闭端口时退出 Codex，再普通启动。
- 媒体、用户设置、截图、聊天记录和签名证书不应提交到仓库。

## 项目结构

- `src/`：Swift 菜单栏助手、背景渲染器与应用信息。
- `assets/`：本项目生成的应用图标，不含用户媒体。
- `scripts/`：可重复的检查和打包命令。
- `tests/`：实际窗口集成测试。
- `tools/`：图标生成器与本地诊断脚本。
- `docs/`：需求、架构、使用说明和排障记录。

项目采用 [Apache License 2.0](LICENSE)。

## 开发与问题记录

按 [项目规则](AGENTS.md) 使用 GitHub Issue、开发分支、Commit 和 PR。Bug 的完整记录放在 Issue，本地排障文档链接对应问题；验收未完成时保持 Issue 开放，合并需用户明确确认。
