# Chat Export

A minimal native macOS AppKit app that saves the **last N turns** of an AI conversation as Markdown. One window, three sources:

| Source | What it reads |
|---|---|
| **Claude** · Code | Local Claude Code transcripts (`~/.claude/projects/*/*.jsonl`): active branch only, system reminders and tool results stripped. |
| **Claude** · Chat | The chat open in Claude Desktop, read through macOS Accessibility (read-only, never restarts Claude). Headings, lists, tables and code blocks become Markdown. |
| **ChatGPT** | The chat open in ChatGPT Desktop, read over a local debug port (`127.0.0.1:9230`). If ChatGPT runs in normal mode the app asks first, then quits it cleanly (like Cmd-Q) and reopens it in debug mode. |
| **Antigravity** | Google Antigravity conversations from the desktop app, the IDE and the `agy` CLI, read from local files under `~/.gemini/antigravity*` (readable transcripts, the SQLite step log, or the encrypted `.pb` conversation file). |

One turn = one message you sent plus every text reply to it. **All** exports the whole conversation (for Claude Chat and ChatGPT: every turn loaded in the window).

- **Quick tiles**: All, Last 2, Last 3, or a custom count (1–50; ChatGPT 1–30). Cmd-0 to Cmd-3 export from the keyboard, Option-Cmd-1/2/3 switch source.
- **Pick a conversation**: for Claude Code and Antigravity, click the line under the tabs to choose a session (default: follow the newest).
- **Output**: `~/Documents/Chat-Exports/MM.DD_HH.MM_LastN_<Source>.md` (or `AllN`), optionally copied to the clipboard too.

Nothing is uploaded anywhere: the app only reads files and windows on your Mac.

## Build & Install

```bash
./build.sh install
```

To preserve macOS Accessibility permissions across rebuilds, pass a local code-signing identity:

```bash
CODESIGN_IDENTITY="Your Signing Identity" ./build.sh install
```

The app runs the system `/usr/bin/python3` (Apple Command Line Tools). To redraw the icon: `python3 tools/make_icon.py` (needs Pillow).

## Testing

```bash
python3 -m unittest discover -s tools -p 'test_*.py' -v
```

## License

MIT License (see `LICENSE`).
