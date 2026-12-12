// Every piece of visible text in the app. main.swift is shared between languages;
// only this file (and ChatReader.swift's messages) changes per language.
import Foundation

enum L {
    static let appName = "Chat Export"
    static let defaultFolder = "Documents/Chat-Exports"
    static let debugFolder = "Debug"

    static func turns(_ n: Int) -> String { n == 1 ? "1 turn" : "\(n) turns" }
    /// 0 means "All": the whole conversation (or all loaded turns).
    static func exportName(_ n: Int) -> String { n == 0 ? "all turns" : "last \(turns(n))" }

    static func sourceTitle(_ s: Source) -> String {
        switch s {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .antigravity: return "Antigravity"
        }
    }
    static func sourceTip(_ s: Source) -> String {
        switch s {
        case .claude: return "Claude Code sessions or Claude Desktop chats"
        case .chatgpt: return "The chat open in ChatGPT Desktop"
        case .antigravity: return "Antigravity app, IDE and agy CLI conversations"
        }
    }
    static let codeTip = "Export a Claude Code session (reads local transcripts)"
    static let chatTip = "Export a regular chat from Claude Desktop"

    // Tiles
    static let turnsUnit = "turns"
    static let all = "All"
    static func exportAction(_ n: Int) -> String { "Export \(exportName(n))" }
    static func tileTip(_ n: Int) -> String { "Export \(exportName(n)) (\u{2318}\(n))" }
    static let customA11y = "Custom turn count"
    static func customTip(_ max: Int) -> String { "Type 1\u{2013}\(max), then click Export" }
    static func customFieldA11y(_ max: Int) -> String { "Custom turn count (1\u{2013}\(max))" }
    static let exportButton = "Export"
    static let customExportA11y = "Export custom turn count"
    static func customRange(_ max: Int) -> String { "Enter a whole number from 1 to \(max)." }

    // Settings
    static let settings = "Settings"
    static let settingsTip = "Settings (\u{2318},)"
    static let settingsMenu = "Settings\u{2026}"
    static let saveTo = "Save to"
    static let openFolder = "Open folder"
    static let openInFinder = "Open in Finder"
    static let change = "Change\u{2026}"
    static let saveHere = "Save Here"
    static let clipboard = "Also copy to clipboard"
    static let settingsNotes = [
        "Claude Chat reads the Claude Desktop window through macOS Accessibility, read-only. Permission lives in System Settings \u{2192} Privacy & Security \u{2192} Accessibility.",
        "ChatGPT is read over a local debug port. While it is on, other programs on this Mac can read ChatGPT's page too. Quit ChatGPT (\u{2318}Q) to turn it off.",
        "Antigravity is read from its local files (~/.gemini/antigravity). Nothing is sent anywhere.",
    ]

    // Core
    static let missingCore = "The app is missing an export core. Please reinstall."
    static func pythonFailed(_ e: String) -> String { "Could not run Python: \(e)" }
    static let coreNoOutput = "The export core returned nothing."
    static let coreFailed = "The export core failed (Python 3 may be missing; install Xcode Command Line Tools first)."

    // Target line
    static func targetTip(_ s: Source) -> String {
        switch s {
        case .chatgpt: return "Click to open ChatGPT in debug mode, or switch to it"
        default: return "Click to choose another conversation"
        }
    }
    static let chatReady = "Reads the chat open in Claude Desktop"
    static let chatNeedsAccess = "Needs Accessibility permission first. Click here"
    static let untitled = "Untitled"
    static func sessionLine(_ title: String, turns n: Int, auto: Bool) -> String {
        "\u{201C}\(title)\u{201D}" + (n >= 0 ? ", \(turns(n))" : "") + (auto ? " \u{00B7} follows newest" : "")
    }
    static func noSessions(_ s: Source) -> String {
        s == .antigravity ? "No Antigravity conversations found" : "No Claude Code sessions found"
    }
    static let autoNewest = "Auto: follow the most recently updated"
    static func sessionMenuItem(_ title: String, updated: String, surface: String?) -> String {
        var t = "\(title)    \(updated)"
        if let s = surface, !s.isEmpty, s != "app" { t += "  \u{00B7} \(s.uppercased())" }
        return t
    }
    static let enableAccess = "Turn on \u{201C}Chat Export\u{201D} in the list, then come back here."
    static let gptChecking = "Checking\u{2026}"
    static let gptLaunching = "Opening\u{2026}"
    static let gptOpenDebug = "Open ChatGPT in debug mode"
    static let gptReady = "Debug mode on \u{00B7} ready to export"

