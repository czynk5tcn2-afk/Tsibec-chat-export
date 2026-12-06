// Claude Export: export the last N turns of a Claude conversation to Markdown.
// Code mode: calls Resources/claude_export_core.py to read ~/.claude/projects transcripts.
// Chat mode: Sources/ChatReader.swift reads Claude Desktop via macOS Accessibility.
import AppKit

let defaults = UserDefaults.standard
let folderKey = "exportFolder"
let clipboardKey = "copyToClipboard"
let sourceKey = "source"                       // "code" / "chat"

func defaultFolder() -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Claude-Exports")
}

func currentFolder() -> URL {
    if let p = defaults.string(forKey: folderKey), !p.isEmpty { return URL(fileURLWithPath: p) }
    return defaultFolder()
}

func copyToClipboard() -> Bool { defaults.object(forKey: clipboardKey) as? Bool ?? true }

func roundsName(_ n: Int) -> String { n == 1 ? "1 turn" : "\(n) turns" }
/// 0 means "All": the entire conversation (or all loaded turns in Chat).
func exportName(_ n: Int) -> String { n == 0 ? "all turns" : "last \(roundsName(n))" }

// MARK: - Palette & Typography (Claude paper & terracotta)

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
}

enum Palette {
    static let paper     = dynamic(rgb(0xF4F1EA), rgb(0x262624))   // Window background
    static let sheet     = dynamic(rgb(0xFCFBF8), rgb(0x30302E))   // Tiles
    static let sheetHover = dynamic(rgb(0xFFFFFF), rgb(0x3A3936))
    static let hairline  = dynamic(rgb(0xE2DDD1), rgb(0x45433F))
    static let ink       = dynamic(rgb(0x262522), rgb(0xF2EFE8))
    static let muted     = dynamic(rgb(0x7A756B), rgb(0x9D978C))
    static let accent    = dynamic(rgb(0xC66242), rgb(0xD97757))   // Terracotta
    static let onAccent  = dynamic(rgb(0xFFFFFF), rgb(0x1F1E1C))
    static let error     = dynamic(rgb(0xB0322A), rgb(0xF08A7A))
}

/// System serif (New York) for numbers and headings
func serif(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    guard let d = f.fontDescriptor.withDesign(.serif) else { return f }
    return NSFont(descriptor: d, size: size) ?? f
}

/// Editorial serif heading helper
func songti(_ size: CGFloat, bold: Bool = true) -> NSFont {
    serif(size, bold ? .semibold : .regular)
}

func label(_ s: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = font
    l.textColor = color
    return l
}

func pin(_ v: NSView, in parent: NSView) {
    v.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(v)
}

/// Opaque paper background
final class PaperView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Palette.paper.cgColor }
    }
}

// MARK: - Pressable tile base

class PressView: NSView {
    var onClick: (() -> Void)?
    var radius: CGFloat = 12
    var isEnabled = true { didSet { alphaValue = isEnabled ? 1 : 0.4; hovering = false; refresh() } }
    var hovering = false { didSet { refresh() } }
    var pressed = false { didSet { refresh() } }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() { needsDisplay = true; stateChanged() }
    func stateChanged() {}

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = radius
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = (pressed ? Palette.accent : hovering ? Palette.sheetHover : Palette.sheet).cgColor
            layer?.borderWidth = pressed ? 0 : 1
            layer?.borderColor = (hovering ? Palette.accent : Palette.hairline).cgColor
            drawExtras()
        }
    }
    func drawExtras() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with e: NSEvent) { if isEnabled { hovering = true } }
    override func mouseExited(with e: NSEvent) { hovering = false }
    override func mouseDown(with e: NSEvent) { if isEnabled { pressed = true } }
    override func mouseDragged(with e: NSEvent) {
        guard isEnabled else { return }
        pressed = bounds.contains(convert(e.locationInWindow, from: nil))
    }
    override func mouseUp(with e: NSEvent) {
        guard isEnabled, pressed else { return }
        pressed = false
        onClick?()
    }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func accessibilityPerformPress() -> Bool { if isEnabled { onClick?() }; return isEnabled }
}

