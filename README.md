# Tsibec-chat-export

Native macOS apps (Swift + AppKit + Python) to export your local AI chat histories into clean Markdown files.

![Claude Export and ChatGPT Export windows](docs/screenshot.png)

**Download:** [Claude Export and ChatGPT Export for macOS (Apple Silicon, macOS 13+)](https://github.com/czynk5tcn2-afk/Tsibec-chat-export/releases/latest). Unzip and drag the app into Applications. The apps are not notarized, so the first time macOS blocks one, open **System Settings > Privacy & Security** and click **Open Anyway**. The apps also need Apple's Command Line Tools (they run the system `python3`). If they aren't installed, macOS asks to install them on your first export: click **Install**, or run `xcode-select --install` in Terminal.

- **Claude Export**: one click on a tile saves the last N turns (or the whole conversation) of Claude Code or the Claude desktop app as a Markdown file.
- **ChatGPT Export**: does the same for the ChatGPT desktop app on macOS: the last N turns, or all loaded turns, to Markdown.

中文：两个 Mac 小应用，把 Claude 和 ChatGPT 的聊天记录干净地导出成 Markdown。上面下载解压拖进「应用程序」就能用；第一次被拦就去「系统设置 > 隐私与安全性」点「仍要打开」。另外要先装 Apple 的命令行工具（应用会用系统自带的 `python3`）：没装的话第一次导出会弹安装提示，点「安装」就行，或者在终端运行 `xcode-select --install`。

- [`claude-export/`](claude-export/README.md) — Export Claude Desktop & Claude Code conversations.
- [`chatgpt-export/`](chatgpt-export/README.md) — Export ChatGPT desktop app conversations.

## License

[MIT](LICENSE)
