# Tsibec-chat-export

[中文](README.zh-CN.md)

**Chat Export**: a native macOS app (Swift + AppKit + Python) that saves your local AI conversations as clean Markdown. One window, three sources: **Claude** (Claude Code sessions or Claude Desktop chats), **ChatGPT** (the desktop app) and **Google Antigravity** (the desktop app, the IDE and the `agy` CLI). One click on a tile saves the last N turns, or the whole conversation.

<img src="docs/screenshot.png" width="440" alt="Chat Export window: Claude, ChatGPT and Antigravity tabs, with tiles to export all, 2, 3 or 5 turns">

**Download:** [Releases](https://github.com/czynk5tcn2-afk/Tsibec-chat-export/releases) (Apple Silicon, macOS 13+; releases before 2.0 ship the older separate Claude Export and ChatGPT Export apps). Unzip and drag the app into Applications. The app is not notarized, so the first time macOS blocks it, open **System Settings > Privacy & Security** and click **Open Anyway**. It also needs Apple's Command Line Tools (it runs the system `python3`). If they aren't installed, macOS asks to install them on your first export: click **Install**, or run `xcode-select --install` in Terminal.

Source, build steps and details: [`app/`](app/README.md).

## License

[MIT](LICENSE)
