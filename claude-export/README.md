# Claude Export

A minimal native macOS AppKit utility for exporting the **last N turns** (or the entire conversation) from **Claude Code** or **Claude Desktop Chat** to Markdown.

## Features

- **Code mode**: Parses local Claude Code JSONL transcripts (`~/.claude/projects/*/*.jsonl`), isolates the active branch, and strips system reminders/tool results.
- **Chat mode**: Reads the active Claude Desktop window via macOS Accessibility (read-only, never restarts Claude) and converts headings, lists, tables, and fenced code blocks to Markdown.
- **Quick tiles**: Export **All**, **Last 2**, **Last 3**, or a **Custom** turn count (1–50), with optional automatic clipboard copy.
- **Default export path**: `~/Documents/Claude-Exports/MM.DD_HH.MM_LastN_Claude.md` (or `AllN`).

## Build & Install

```bash
./build.sh install
```

To preserve macOS Accessibility permissions across rebuilds, pass a local code-signing identity:

```bash
CODESIGN_IDENTITY="Your Signing Identity" ./build.sh install
```

## Testing

```bash
python3 -m unittest discover -s tools -p 'test_*.py' -v
```

## License

MIT License (see `LICENSE`).
