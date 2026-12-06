// ChatGPT Export: native macOS wrapper for exporting the last N turns from ChatGPT Desktop.
// Core extraction logic lives in Resources/chatgpt_export_core.py.

import AppKit

let defaults = UserDefaults.standard
let folderKey = "exportFolder"
let clipboardKey = "copyToClipboard"
let chatGPTBundleID = "com.openai.codex"   // ChatGPT.app bundle identifier
let debugPort = 9230

func defaultFolder() -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/ChatGPT-Exports")
}

func currentFolder() -> URL {
    if let p = defaults.string(forKey: folderKey), !p.isEmpty { return URL(fileURLWithPath: p) }
    return defaultFolder()
}

func copyToClipboard() -> Bool { defaults.object(forKey: clipboardKey) as? Bool ?? true }

func roundsName(_ n: Int) -> String { n == 1 ? "1 turn" : "\(n) turns" }
/// 0 means "All": all loaded turns on the page.
func exportName(_ n: Int) -> String { n == 0 ? "all turns" : "last \(roundsName(n))" }

// MARK: - Palette & Typography

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
}

enum Palette {
    static let tile      = dynamic(rgb(0xFFFFFF, 0.62), rgb(0xFFFFFF, 0.06))   // Translucent tile over vibrancy
    static let tileHover = dynamic(rgb(0xFFFFFF, 0.88), rgb(0xFFFFFF, 0.10))
    static let ink       = dynamic(rgb(0x0F1A17), rgb(0xEEF4F1))
    static let muted     = dynamic(rgb(0x5F6E69), rgb(0x8F9C98))
    static let accent    = dynamic(rgb(0x0B6E53), rgb(0x4FD1A5))               // Deep emerald
    static let onAccent  = dynamic(rgb(0xFFFFFF), rgb(0x06140F))
    static let amber     = dynamic(rgb(0xB06A08), rgb(0xE9A846))
    static let error     = dynamic(rgb(0xB23A26), rgb(0xF2826B))
    static let idle      = dynamic(rgb(0x9AA6A2), rgb(0x5E6965))
}

func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    guard let d = f.fontDescriptor.withDesign(.rounded) else { return f }
    return NSFont(descriptor: d, size: size) ?? f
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

// MARK: - Pressable rounded views (turn tiles & status pill)

class PressView: NSView {
    var onClick: (() -> Void)?
    var radius: CGFloat = 18
    var ghost = false            // true: transparent until hovered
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
            let bg: NSColor = pressed ? Palette.accent : hovering ? Palette.tileHover : (ghost ? .clear : Palette.tile)
            layer?.backgroundColor = bg.cgColor
            layer?.borderWidth = hovering && !pressed && !ghost ? 1.5 : 0
            layer?.borderColor = Palette.accent.cgColor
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

/// Turn tile: large light rounded number + unit; rounds == 0 is "All".
final class RoundTile: PressView {
    let rounds: Int
    let number: NSTextField
    let unit = label("turns", .systemFont(ofSize: 12, weight: .medium), Palette.muted)
    let spinner = NSProgressIndicator()

