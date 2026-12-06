# ChatGPT Export

A minimal native macOS AppKit utility for exporting the **last N turns** (or all loaded turns) from the ChatGPT macOS desktop app to Markdown.

## Features

- **Quick tiles**: Export **All**, **Last 2**, **Last 3**, or a **Custom** turn count (1–30), with optional automatic clipboard copy.
- **One-click debug launch**: Status pill shows whether ChatGPT is running in normal or debug mode (`127.0.0.1:9230`) and offers a clean restart prompt (equivalent to `⌘Q`) when needed—never force-kills the app.
- **Window selector**: Prompts you to choose when multiple ChatGPT chat windows are open.
- **Default export path**: `~/Documents/ChatGPT-Exports/MM.DD_HH.MM_LastN_ChatGPT.md` (or `AllN`).

## Build & Install

```bash
./build.sh install
```

## Testing

```bash
python3 -m unittest discover -s tools -p 'test_*.py' -v
```

## License

MIT License (see `LICENSE`).