/// Turn tile: large serif number + unit; rounds == 0 is "All".
final class RoundTile: PressView {
    let rounds: Int
    let number: NSTextField
    let unit = label("turns", songti(12, bold: false), Palette.muted)
    let spinner = NSProgressIndicator()

    init(rounds: Int) {
        self.rounds = rounds
        number = label(rounds == 0 ? "All" : "\(rounds)", serif(rounds == 0 ? 30 : 44, .regular), Palette.ink)
        super.init(frame: .zero)
        setAccessibilityLabel("Export \(exportName(rounds))")
        toolTip = "Export \(exportName(rounds)) (⌘\(rounds))"
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        [number, unit, spinner].forEach { pin($0, in: self) }
        NSLayoutConstraint.activate([
            number.centerXAnchor.constraint(equalTo: centerXAnchor),
            number.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8),
            unit.centerXAnchor.constraint(equalTo: centerXAnchor),
            rounds == 0 ? unit.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 27)
                        : unit.topAnchor.constraint(equalTo: number.bottomAnchor, constant: 0),
            spinner.centerXAnchor.constraint(equalTo: number.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: number.centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func stateChanged() {
        number.textColor = pressed ? Palette.onAccent : Palette.ink
        unit.textColor = pressed ? Palette.onAccent : Palette.muted
    }
    func setWorking(_ on: Bool) {
        number.alphaValue = on ? 0 : 1
        on ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
    }
}

/// Custom turn count tile: editable number + Export button
final class CustomTile: PressView {
    let field = NSTextField(string: "5")
    let exportButton = NSButton()
    let underline = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityLabel("Custom turn count")
        toolTip = "Enter 1-50, then click Export"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = serif(44, .regular)
        field.textColor = Palette.ink
        field.alignment = .center
        field.setAccessibilityLabel("Custom turn count (1-50)")
        underline.wantsLayer = true
        exportButton.isBordered = false
        exportButton.wantsLayer = true
        exportButton.layer?.cornerRadius = 9
        exportButton.attributedTitle = NSAttributedString(string: "Export", attributes: [
            .font: songti(11), .foregroundColor: Palette.onAccent])
        exportButton.setAccessibilityLabel("Export custom turns")
        [field, exportButton, underline].forEach { pin($0, in: self) }
        NSLayoutConstraint.activate([
            field.centerXAnchor.constraint(equalTo: centerXAnchor),
            field.widthAnchor.constraint(equalToConstant: 80),
            field.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8),
            underline.centerXAnchor.constraint(equalTo: centerXAnchor),
            underline.widthAnchor.constraint(equalToConstant: 22),
            underline.heightAnchor.constraint(equalToConstant: 1.5),
            underline.topAnchor.constraint(equalTo: field.bottomAnchor, constant: -3),
            exportButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            exportButton.topAnchor.constraint(equalTo: underline.bottomAnchor, constant: 5),
            exportButton.widthAnchor.constraint(equalToConstant: 46),
            exportButton.heightAnchor.constraint(equalToConstant: 18),
        ])
        onClick = { [weak self] in
            guard let self = self else { return }
            self.window?.makeFirstResponder(self.field)
            self.field.currentEditor()?.selectAll(nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func drawExtras() {
        underline.layer?.backgroundColor = Palette.accent.cgColor
        exportButton.layer?.backgroundColor = Palette.accent.cgColor
    }
    override func mouseDown(with e: NSEvent) { if isEnabled { hovering = true; onClick?() } }
    override func mouseUp(with e: NSEvent) {}
}

/// Code / Chat switch with terracotta underline indicator
final class SourceSwitch: NSView {
    var onChange: ((String) -> Void)?
    private let names = ["code": "Code", "chat": "Chat"]
    private var buttons: [String: NSButton] = [:]
    private var bars: [String: NSView] = [:]
    var selected = "code" { didSet { apply() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let row = NSStackView()
        row.spacing = 18
        for key in ["code", "chat"] {
            let b = NSButton(title: names[key]!, target: self, action: #selector(tapped(_:)))
            b.isBordered = false
            b.identifier = NSUserInterfaceItemIdentifier(key)
            b.toolTip = key == "code" ? "Export Claude Code transcripts (~/.claude/projects)" : "Export active Claude Desktop chat window"
            let bar = NSView()
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 1
            let col = NSStackView(views: [b, bar])
            col.orientation = .vertical
            col.spacing = 3
            bar.widthAnchor.constraint(equalToConstant: 16).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 2).isActive = true
            buttons[key] = b
            bars[key] = bar
            row.addArrangedSubview(col)
        }
        pin(row, in: self)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func tapped(_ b: NSButton) {
        guard let key = b.identifier?.rawValue, key != selected else { return }
        selected = key
        onChange?(key)
    }

    override func viewDidChangeEffectiveAppearance() { apply() }

    func apply() {
        for (key, b) in buttons {
            let on = key == selected
            b.attributedTitle = NSAttributedString(string: names[key]!, attributes: [
                .font: serif(15, on ? .semibold : .regular),
                .foregroundColor: on ? Palette.ink : Palette.muted])
            effectiveAppearance.performAsCurrentDrawingAppearance {
                bars[key]?.layer?.backgroundColor = (on ? Palette.accent : NSColor.clear).cgColor
            }
        }
    }
}

// MARK: - Settings popover

final class SettingsController: NSViewController {
    let folderLabel = label("", .systemFont(ofSize: 12), Palette.ink)
    let clipboardSwitch = NSSwitch()

    override func loadView() {
        let title = label("Settings", songti(14), Palette.ink)

        let folderCaption = label("Save to", .systemFont(ofSize: 11), Palette.muted)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let open = NSButton(image: NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: "Open folder")!,
                            target: self, action: #selector(openFolder))
        open.isBordered = false
        open.contentTintColor = Palette.muted
        open.toolTip = "Open in Finder"
        let change = NSButton(title: "Change…", target: self, action: #selector(chooseFolder))
        change.controlSize = .small
        change.bezelStyle = .rounded
        let folderRow = NSStackView(views: [folderLabel, open, NSView(), change])
        folderRow.spacing = 6

        clipboardSwitch.controlSize = .mini
        clipboardSwitch.state = copyToClipboard() ? .on : .off
        clipboardSwitch.target = self
        clipboardSwitch.action = #selector(clipboardToggled)
        let clipRow = NSStackView(views: [label("Copy Markdown to clipboard after export", .systemFont(ofSize: 12), Palette.ink), NSView(), clipboardSwitch])

        let note = NSTextField(wrappingLabelWithString: "Chat mode reads the Claude window via macOS Accessibility (read-only). Enable in System Settings -> Privacy & Security -> Accessibility.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = Palette.muted
        note.preferredMaxLayoutWidth = 268

        let stack = NSStackView(views: [title, folderCaption, folderRow, clipRow, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(14, after: title)
        stack.setCustomSpacing(16, after: folderRow)
        stack.setCustomSpacing(16, after: clipRow)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        for v in [folderRow, clipRow] { v.widthAnchor.constraint(equalToConstant: 268).isActive = true }
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: 300),
        ])
        view = root
        refreshFolder()
    }

    func refreshFolder() {
        folderLabel.stringValue = currentFolder().path.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        folderLabel.toolTip = currentFolder().path
    }

    @objc func clipboardToggled() { defaults.set(clipboardSwitch.state == .on, forKey: clipboardKey) }

    @objc func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.directoryURL = currentFolder()
        panel.begin { r in
            guard r == .OK, let url = panel.url else { return }
            defaults.set(url.path, forKey: folderKey)
            self.refreshFolder()
        }
    }

    @objc func openFolder() {
        let url = currentFolder()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
    func refreshFolderIfLoaded() { if isViewLoaded { refreshFolder() } }
}

// MARK: - Python core runner (Code mode)

func runCore(_ args: [String]) -> [String: Any] {
    guard let script = Bundle.main.path(forResource: "claude_export_core", ofType: "py") else {
        return ["ok": false, "message": "Missing export core script inside app bundle."]
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-I", script] + args + ["--json"]
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    do { try p.run() } catch {
        return ["ok": false, "message": "Failed to launch Python: \(error.localizedDescription)"]
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    _ = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    let line = text.split(separator: "\n").last.map(String.init) ?? ""
    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
        return ["ok": false, "message": p.terminationStatus == 0 ? "Export core returned no output."
                                                                  : "Export core failed (Python 3 / Xcode Command Line Tools may be required)."]
    }
    return obj
}

// MARK: - Main Window

final class Controller: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let window: NSWindow
    let source = SourceSwitch()
    let gear = NSButton()
    let popover = NSPopover()
    let settings = SettingsController()
    var tiles: [RoundTile] = []
    let customTile = CustomTile()
    let target = NSButton()           // Target conversation selector
    let statusIcon = NSImageView()
    let status = NSTextField(wrappingLabelWithString: "")
    let revealButton = NSButton()
    var lastPath: String?
    var busy = false
    var pickedSession: String?        // nil = follow most recently updated session
    var sessions: [[String: Any]] = []
    var pollTimer: Timer?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Claude Export"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        popover.contentViewController = settings
        popover.behavior = .transient
        source.selected = defaults.string(forKey: sourceKey) ?? "code"
        build()
        window.center()
        window.setFrameAutosaveName("main")
        sourceChanged()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshTarget() }
    }

    var isChat: Bool { source.selected == "chat" }

    func build() {
        let paper = PaperView()

        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        gear.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        gear.isBordered = false
        gear.contentTintColor = Palette.muted
        gear.toolTip = "Settings (⌘,)"
        gear.target = self
        gear.action = #selector(showSettings)

        let title = label("Export Recent Turns", songti(19), Palette.ink)
        source.onChange = { [weak self] key in
            defaults.set(key, forKey: sourceKey)
            self?.sourceChanged()
        }
        let header = NSStackView(views: [title, NSView(), source])
        header.alignment = .centerY

        target.isBordered = false
        target.alignment = .left
        target.lineBreakMode = .byTruncatingTail
        target.target = self
        target.action = #selector(targetTapped)
        target.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Turn tiles: All / 2 / 3 + Custom
        let row = NSStackView()
        row.spacing = 10
        for n in [0, 2, 3] {
            let t = RoundTile(rounds: n)
            t.onClick = { [weak self] in self?.startExport(n) }
            t.widthAnchor.constraint(equalToConstant: 84).isActive = true
            t.heightAnchor.constraint(equalToConstant: 100).isActive = true
            tiles.append(t)
            row.addArrangedSubview(t)
        }
        customTile.heightAnchor.constraint(equalToConstant: 100).isActive = true
        customTile.exportButton.target = self
        customTile.exportButton.action = #selector(customExport)
        customTile.field.delegate = self
        row.addArrangedSubview(customTile)

        statusIcon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)
        status.font = .systemFont(ofSize: 12)
        status.isSelectable = true
        status.preferredMaxLayoutWidth = 360
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        revealButton.isBordered = false
        revealButton.target = self
        revealButton.action = #selector(reveal)
        revealButton.isHidden = true
        let statusLine = NSStackView(views: [statusIcon, status, NSView(), revealButton])
        statusLine.alignment = .firstBaseline
        statusLine.spacing = 6

        let stack = NSStackView(views: [header, target, row, statusLine])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(16, after: target)
        stack.setCustomSpacing(16, after: row)
        for v in [header, target, row, statusLine] { v.widthAnchor.constraint(equalToConstant: 392).isActive = true }
        statusLine.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true

        pin(stack, in: paper)
        pin(gear, in: paper)
        NSLayoutConstraint.activate([
            gear.topAnchor.constraint(equalTo: paper.topAnchor, constant: 9),
            gear.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: paper.topAnchor, constant: 44),
            stack.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -12),
        ])
        window.contentView = paper
    }

    // MARK: Target conversation

    func setTarget(_ text: String, link: Bool) {
        var s = text
        if link { s += isChat ? "  ›" : "  ▾" }
        target.attributedTitle = NSAttributedString(string: s, attributes: [
            .font: songti(13, bold: false), .foregroundColor: Palette.muted])
        target.toolTip = link ? "Click to switch conversation" : nil
    }

    func refreshTarget() {
        guard !busy else { return }
        if isChat {
            let ok = ChatReader.trusted()
            setTarget(ok ? "Reading active Claude Desktop chat window" : "Accessibility permission required — click here", link: !ok)
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let r = runCore(["list"])
            DispatchQueue.main.async {
                guard !self.isChat else { return }
                self.sessions = r["sessions"] as? [[String: Any]] ?? []
                let s = self.sessions.first { $0["id"] as? String == self.pickedSession } ?? self.sessions.first
                if self.pickedSession != nil && s?["id"] as? String != self.pickedSession { self.pickedSession = nil }
                if let s = s {
                    let t = s["title"] as? String ?? "Untitled Session"
                    let n = s["turns"] as? Int ?? 0
                    self.setTarget("\"\(t)\" (\(n) turns)" + (self.pickedSession == nil ? " · Auto" : ""), link: true)
                } else {
                    self.setTarget("No Claude Code transcripts found", link: false)
                }
            }
        }
    }

    @objc func targetTapped() {
        if isChat {
            if !ChatReader.trusted(prompt: true) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                show("Enable \"Claude Export\" in Accessibility, then return here.", .hint)
            }
            return
        }
        let menu = NSMenu()
        let auto = NSMenuItem(title: "Auto: follow most recently updated session", action: #selector(pickSession(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = pickedSession == nil ? .on : .off
        menu.addItem(auto)
        menu.addItem(.separator())
        for s in sessions {
            let id = s["id"] as? String ?? ""
            let item = NSMenuItem(title: "\(s["title"] as? String ?? "Untitled")  \(s["updated"] as? String ?? "")",
                                  action: #selector(pickSession(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = self
            item.state = pickedSession == id ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: target.bounds.height + 4), in: target)
    }

    @objc func pickSession(_ item: NSMenuItem) {
        pickedSession = item.representedObject as? String
        refreshTarget()
    }

    func sourceChanged() {
        revealButton.isHidden = true
        refreshTarget()
        showHint()
    }

    // MARK: Status

    enum Tone { case hint, working, ok, error }

    func show(_ text: String, _ tone: Tone = .hint) {
        status.stringValue = text
        let (symbol, color): (String, NSColor) = {
            switch tone {
            case .hint: return ("text.bubble", Palette.muted)
            case .working: return ("arrow.down.circle", Palette.muted)
            case .ok: return ("checkmark.circle.fill", Palette.accent)
            case .error: return ("exclamationmark.triangle.fill", Palette.error)
            }
        }()
        statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        statusIcon.contentTintColor = color
        status.textColor = tone == .error ? Palette.error : (tone == .hint ? Palette.muted : Palette.ink)
    }

    func showHint() {
        show(isChat ? "Click a tile to export the active Claude Desktop chat."
                    : "Click a tile to export recent turns from the selected session.")
    }

    func setBusy(_ b: Bool, tile: Int? = nil) {
        busy = b
        for t in tiles {
            let working = b && t.rounds == tile
            t.isEnabled = !b
            t.setWorking(working)
            if working { t.alphaValue = 1 }
        }
        customTile.isEnabled = !b
        customTile.field.isEnabled = !b
        customTile.exportButton.isEnabled = !b
    }

    // MARK: Actions

    @objc func customExport() {
        let t = customTile.field.stringValue.trimmingCharacters(in: .whitespaces)
        guard let n = Int(t), (1...50).contains(n) else {
            show("Enter an integer between 1 and 50.", .error)
            return
        }
        startExport(n)
    }

    func controlTextDidEndEditing(_ obj: Notification) { customTile.hovering = false }

    @objc func exportShortcut(_ sender: NSMenuItem) { if !busy { startExport(sender.tag) } }

    @objc func showSettings() {
        if popover.isShown { popover.performClose(nil); return }
        settings.refreshFolderIfLoaded()
        popover.show(relativeTo: gear.bounds, of: gear, preferredEdge: .maxY)
    }

    @objc func reveal() {
        guard let p = lastPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    func setReveal(_ title: String) {
        revealButton.attributedTitle = NSAttributedString(string: title,
            attributes: [.foregroundColor: Palette.accent, .font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        revealButton.isHidden = false
    }

    // MARK: Export

    func startExport(_ n: Int) {
        guard !busy else { return }
        window.makeFirstResponder(nil)
        revealButton.isHidden = true
        if isChat { chatExport(n); return }
        setBusy(true, tile: n)
        show("Exporting \(exportName(n))…", .working)
        var args = [n == 0 ? "all" : String(n), "--folder", currentFolder().path]
        if let s = pickedSession { args += ["--session", s] }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore(args)
            DispatchQueue.main.async { self.finish(r) }
        }
    }

    func finish(_ r: [String: Any]) {
        setBusy(false)
        refreshTarget()
        guard r["ok"] as? Bool == true, let path = r["file"] as? String else {
            show(r["message"] as? String ?? "Export failed.", .error)
            return
        }
        lastPath = path
        var msg = r["message"] as? String ?? "Exported"
        if copyToClipboard(), let md = r["markdown"] as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(md, forType: .string)
            msg += " · copied to clipboard"
        }
        show(msg, .ok)
        status.toolTip = path
        setReveal("Reveal in Finder")
    }

    func chatExport(_ n: Int) {
        guard ChatReader.trusted() else {
            show("Accessibility permission required. Click the link above.", .error)
            return
        }
        // Option-click: dump accessibility tree for debugging
        let debug = NSEvent.modifierFlags.contains(.option)
        setBusy(true, tile: n)
        show(debug ? "Capturing window tree…" : "Reading Claude window…", .working)
        let folder = currentFolder()
        DispatchQueue.global(qos: .userInitiated).async {
            if debug {
                let r = ChatReader.dumpWindow(to: folder.appendingPathComponent("Debug"))
                DispatchQueue.main.async {
                    self.setBusy(false)
                    guard let p = r.path else { self.show(r.message, .error); return }
                    self.lastPath = p
                    self.show("\(r.message); tree saved.", .ok)
                    self.setReveal("Reveal in Finder")
                }
                return
            }
            let r = ChatReader.read(n)
            var out: [String: Any] = ["ok": false, "message": r.error ?? "Export failed."]
            if r.error == nil {
                let md = ChatReader.markdown(r)
                let f = DateFormatter()
                f.dateFormat = "MM.dd_HH.mm"
                let tag = n == 0 ? "All\(r.turns.count)" : "Last\(r.turns.count)"
                let url = folder.appendingPathComponent("\(f.string(from: Date()))_\(tag)_Claude.md")
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try md.write(to: url, atomically: true, encoding: .utf8)
                    let c = r.turns.count
                    let msg = n == 0 ? "Exported all \(c) turns" + (r.partial ? " (loaded in window; scroll up for more)" : "")
                                     : "Exported \(roundsName(c))" + (c < n ? " (chat has only \(c))" : "")
                    out = ["ok": true, "file": url.path, "markdown": md, "message": msg]
                } catch {
                    out["message"] = "Failed to save: \(error.localizedDescription)"
                }
            }
            DispatchQueue.main.async { self.finish(out) }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshTarget() }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

// MARK: - Launch

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller!
    func applicationDidFinishLaunching(_ n: Notification) {
        controller = Controller()
        buildMenu()
        controller.window.makeKeyAndOrderFront(nil)
        controller.window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        if defaults.bool(forKey: "showSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.controller.showSettings() }
        }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.window.makeKeyAndOrderFront(nil)
        return true
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        let prefs = NSMenuItem(title: "Settings…", action: #selector(Controller.showSettings), keyEquivalent: ",")
        prefs.target = controller
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Claude Export", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let exportItem = NSMenuItem()
        main.addItem(exportItem)
        let export = NSMenu(title: "Export")
        for n in [0, 1, 2, 3] {
            let item = NSMenuItem(title: "Export \(exportName(n))", action: #selector(Controller.exportShortcut(_:)), keyEquivalent: "\(n)")
            item.tag = n
            item.target = controller
            export.addItem(item)
        }
        exportItem.submenu = export
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