    init(rounds: Int) {
        self.rounds = rounds
        number = rounds == 0 ? label("All", rounded(32, .light), Palette.ink)
                             : label("\(rounds)", rounded(48, .light), Palette.ink)
        super.init(frame: .zero)
        setAccessibilityLabel("Export \(exportName(rounds))")
        toolTip = rounds == 0 ? "Export all loaded turns (⌘0)" : "Export \(exportName(rounds)) (⌘\(rounds))"
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        [number, unit, spinner].forEach { pin($0, in: self) }
        NSLayoutConstraint.activate([
            number.centerXAnchor.constraint(equalTo: centerXAnchor),
            number.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -9),
            unit.centerXAnchor.constraint(equalTo: centerXAnchor),
            // Align "turns" baseline across All and numeric tiles.
            rounds == 0 ? unit.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 25)
                        : unit.topAnchor.constraint(equalTo: number.bottomAnchor, constant: -2),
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
        toolTip = "Enter 1-30, then click Export"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = rounded(48, .light)
        field.textColor = Palette.ink
        field.alignment = .center
        field.setAccessibilityLabel("Custom turn count (1-30)")
        underline.wantsLayer = true
        underline.layer?.cornerRadius = 1
        exportButton.isBordered = false
        exportButton.wantsLayer = true
        exportButton.layer?.cornerRadius = 9
        exportButton.attributedTitle = NSAttributedString(string: "Export", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: Palette.onAccent])
        exportButton.setAccessibilityLabel("Export custom turns")
        [field, exportButton, underline].forEach { pin($0, in: self) }
        NSLayoutConstraint.activate([
            field.centerXAnchor.constraint(equalTo: centerXAnchor),
            field.widthAnchor.constraint(equalToConstant: 76),
            field.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -9),
            underline.centerXAnchor.constraint(equalTo: centerXAnchor),
            underline.widthAnchor.constraint(equalToConstant: 26),
            underline.heightAnchor.constraint(equalToConstant: 2),
            underline.topAnchor.constraint(equalTo: field.bottomAnchor, constant: -4),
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
        underline.layer?.backgroundColor = Palette.accent.withAlphaComponent(0.55).cgColor
        exportButton.layer?.backgroundColor = Palette.accent.cgColor
    }
    override func mouseDown(with e: NSEvent) { if isEnabled { hovering = true; onClick?() } }
    override func mouseUp(with e: NSEvent) {}
}

/// Status pill in the title bar: shows ChatGPT mode and launches debug mode on click.
final class ModePill: PressView {
    enum Mode { case checking, off, normal, debug, working }
    let dot = NSView()
    let text = label("Checking…", .systemFont(ofSize: 12, weight: .medium), Palette.muted)
    var mode: Mode = .checking { didSet { apply() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        radius = 11
        ghost = true
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        let row = NSStackView(views: [dot, text])
        row.spacing = 6
        pin(row, in: self)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7), dot.heightAnchor.constraint(equalToConstant: 7),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 22),
        ])
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    func dotColor() -> NSColor {
        switch mode {
        case .debug: return Palette.accent
        case .normal: return Palette.amber
        default: return Palette.idle
        }
    }
    func apply() {
        switch mode {
        case .checking: text.stringValue = "Checking…"; toolTip = nil
        case .working:  text.stringValue = "Launching…"; toolTip = nil
        case .off:      text.stringValue = "Open ChatGPT in Debug"; toolTip = "ChatGPT is not running. Click to launch in debug mode."
        case .normal:   text.stringValue = "Open ChatGPT in Debug"; toolTip = "ChatGPT is in normal mode. Click to prompt for a clean restart into debug mode."
        case .debug:    text.stringValue = "Debug Mode Ready"; toolTip = "Ready to export. Click to switch to ChatGPT."
        }
        setAccessibilityLabel(text.stringValue)
        refresh()
    }
    override func drawExtras() {
        dot.layer?.backgroundColor = (pressed ? Palette.onAccent : dotColor()).cgColor
    }
    override func stateChanged() {
        text.textColor = pressed ? Palette.onAccent : (mode == .debug ? Palette.muted : Palette.ink)
    }
}

// MARK: - Settings popover

final class SettingsController: NSViewController {
    let folderLabel = label("", .systemFont(ofSize: 12), Palette.ink)
    let clipboardSwitch = NSSwitch()

    override func loadView() {
        let title = label("Settings", .systemFont(ofSize: 13, weight: .semibold), Palette.ink)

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

        let note = NSTextField(wrappingLabelWithString: "In debug mode, other local apps can read ChatGPT pages via 127.0.0.1:9230. Quit ChatGPT with ⌘Q when finished.")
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
}

// MARK: - Python core runner

struct CoreResult {
    var status: String
    var code: String?
    var message: String?
    var path: String?
    var choices: [[String: Any]]
    var rounds = 0
    var stopped = 0
}

func runCore(_ action: String, target: String? = nil) -> CoreResult {
    guard let script = Bundle.main.path(forResource: "chatgpt_export_core", ofType: "py") else {
        return CoreResult(status: "error", code: nil, message: "Missing export core script inside app bundle.", path: nil, choices: [])
    }
    var args = ["-I", script, action, "--json", "--folder", currentFolder().path]
    if let t = target { args += ["--target", t] }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = args
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    do { try p.run() } catch {
        return CoreResult(status: "error", code: nil, message: "Failed to launch Python: \(error.localizedDescription)", path: nil, choices: [])
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    _ = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    // Core emits one JSON line; parse the last non-empty line.
    let text = String(decoding: data, as: UTF8.self)
    let line = text.split(separator: "\n").last.map(String.init) ?? ""
    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
        return CoreResult(status: "error", code: nil,
                          message: p.terminationStatus == 0 ? "Export core returned no output." : "Export core failed (Python 3 / Xcode Command Line Tools may be required).",
                          path: nil, choices: [])
    }
    return CoreResult(status: obj["status"] as? String ?? "error",
                      code: obj["code"] as? String,
                      message: obj["message"] as? String,
                      path: obj["path"] as? String,
                      choices: obj["choices"] as? [[String: Any]] ?? [],
                      rounds: obj["rounds"] as? Int ?? 0,
                      stopped: obj["stopped"] as? Int ?? 0)
}

/// Quick probe of ChatGPT mode for the status pill (core verifies port ownership before export).
func probeMode(_ done: @escaping (ModePill.Mode) -> Void) {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: chatGPTBundleID).isEmpty else {
        done(.off); return
    }
    var req = URLRequest(url: URL(string: "http://127.0.0.1:\(debugPort)/json/version")!)
    req.timeoutInterval = 1
    URLSession.shared.dataTask(with: req) { _, resp, _ in
        let ok = (resp as? HTTPURLResponse)?.statusCode == 200
        DispatchQueue.main.async { done(ok ? .debug : .normal) }
    }.resume()
}

