# Tsibec-chat-export

**Chat Export**: a native macOS app (Swift + AppKit + Python) that saves your local AI conversations as clean Markdown. One window, three sources: **Claude** (Claude Code sessions or Claude Desktop chats), **ChatGPT** (the desktop app) and **Google Antigravity** (the desktop app, the IDE and the `agy` CLI). One click on a tile saves the last N turns, or the whole conversation.

**Download:** [Releases](https://github.com/czynk5tcn2-afk/Tsibec-chat-export/releases) (Apple Silicon, macOS 13+; releases before 2.0 ship the older separate Claude Export and ChatGPT Export apps). Unzip and drag the app into Applications. The app is not notarized, so the first time macOS blocks it, open **System Settings > Privacy & Security** and click **Open Anyway**. It also needs Apple's Command Line Tools (it runs the system `python3`). If they aren't installed, macOS asks to install them on your first export: click **Install**, or run `xcode-select --install` in Terminal.

中文：一个 Mac 小应用，把 Claude、ChatGPT 和 Antigravity（含 agy 命令行）的聊天记录干净地导出成 Markdown。下载解压拖进「应用程序」就能用；第一次被拦就去「系统设置 > 隐私与安全性」点「仍要打开」。另外要先装 Apple 的命令行工具（应用会用系统自带的 `python3`）：没装的话第一次导出会弹安装提示，点「安装」就行，或者在终端运行 `xcode-select --install`。

Source, build steps and details: [`app/`](app/README.md).

## License

[MIT](LICENSE)
