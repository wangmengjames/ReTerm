<p align="center"><img src="docs/icon.png" width="88" alt="ReTerm"></p>

<h1 align="center">ReTerm</h1>

<p align="center"><strong>找回刚关掉的终端，接着上次的对话继续做。</strong></p>

<p align="center">
  <a href="https://github.com/wangmengjames/ReTerm/releases/latest">下载 Mac 版</a> ·
  <a href="https://github.com/wangmengjames/ReTerm/releases/download/v0.7.0/ReTerm-demo-zh.mp4">看中文演示</a> ·
  <a href="README.md">English</a>
</p>

ReTerm 是一个 macOS 菜单栏工具。切换项目前，先把一组 Terminal 标签页存下来。下次按项目找回 Claude Code、Codex CLI 或 Antigravity CLI 标签页，在原目录继续工作。普通终端会在原目录打开一个新的 shell。

你还可以查看哪些 Claude Code 会话在等你处理，按需开启 AI 剩余额度监测。菜单栏默认只显示一个 ReTerm 图标。

<p align="center"><img src="docs/panel-zh.png" width="400" alt="ReTerm 中文面板示例，展示待处理会话、可恢复的对话和 AI 剩余额度"></p>

## 第一次使用

**macOS 13 及以上 · 支持 Apple 芯片和 Intel · [MIT 开源许可](LICENSE)**