    // Status
    static func hint(_ s: Source, chat: Bool) -> String {
        switch s {
        case .chatgpt: return "Open the chat in ChatGPT, then click a turn count."
        case .claude where chat: return "Click a turn count to export the chat open in Claude."
        default: return "Click a turn count to export the conversation above."
        }
    }
    static let revealInFinder = "Show in Finder"
    static let copied = ", also copied to clipboard"
    static func exporting(_ n: Int) -> String { "Exporting \(exportName(n))\u{2026}" }
    static let exportFailed = "Export failed."
    static let exportedFallback = "Exported"

    // Claude Chat
    static let chatAccessError = "No Accessibility permission yet. Click the line above to turn it on."
    static let capturingTree = "Saving the window structure\u{2026}"
    static let readingClaude = "Reading the Claude window\u{2026}"
    static func treeSaved(_ m: String) -> String { "\(m). Window structure saved." }
    static func chatFileTag(all: Bool, count: Int) -> String { (all ? "All" : "Last") + "\(count)" }
    static func chatSaved(requested n: Int, got c: Int, partial: Bool) -> String {
        n == 0 ? "Exported all \(turns(c))" + (partial ? " (loaded in the window; scroll up to get more)" : "")
               : "Exported \(exportName(c))" + (c < n ? " (the chat has only \(turns(c)))" : "")
    }
    static func saveFailed(_ e: String) -> String { "Could not save: \(e)" }

    // ChatGPT
    static let gptOpening = "Opening ChatGPT in debug mode\u{2026}"
    static let gptOpened = "ChatGPT is in debug mode. Open a chat, then click a turn count."
    static let gptCouldNotOpen = "Could not open ChatGPT."
    static func gptExporting(_ n: Int) -> String { "Exporting \(exportName(n)), scrolling to the newest message\u{2026}" }
    static func gptSaved(requested n: Int, rounds: Int, stopped: Int) -> String {
        (n == 0 ? "Saved all \(turns(rounds)) (loaded on the page)" : "Saved \(exportName(n))")
            + (stopped > 0 ? ", \(stopped) of them interrupted" : "")
    }
    static let restartTitle = "ChatGPT needs one restart"
    static let restartInfo = "ChatGPT is in normal mode, so its chats can't be read.\n\nMake sure there is no unsent draft in the input box, then click Restart: ChatGPT quits normally (like \u{2318}Q) and reopens in debug mode. Keep it running and you won't need to do this again."
    static let restartButton = "Restart"
    static let cancel = "Cancel"
    static let restartCancelled = "Cancelled. ChatGPT was not restarted."
    static let gptWaitingQuit = "Waiting for ChatGPT to quit\u{2026}"
    static let gptQuitLaunching = "ChatGPT quit. Opening it in debug mode\u{2026}"
    static let gptDidNotQuit = "ChatGPT did not quit (it may be asking you to confirm something). Deal with that and try again; it was not force-closed."
    static let gptNoWindowList = "Several chat windows are open, but the list couldn't be read."
    static let chooseWindowTitle = "Which chat should be exported?"
    static let chooseWindowInfo = "Several chat windows are open in ChatGPT."
    static let gptUntitled = "ChatGPT chat"
    static func windowItem(_ t: String, loaded: Int) -> String { "\(t) (\(turns(loaded)) loaded)" }
    static let cancelled = "Cancelled."

    // Menus
    static let quit = "Quit Chat Export"
    static let editMenu = "Edit"
    static let cut = "Cut"
    static let copy = "Copy"
    static let paste = "Paste"
    static let selectAll = "Select All"
    static let exportMenu = "Export"
}
