// Chat reader: uses macOS Accessibility to read text from the Claude Desktop window.
// Extracts AXDocumentArticle nodes, identifies speaker headings ("You said:"),
// skips UI buttons, and converts headings, lists, tables, and fenced code blocks to Markdown.
import AppKit

let claudeBundleID = "com.anthropic.claudefordesktop"

enum ChatReader {
    struct Turn { var user: String; var replies: [String] }
    struct Result { var title: String; var turns: [Turn]; var error: String?; var partial = false }

    static func trusted(prompt: Bool = false) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func str(_ e: AXUIElement, _ name: String) -> String? {
        guard let v = attr(e, name) else { return nil }
        if let s = v as? String { return s.isEmpty ? nil : s }
        if let a = v as? [String] { return a.isEmpty ? nil : a.joined(separator: " ") }
        return nil
    }

    static func children(_ e: AXUIElement) -> [AXUIElement] {
        (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    static func role(_ e: AXUIElement) -> String { str(e, kAXRoleAttribute) ?? "" }
    static func subrole(_ e: AXUIElement) -> String { str(e, kAXSubroleAttribute) ?? "" }
    static func classes(_ e: AXUIElement) -> String { str(e, "AXDOMClassList") ?? "" }

    static func find(_ e: AXUIElement, depth: Int = 0, _ match: (AXUIElement) -> Bool) -> [AXUIElement] {
        if match(e) { return [e] }
        guard depth < 60 else { return [] }
        return children(e).flatMap { find($0, depth: depth + 1, match) }
    }

    // MARK: Find Chat Page

    /// Enable Electron's accessibility tree, wait for the web area, and return titled Claude web areas.
    static func webAreas() -> (areas: [AXUIElement], error: String?) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).first else {
            return ([], "Claude Desktop is not running.")
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Electron only builds web accessibility trees after AXManualAccessibility is enabled.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var windows: [AXUIElement] = []
        if let w = attr(root, kAXFocusedWindowAttribute) { windows.append(w as! AXUIElement) }
        windows += (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        guard !windows.isEmpty else { return ([], "No Claude window found (is it minimized?).") }
        let deadline = Date().addingTimeInterval(6)
        while true {
            let areas = windows.flatMap { find($0) { role($0) == "AXWebArea" && str($0, kAXTitleAttribute) != nil } }
            if !areas.isEmpty || Date() > deadline { return (areas, nil) }
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    static func isChatTitle(_ t: String) -> Bool { t.hasSuffix(" - Claude") || t == "Claude" }

    // MARK: Read Last N Turns (n = 0 reads all loaded turns)

    static func read(_ n: Int) -> Result {
        let (areas, err) = webAreas()
        if let err = err { return Result(title: "", turns: [], error: err) }
        guard let page = areas.first(where: { isChatTitle(str($0, kAXTitleAttribute) ?? "") }) else {
            let open = areas.compactMap { str($0, kAXTitleAttribute) }.first ?? ""
            return Result(title: "", turns: [], error: open.hasSuffix("Claude Code")
                ? "Claude is currently showing Code. Switch to Chat and open a conversation."
                : "Could not read a Claude chat page. Open a conversation and wait for it to load.")
        }
        var title = str(page, kAXTitleAttribute) ?? ""
        if title.hasSuffix(" - Claude") { title = String(title.dropLast(" - Claude".count)) }
        if title.isEmpty || title == "Claude" { title = "Claude Chat" }

        let articles = find(page) { subrole($0) == "AXDocumentArticle" }
        guard !articles.isEmpty else {
            return Result(title: title, turns: [], error: "No conversation messages on this page. Open a chat first.")
        }
        // Check whether earlier messages above the viewport have not loaded yet
        var firstIndex = 1
        if let d = str(articles[0], kAXDescriptionAttribute),
           let m = d.range(of: #"\b(\d+)\s+of\b"#, options: .regularExpression) {
            firstIndex = Int(d[m].filter(\.isNumber)) ?? 1
        }

        var turns: [Turn] = []
        for a in articles {
            let heading = children(a).first { role($0) == "AXHeading" }.flatMap { str($0, kAXTitleAttribute) } ?? ""
            if heading.hasPrefix("You said") {
                turns.append(Turn(user: render(a, isUser: true), replies: []))
            } else if !turns.isEmpty {
                let r = render(a, isUser: false)
                if !r.isEmpty { turns[turns.count - 1].replies.append(r) }
            }
        }
        // When Claude is still replying, a Stop button is present near the input
        let generating = !find(page) { role($0) == "AXButton" && (str($0, kAXDescriptionAttribute) ?? "").lowercased().contains("stop") }.isEmpty
        if let last = turns.last, last.replies.isEmpty || generating { turns.removeLast() }
        if turns.isEmpty {
            return Result(title: title, turns: [], error: generating ? "Claude is still replying. Wait until it finishes." : "This chat has no complete turns yet.")
        }
        if n > 0 && turns.count < n && firstIndex > 1 {
            return Result(title: title, turns: [], error: "Claude only loaded the last \(turns.count) turns. Scroll up in Claude to load earlier messages.")
        }
        return Result(title: title, turns: n == 0 ? turns : Array(turns.suffix(n)), error: nil, partial: n == 0 && firstIndex > 1)
    }

    // MARK: Convert a message to Markdown

    static let inlineSubroles: Set<String> = ["AXStrongStyleGroup", "AXEmphasisStyleGroup", "AXCodeStyleGroup",
                                              "AXDeleteStyleGroup", "AXSubscriptStyleGroup", "AXSuperscriptStyleGroup"]

    static func skipped(_ e: AXUIElement, isUser: Bool) -> Bool {
        let r = role(e), sr = subrole(e), c = classes(e)
        if c.split(separator: " ").contains("sr-only") { return true }
        if sr == "AXApplicationStatus" || sr == "AXTimeGroup" || r == "AXToolbar" { return true }
        if r == "AXButton" || r == "AXPopUpButton" || r == "AXCheckBox" { return true }   // Attachments handled separately
        if r == "AXStaticText" && str(e, kAXValueAttribute) == "Message collapsed" { return true }
        return false
    }

    static func isInline(_ e: AXUIElement) -> Bool {
        let r = role(e)
        return r == "AXStaticText" || r == "AXLink" || r == "AXImage" || inlineSubroles.contains(subrole(e))
    }

    static func render(_ article: AXUIElement, isUser: Bool) -> String {
        var parts: [String] = []
        if isUser {
            // Uploaded attachments appear as rounded-card buttons
            for b in find(article, { role($0) == "AXButton" && classes($0).contains("rounded-card") }) {
                guard let t = str(b, kAXTitleAttribute) ?? str(b, kAXDescriptionAttribute) else { continue }
                parts.append(t.lowercased().contains("image") ? "[Image]" : "[Attachment: \(t)]")
            }
        }
        let root = isUser ? article : (find(article) { classes($0).contains("font-claude-response") }.first ?? article)
        parts += blocks(root, isUser: isUser, depth: 0)
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Block elements: paragraphs, lists, headings, tables, and code blocks
    static func blocks(_ e: AXUIElement, isUser: Bool, depth: Int) -> [String] {
        if skipped(e, isUser: isUser) || depth > 60 { return [] }
        let r = role(e), c = classes(e)
        switch r {
        case "AXHeading":
            let level = (attr(e, kAXValueAttribute) as? NSNumber)?.intValue ?? 3
            let t = inline(children(e), preWrap: false)
            // Export header already uses #..###, so shift reply headings down by 3 levels
            return t.isEmpty ? [] : [String(repeating: "#", count: min(max(level, 1) + 3, 6)) + " " + t]
        case "AXList":
            return [list(e, isUser: isUser, indent: "")]
        case "AXTable":
            return [table(e)]
        default: break
        }
        if let code = codeBlock(e) { return [code] }
        let kids = children(e).filter { !skipped($0, isUser: isUser) }
        if kids.isEmpty { return isInline(e) ? [inline([e], preWrap: false)] : [] }
        let preWrap = c.contains("whitespace-pre-wrap")
        // Group consecutive inline children into one paragraph; recurse into blocks
        var out: [String] = []
        var run: [AXUIElement] = []
        func flush() {
            let t = inline(run, preWrap: preWrap).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            run = []
        }
        for k in kids {
            if isInline(k) { run.append(k) } else { flush(); out += blocks(k, isUser: isUser, depth: depth + 1) }
        }
        flush()
        return out
    }

    /// Inline elements: text, bold, italic, inline code, links
    static func inline(_ els: [AXUIElement], preWrap: Bool) -> String {
        var s = ""
        var prevText = false
        for e in els {
            let r = role(e), sr = subrole(e)
            if r == "AXStaticText" {
                // User messages use one AXStaticText per line; separate adjacent lines with newline
                if preWrap && prevText { s += "\n" }
                s += str(e, kAXValueAttribute) ?? ""
                prevText = true
                continue
            }
            prevText = false
            let inner = inline(children(e), preWrap: false)
            switch (r, sr) {
            case ("AXLink", _):
                let url = (attr(e, kAXURLAttribute) as? URL)?.absoluteString
                if let url = url, !inner.isEmpty, inner != url { s += "[\(inner)](\(url))" } else { s += inner.isEmpty ? (url ?? "") : inner }
            case (_, "AXStrongStyleGroup"): s += inner.isEmpty ? "" : "**\(inner)**"
            case (_, "AXEmphasisStyleGroup"): s += inner.isEmpty ? "" : "*\(inner)*"
            case (_, "AXDeleteStyleGroup"): s += inner.isEmpty ? "" : "~~\(inner)~~"
            case (_, "AXCodeStyleGroup"): s += inner.isEmpty ? "" : "`\(inner)`"
            case ("AXImage", _): s += "[Image]"
            case ("AXListMarker", _): break
            default: s += inner
            }
        }
        return s
    }

    static func list(_ e: AXUIElement, isUser: Bool, indent: String) -> String {
        var lines: [String] = []
        for item in children(e) where !skipped(item, isUser: isUser) {
            let kids = children(item)
            let marker = kids.first { role($0) == "AXListMarker" }.flatMap { str($0, kAXValueAttribute) }?
                .trimmingCharacters(in: .whitespaces) ?? "•"
            let bullet = marker.first?.isNumber == true ? marker : "-"
            var text: [AXUIElement] = []
            var nested: [String] = []
            for k in kids where role(k) != "AXListMarker" && !skipped(k, isUser: isUser) {
                if role(k) == "AXList" { nested.append(list(k, isUser: isUser, indent: indent + "  ")) }
                else if isInline(k) { text.append(k) }
                else { nested.append(blocks(k, isUser: isUser, depth: 0).map { indent + "  " + $0 }.joined(separator: "\n")) }
            }
            lines.append(indent + bullet + " " + inline(text, preWrap: false).trimmingCharacters(in: .whitespacesAndNewlines))
            lines += nested.filter { !$0.isEmpty }
        }
        return lines.joined(separator: "\n")
    }

    static func table(_ e: AXUIElement) -> String {
        let rows = find(e) { role($0) == "AXRow" }
        var lines: [String] = []
        for (i, row) in rows.enumerated() {
            let cells = children(row).map {
                inline(children($0), preWrap: false).replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            lines.append("| " + cells.joined(separator: " | ") + " |")
            if i == 0 { lines.append("|" + String(repeating: " --- |", count: max(cells.count, 1))) }
        }
        return lines.joined(separator: "\n")
    }

    /// Code blocks: .code-block__code inside .group/copy, emitted verbatim in fenced blocks.
    /// Language name may live in code's class (language-xx) or a short label above the frame.
    static func codeBlock(_ e: AXUIElement) -> String? {
        let c = classes(e)
        let code: AXUIElement
        var lang = ""
        if c.contains("code-block__code") {
            code = e
        } else if c.contains("group/copy"), let inner = find(e, { classes($0).contains("code-block__code") }).first {
            code = inner
            let label = find(e) { role($0) == "AXStaticText" && !isDescendant($0, of: inner) }
                .compactMap { str($0, kAXValueAttribute) }.first { $0.count < 20 && !$0.contains(" ") }
            lang = label?.lowercased() ?? ""
        } else { return nil }
        if let l = find(code, { classes($0).contains("language-") }).first.flatMap({ classes($0).split(separator: " ")
            .first { $0.hasPrefix("language-") } }) { lang = String(l.dropFirst("language-".count)) }
        let text = find(code) { role($0) == "AXStaticText" }.compactMap { str($0, kAXValueAttribute) }.joined()
        return "```" + lang + "\n" + text.trimmingCharacters(in: .newlines) + "\n```"
    }

    static func isDescendant(_ e: AXUIElement, of root: AXUIElement) -> Bool {
        var cur: AXUIElement? = e
        for _ in 0..<80 {
            guard let x = cur else { return false }
            if CFEqual(x, root) { return true }
            cur = attr(x, kAXParentAttribute).map { $0 as! AXUIElement }
        }
        return false
    }

    // MARK: Debug: dump accessibility tree (Option-click a tile)

    static func dumpWindow(to dir: URL) -> (path: String?, message: String) {
        let (areas, err) = webAreas()
        if let err = err { return (nil, err) }
        guard let page = areas.first(where: { isChatTitle(str($0, kAXTitleAttribute) ?? "") }) ?? areas.first else {
            return (nil, "Could not read Claude window.")
        }
        var lines: [String] = []
        var count = 0
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard count < 30000, depth < 80 else { return }
            count += 1
            var parts = [role(e).isEmpty ? "?" : role(e)]
            if let s = str(e, kAXSubroleAttribute) { parts.append("<\(s)>") }
            if let s = str(e, "AXDOMClassList") { parts.append(".\(s.prefix(160))") }
            if let s = str(e, "AXDOMIdentifier") { parts.append("#\(s)") }
            if let s = str(e, kAXTitleAttribute) { parts.append("title=\(s.prefix(200).debugDescription)") }
            if let s = str(e, kAXDescriptionAttribute) { parts.append("desc=\(s.prefix(200).debugDescription)") }
            if let s = str(e, kAXValueAttribute) { parts.append("value=\(s.prefix(300).debugDescription)") }
            lines.append(String(repeating: " ", count: depth) + parts.joined(separator: " "))
            for c in children(e) { walk(c, depth + 1) }
        }
        walk(page, 0)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "MM.dd_HH.mm.ss"
        let url = dir.appendingPathComponent("window-tree-\(f.string(from: Date())).txt")
        do { try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) } catch {
            return (nil, "Failed to save: \(error.localizedDescription)")
        }
        return (url.path, "Captured \(count) elements")
    }

    static func markdown(_ r: Result) -> String {
        var lines = ["# \(r.title)", ""]
        for (i, t) in r.turns.enumerated() {
            lines += ["## Turn \(i + 1)", "", "### User", "", t.user.isEmpty ? "(No text)" : t.user, "", "### Claude", "",
                      t.replies.isEmpty ? "(No text reply)" : t.replies.joined(separator: "\n\n"), ""]
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}