1. 从[最新发布页](https://github.com/wangmengjames/ReTerm/releases/latest)下载 **ReTerm.zip**。解压，将 **ReTerm.app** 拖到「应用程序」并打开。应用使用临时签名，尚未经过 Apple 公证。若 macOS 拦截首次启动，请先核对来源，确认信任后再到「系统设置 → 隐私与安全性」选择「仍要打开」。
2. 点菜单栏的回转箭头，进入 **⚙︎ → 试用示例**，点 **恢复对话**。示例使用虚构的项目，不会打开或关闭真实标签页。
3. 在 Mac 自带的 **Terminal（终端）** 里进入一个项目文件夹，回到 ReTerm 点 **保存快照**。当前标签页会保持打开。以后想回到这个项目，在记录里点 **打开** 或 **恢复对话** 即可。

<details>
<summary>用终端安装，或从源码编译</summary>

[安装脚本](install.sh)会下载最新版，根据 GitHub 发布页提供的摘要校验压缩包，验证应用签名，然后安装到 `~/Applications` 并启动。替换已有版本时会保留一份旧版，方便回退。

```sh
curl -fsSL https://raw.githubusercontent.com/wangmengjames/ReTerm/main/install.sh | zsh
```

从源码编译需要 Xcode 命令行工具。如果 ReTerm 正在运行，请先退出，再执行以下命令。

```sh
git clone https://github.com/wangmengjames/ReTerm.git
cd ReTerm
./build.sh install
open ~/Applications/ReTerm.app
```

</details>

## 保存和恢复

| 想做什么 | 在 ReTerm 里怎么做 |
| --- | --- |
| 先保存，继续工作 | 点 **保存快照**，记录当前检测到的所有 Terminal 标签页，任务继续运行。 |
| 只关闭部分标签页 | 点 **保存并关闭…**，逐项检查，取消勾选需要保持运行的标签页，再点 **保存并关闭所选项**。 |
| 接着上次的对话 | 点 **恢复对话**，ReTerm 会调用 `claude --resume` 或 `codex resume`。如果没能记录 Codex 会话编号，点 **打开** 后需要在 Codex 中选择会话。 |
| 恢复一组标签页 | 点 **全部重新打开**，会跳过已标记为重新打开的条目。若快捷键可用，按 **⌃⌥⌘T** 可找回最近关闭且尚未重新打开的一项。 |
| 找到常用项目 | 点放大镜搜索、置顶或删除记录。历史最多保留 30 组，置顶项单独保存。 |

**关闭标签页会中断其中的进程**，包括本地服务、编译和正在执行的 AI 任务。请先保存工作。ReTerm 能重开目录，或调用对应的命令行工具恢复对话。正在运行的命令、滚动记录和进程里未保存的内容都无法恢复。同一窗口里还有其他标签页时，已结束任务的标签页可能仍然可见。

恢复时，ReTerm 会先检查目录和所需的命令，再尝试在新标签页中核实 shell 所在的目录或会话编号。记录旁的对勾表示已确认重新打开。看到 **待核实** 时，请先查看 Terminal，避免重复启动。遇到 **失败**，请检查原磁盘、文件夹权限、登录 shell 及终端报错。原窗口位置仍在当前屏幕范围内时，ReTerm 也会尝试恢复位置和大小。

**Antigravity CLI** 使用明确的启动会话编号请求恢复，例如 `agy --conversation <UUID>`。没有可靠编号时，**新开会话** 只在原目录启动 `agy`，不会擅自继续最近的对话。请在终端核实实际打开的会话。

### 哪些会话会自动保存？

- **Terminal 中的 Claude Code** 会话，即使你手动关了窗口，也可能出现在 **今天关闭**。ReTerm 需要事先检测到这个会话。从未发送过消息的空会话会跳过，每天最多自动记录 40 项。可在 **⚙︎ → 自动记住我自己关掉的会话** 中关闭此功能。
- **Codex CLI、Antigravity CLI 和普通终端** 需要在关闭前手动保存快照，或通过 **保存并关闭…** 记录。
- **正在运行的 Claude Code 会话** 还可从 iTerm2、VS Code 及同类编辑器、Claude 桌面版中列出。有 **前往** 按钮时可以直接跳转。tmux 中的会话只能查看。保存与恢复标签页仅支持 Mac 自带的 Terminal。在面板里右键点击其中一个 Terminal 的 Claude Code 会话，可选择 **保存并结束会话…**。

## 可选的 AI 用量监测

打开 **⚙︎ → AI 用量与菜单栏…**。为想查看的来源开启 **监测**，然后分别勾选 **面板** 和 **菜单栏**。拿到有效百分比后，就能将它放到菜单栏。点 **仅显示图标** 可清除菜单栏上的数字，保留监测。也可以单独显示等待你回复或授权的 Claude Code 会话数。

每个来源默认显示**剩余比例最低的一项额度**。点开一行可查看所有周期、采样时间和已知的重置时间。ReTerm 约每 5 分钟检查一次。额度重置或采样超过 15 分钟后，旧百分比会消失。**套餐标签**只改变显示名称，无法核实订阅或更改额度。

| 来源 | 连接方式和数据范围 |
| --- | --- |
| ChatGPT · Codex | 先登录 Codex CLI。这里只显示 Codex 工具返回的额度，ChatGPT 聊天可能有其他限制。 |
| Claude Code | 开启监测后用 `claude auth status --json` 查询套餐。要接收剩余百分比，点 **连接状态行…**，确认后重启 Claude Code。通过 [Claude Code 状态行](https://code.claude.com/docs/en/statusline) 接收额度，已有 HUD 继续收到原始输入。仅保存额度数字和时间。可能需要正常使用一次对话才会出现读数。 |
| Claude 桌面版 | 读取桌面应用最新的本机额度记录。没有百分比时，可显示当天在本机使用桌面版的估算前台时长，排除 Claude Code、网页和长时间空闲。 |
| Antigravity | 需登录支持 `agy usage --json` 的命令行工具。只统计 Antigravity 中的 Gemini 模型，与 Gemini 网页版分开显示。 |
| Gemini 网页版 · 测试版 | 需要下方的可选 Chrome 扩展。目前试验性支持英文、简体中文和繁体中文用量页。 |
| Cursor · 测试版 | 点 **连接…**，在单独的窗口里登录 Cursor 官网，再点 **检查用量**。若页面提供 Auto 和 API 百分比，会分开显示。相关接口未公开，可能变化。点 **断开连接** 可清除 ReTerm 内的 WebKit 登录数据。 |

<details>
<summary>在 Chrome 121 或更高版本中连接 Gemini 网页版</summary>

1. 在 Gemini 网页版一行，点 **设置 Chrome… → 设置并显示文件夹**。ReTerm 会注册本机通信程序，并在访达中定位 **GeminiBridge** 文件夹。
2. 从旧版升级时，重新执行上一步并在 Chrome 中重新加载扩展。首次使用时，在 Chrome 打开 `chrome://extensions`，开启「开发者模式」，点「加载已解压的扩展程序」并选择该文件夹。
3. 登录后确认能看到 [Gemini 用量页](https://gemini.google.com/usage)。在 Chrome 点 **ReTerm – Gemini web usage** 扩展图标开始检查，再点一次即可停止。

开启后，扩展每 5 分钟通过临时后台标签页检查一次。你切换过去操作的标签页会保留。图标显示 **…** 时会稍后重试，显示 **!** 时检查已暂停。请核对登录状态、页面语言和 ReTerm 安装位置，再点扩展图标重试。ReTerm 面板里的刷新按钮只会重新读取最近一次网页采样。

</details>

## 常见问题

- **找不到菜单栏图标？** 从访达或聚焦搜索重新打开 ReTerm。如果某块屏幕的菜单栏太拥挤，可在用量设置中选择 **仅显示图标**。
- **无法控制终端？** 到「系统设置 → 隐私与安全性 → 自动化 → ReTerm」检查 Terminal 权限。切换、关闭和定位窗口时可能需要授权。更新后系统可能再次询问。
- **看不到额度？** 点 **管理来源**，检查登录状态和对应的命令行工具，再选 **重试** 或 **全部刷新**。暂时没有读数时，无法据此判断额度是否耗尽。
- **如何更新？** 点 **⚙︎ → 检查 ReTerm 更新…** 升级本应用。点 **⚙︎ → 更新命令行工具**，再选 **Claude Code、Codex 或 Antigravity**。ReTerm 会识别安装来源。内置版会引导你打开所属应用。独立版确认后只会运行所选工具的更新命令，不会关闭 Terminal 标签页。Codex 自身的更新可能重启后台服务，请先等任务完成。

有些功能依赖本地会话记录或第三方页面格式，可能随版本变化。欢迎[提交问题](https://github.com/wangmengjames/ReTerm/issues)，请附上 macOS 和 ReTerm 版本、复现步骤，以及遮去私人信息的截图。

## 隐私和本地数据

ReTerm 读取本机进程与会话信息，包括用于生成标题的对话记录片段。历史、置顶项和最新的 Gemini 网页版采样保存在 `~/Library/Application Support/ReTerm`。共享屏幕时，可开启 **⚙︎ → 隐藏会话标题和路径**。此设置只遮盖面板和历史窗口里的信息，原始记录与 Terminal 窗口保持不变。

AI 用量监测按需启用。Codex 和 Antigravity 通过各自的工具查询，不发送模型提示。Cursor 单独登录。Gemini 扩展仅向 ReTerm 传递用量百分比、周期标签和重置时间文字。ReTerm 每天最多自动向 GitHub 检查一次更新，不会把用量或会话历史发送到 GitHub。

<details>
<summary>命令行用法</summary>

请按实际安装位置调整路径。会话与历史输出可能含有私人路径和标题。

```sh
reterm="$HOME/Applications/ReTerm.app/Contents/MacOS/ReTerm"
"$reterm" --usage          # 已启用的数据来源，不含账号标识
"$reterm" --live           # 正在运行的 Claude Code 会话
"$reterm" --list           # 检测到的 Terminal 标签页
"$reterm" --history        # 保存的历史分组
"$reterm" --check-update   # 当前版本和最新发布版本
```

还可使用 `--jump <session-id>`、`--finish <session-id>` 和 `--update-claude`。其中 `--finish` 会保存并结束对应的会话。

</details>

移动或卸载应用前，如已连接 Claude Code，请先到 **AI 用量与菜单栏** 断开状态行，恢复 Claude Code 的 `settings.json` 中原有的命令。重启 Claude Code 后生效。

如需卸载，请先断开已连接的 Cursor。若安装过 Gemini 扩展，请移除扩展及其注册文件 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/io.github.reterm.gemini.json`。选择 **⚙︎ → 退出 ReTerm**，再删除应用。若还想清除本机历史和置顶项，可删除 `~/Library/Application Support/ReTerm`。