// MARK: - Main Window

final class Controller: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let window: NSWindow
    let pill = ModePill()
    let gear = NSButton()
    let popover = NSPopover()
    let settings = SettingsController()
    var tiles: [RoundTile] = []
    let customTile = CustomTile()
    let statusIcon = NSImageView()
    let status = NSTextField(wrappingLabelWithString: "")
    let revealButton = NSButton()
    var lastPath: String?
    var busy = false
    var pollTimer: Timer?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 260),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "ChatGPT Export"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.delegate = self
        window.isReleasedWhenClosed = false
        popover.contentViewController = settings
        popover.behavior = .transient
        build()
        window.center()
        window.setFrameAutosaveName("main")
        refreshMode()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.refreshMode() }
    }

    func build() {
        // Vibrancy background
        let glass = NSVisualEffectView()
        glass.material = .sidebar
        glass.blendingMode = .behindWindow
        glass.state = .followsWindowActiveState

        // Title bar controls: status pill + settings gear
        pill.onClick = { [weak self] in self?.pillTapped() }
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        gear.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        gear.isBordered = false
        gear.contentTintColor = Palette.muted
        gear.toolTip = "Settings (⌘,)"
        gear.target = self
        gear.action = #selector(showSettings)
        let topBar = NSStackView(views: [pill, gear])
        topBar.spacing = 4

        let title = label("Export Recent Turns", .systemFont(ofSize: 15, weight: .semibold), Palette.ink)

        // Turn tiles: All / 2 / 3 + Custom
        let row = NSStackView()
        row.spacing = 10
        for n in [0, 2, 3] {
            let t = RoundTile(rounds: n)
            t.onClick = { [weak self] in self?.startExport(n) }
            t.widthAnchor.constraint(equalToConstant: 86).isActive = true
            t.heightAnchor.constraint(equalToConstant: 108).isActive = true
            tiles.append(t)
            row.addArrangedSubview(t)
        }
        customTile.heightAnchor.constraint(equalToConstant: 108).isActive = true
        customTile.exportButton.target = self
        customTile.exportButton.action = #selector(customExport)
        customTile.field.delegate = self
        row.addArrangedSubview(customTile)

        // Result status line
        statusIcon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        statusIcon.setContentHuggingPriority(.required, for: .horizontal)
        status.font = .systemFont(ofSize: 12)
        status.isSelectable = true
        status.preferredMaxLayoutWidth = 300
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        revealButton.isBordered = false
        revealButton.attributedTitle = NSAttributedString(string: "Reveal in Finder",
            attributes: [.foregroundColor: Palette.accent, .font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        revealButton.target = self
        revealButton.action = #selector(reveal)
        revealButton.isHidden = true
        let statusLine = NSStackView(views: [statusIcon, status, NSView(), revealButton])
        statusLine.alignment = .firstBaseline
        statusLine.spacing = 6
        showHint()

        let stack = NSStackView(views: [title, row, statusLine])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(16, after: row)
        for v in [row, statusLine] { v.widthAnchor.constraint(equalToConstant: 392).isActive = true }
        statusLine.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true

        pin(stack, in: glass)
        pin(topBar, in: glass)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: glass.topAnchor, constant: 7),
            topBar.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: glass.topAnchor, constant: 46),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -16),
        ])
        window.contentView = glass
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

    func showHint() { show("Open a conversation in ChatGPT, then click a tile.") }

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
        pill.isEnabled = !b
    }

    func refreshMode() {
        guard !busy else { return }
        probeMode { [weak self] m in
            guard let self = self, !self.busy else { return }
            if self.pill.mode != m { self.pill.mode = m }
        }
    }

    // MARK: Actions

    @objc func customExport() {
        let t = customTile.field.stringValue.trimmingCharacters(in: .whitespaces)
        guard let n = Int(t), (1...30).contains(n) else {
            show("Enter an integer between 1 and 30.", .error)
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

    func activateChatGPT() {
        NSRunningApplication.runningApplications(withBundleIdentifier: chatGPTBundleID).first?.activate()
    }

    // MARK: Open in Debug Mode

    func pillTapped() {
        guard !busy else { return }
        if pill.mode == .debug { activateChatGPT(); return }
        openDebug()
    }

    func openDebug() {
        setBusy(true)
        pill.mode = .working
        revealButton.isHidden = true
        show("Opening ChatGPT in debug mode…", .working)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore("open")
            DispatchQueue.main.async {
                self.setBusy(false)
                if r.status == "connected" {
                    self.pill.mode = .debug
                    self.show("ChatGPT is ready in debug mode. Open a chat and click a tile.", .ok)
                    self.activateChatGPT()
                } else if r.code == "restart_required" {
                    self.pill.mode = .normal
                    self.askRestart { self.openDebug() }
                } else {
                    self.refreshMode()
                    self.show(r.message ?? "Could not launch ChatGPT.", .error)
                }
            }
        }
    }

    // MARK: Export Flow

    func startExport(_ n: Int, target: String? = nil) {
        guard !busy else { return }
        window.makeFirstResponder(nil)
        setBusy(true, tile: n)
        revealButton.isHidden = true
        show("Exporting \(exportName(n)); scrolling to latest…", .working)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore(n == 0 ? "all" : String(n), target: target)
            DispatchQueue.main.async { self.finish(r, rounds: n) }
        }
    }

    func finish(_ r: CoreResult, rounds n: Int) {
        setBusy(false)
        refreshMode()
        if r.status == "ok", let path = r.path {
            lastPath = path
            var msg = n == 0 ? "Saved all \(r.rounds) loaded turns" : "Saved \(roundsName(n))"
            if r.stopped > 0 { msg += " (\(r.stopped) stopped)" }
            if copyToClipboard(), let text = try? String(contentsOfFile: path, encoding: .utf8) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                msg += " · copied to clipboard"
            }
            show(msg, .ok)
            status.toolTip = path
            revealButton.isHidden = false
            return
        }
        switch r.code {
        case "restart_required": askRestart { self.startExport(n) }
        case "choose_window": askWindow(n, choices: r.choices)
        default: show(r.message ?? "Export failed.", .error)
        }
    }

    func askRestart(then next: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = "Restart ChatGPT in Debug Mode?"
        a.informativeText = "ChatGPT is running in normal mode and cannot be read.\n\nMake sure you have no unsent drafts, then click Clean Restart (quits via ⌘Q and relaunches with debug mode enabled)."
        a.addButton(withTitle: "Clean Restart")
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { resp in
            guard resp == .alertFirstButtonReturn else {
                self.show("Cancelled; ChatGPT was not restarted.")
                return
            }
            self.restartChatGPT(then: next)
        }
    }

    // Clean quit (same as ⌘Q), never force-kill.
    func restartChatGPT(then next: @escaping () -> Void) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: chatGPTBundleID)
        apps.forEach { $0.terminate() }
        setBusy(true)
        pill.mode = .working
        show("Waiting for ChatGPT to quit…", .working)
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline && apps.contains(where: { !$0.isTerminated }) {
                Thread.sleep(forTimeInterval: 0.3)
            }
            let quit = apps.allSatisfy { $0.isTerminated }
            DispatchQueue.main.async {
                self.setBusy(false)
                if quit {
                    self.show("ChatGPT quit; launching in debug mode…", .working)
                    next()
                } else {
                    self.refreshMode()
                    self.show("ChatGPT did not quit (a confirmation prompt may be open). Handle it and retry.", .error)
                }
            }
        }
    }

    func askWindow(_ n: Int, choices: [[String: Any]]) {
        guard !choices.isEmpty else { show("Multiple chat windows found, but none could be listed.", .error); return }
        let a = NSAlert()
        a.messageText = "Which chat window?"
        a.informativeText = "Multiple ChatGPT windows are open."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for c in choices {
            let t = (c["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "ChatGPT Chat"
            popup.addItem(withTitle: "\(t) (\(c["loaded_rounds"] as? Int ?? 0) loaded turns)")
        }
        a.accessoryView = popup
        a.addButton(withTitle: "Export")
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { resp in
            guard resp == .alertFirstButtonReturn,
                  let id = choices[popup.indexOfSelectedItem]["id"] as? String else {
                self.show("Cancelled.")
                return
            }
            self.startExport(n, target: id)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshMode() }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

extension SettingsController {
    func refreshFolderIfLoaded() { if isViewLoaded { refreshFolder() } }
}

// MARK: - Launch

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller!
    func applicationDidFinishLaunching(_ n: Notification) {
        controller = Controller()
        buildMenu()
        controller.window.makeKeyAndOrderFront(nil)
        controller.window.makeFirstResponder(nil)   // Avoid auto-selecting custom field on open
        NSApp.activate(ignoringOtherApps: true)
        // Launch with --args -showSettings YES to open settings immediately for inspection.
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
        appMenu.addItem(withTitle: "Quit ChatGPT Export", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
