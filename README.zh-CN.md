# Tsibec-chat-export

[English](README.md)

**对话导出**：一个原生 macOS 应用（Swift + AppKit + Python），把你电脑上的 AI 聊天记录存成干净的 Markdown。一个窗口，三个来源：**Claude**（Claude Code 会话或 Claude 桌面版聊天）、**ChatGPT**（桌面版）和 **Google Antigravity**（桌面版、IDE 和 `agy` 命令行）。点一下格子，就把最近 N 轮或者整段对话存下来。

<img src="docs/screenshot-zh.png" width="440" alt="对话导出窗口：Claude、ChatGPT、Antigravity 三个标签，下面是导出全部、2、3、5 轮的格子">

**下载：**[Releases](https://github.com/czynk5tcn2-afk/Tsibec-chat-export/releases)（Apple 芯片，macOS 13 及以上；2.0 之前的版本是分开的「Claude导出」和「ChatGPT导出」两个应用）。解压后把应用拖进「应用程序」。这个应用没有经过苹果公证，第一次打开被拦的话，去「系统设置 > 隐私与安全性」点「仍要打开」。它还需要 Apple 的命令行工具（会用系统自带的 `python3`）：没装的话第一次导出会弹安装提示，点「安装」就行，或者在终端运行 `xcode-select --install`。

源码、构建步骤和更多说明：[`app/`](app/README.md)。

## 许可

[MIT](LICENSE)
