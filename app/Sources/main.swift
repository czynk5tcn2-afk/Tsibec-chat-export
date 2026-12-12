// Chat Export: one window that saves the last N turns of a Claude, ChatGPT or Antigravity
// conversation as Markdown. All visible text lives in Sources/Strings.swift.
//   Claude Code  -> Resources/claude_export_core.py reads ~/.claude/projects transcripts
//   Claude Chat  -> Sources/ChatReader.swift reads the Claude Desktop window (Accessibility)
//   ChatGPT      -> Resources/chatgpt_export_core.py reads ChatGPT Desktop over its local debug port
//   Antigravity  -> Resources/antigravity_export_core.py reads ~/.gemini/antigravity* (app, IDE, agy CLI)
import AppKit

let defaults = UserDefaults.standard
let folderKey = "exportFolder"
let clipboardKey = "copyToClipboard"
let sourceKey = "source"            // claude / chatgpt / antigravity
let claudeModeKey = "claudeMode"    // code / chat
let chatGPTBundleID = "com.openai.codex"   // ChatGPT.app bundle identifier
let debugPort = 9230

enum Source: String, CaseIterable {
    case claude, chatgpt, antigravity
    var title: String { L.sourceTitle(self) }
    var maxCustom: Int { self == .chatgpt ? 30 : 50 }
}

func defaultFolder() -> URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(L.defaultFolder)
}

func currentFolder() -> URL {
    if let p = defaults.string(forKey: folderKey), !p.isEmpty { return URL(fileURLWithPath: p) }
    return defaultFolder()
}

func copyToClipboard() -> Bool { defaults.object(forKey: clipboardKey) as? Bool ?? true }

// MARK: - Palette & Typography

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
}

/// The accent follows the selected source, so it is obvious at a glance whose chat you are exporting.
var currentSource: Source = .claude

enum Palette {
    static let paper      = dynamic(rgb(0xF4F1EA), rgb(0x262624))
    static let sheet      = dynamic(rgb(0xFCFBF8), rgb(0x30302E))
    static let sheetHover = dynamic(rgb(0xFFFFFF), rgb(0x3A3936))
    static let hairline   = dynamic(rgb(0xE2DDD1), rgb(0x45433F))
    static let ink        = dynamic(rgb(0x262522), rgb(0xF2EFE8))
    static let muted      = dynamic(rgb(0x7A756B), rgb(0x9D978C))
    static let onAccent   = dynamic(rgb(0xFFFFFF), rgb(0x1F1E1C))
    static let error      = dynamic(rgb(0xB0322A), rgb(0xF08A7A))
    static let amber      = dynamic(rgb(0xC98A12), rgb(0xF0B847))
    static let idle       = dynamic(rgb(0xB9B3A6), rgb(0x6B665E))
    static let terracotta = dynamic(rgb(0xC66242), rgb(0xD97757))   // Claude
    static let emerald    = dynamic(rgb(0x0B6E53), rgb(0x4FD1A5))   // ChatGPT
    static let azure      = dynamic(rgb(0x2F62D9), rgb(0x7FA6FF))   // Antigravity
    static func accent(_ s: Source) -> NSColor {
        switch s {
        case .claude: return terracotta
        case .chatgpt: return emerald
        case .antigravity: return azure
        }
    }
    static var accent: NSColor { accent(currentSource) }
}

/// System serif (New York) for numbers and headings
func serif(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    guard let d = f.fontDescriptor.withDesign(.serif) else { return f }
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

final class PaperView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Palette.paper.cgColor }
    }
}

// MARK: - Pressable tiles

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
    let unit = label(L.turnsUnit, serif(12, .regular), Palette.muted)
    let spinner = NSProgressIndicator()

    init(rounds: Int) {
        self.rounds = rounds
        number = label(rounds == 0 ? L.all : "\(rounds)", serif(rounds == 0 ? 30 : 44, .regular), Palette.ink)
        super.init(frame: .zero)
        setAccessibilityLabel(L.exportAction(rounds))
        toolTip = L.tileTip(rounds)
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
        setAccessibilityLabel(L.customA11y)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = serif(44, .regular)
        field.textColor = Palette.ink
        field.alignment = .center
        underline.wantsLayer = true
        exportButton.isBordered = false
        exportButton.wantsLayer = true
        exportButton.layer?.cornerRadius = 9
        exportButton.setAccessibilityLabel(L.customExportA11y)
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
        setLimit(50)
    }
    required init?(coder: NSCoder) { fatalError() }

    func setLimit(_ max: Int) {
        toolTip = L.customTip(max)
        field.setAccessibilityLabel(L.customFieldA11y(max))
        exportButton.attributedTitle = NSAttributedString(string: L.exportButton, attributes: [
            .font: serif(11, .semibold), .foregroundColor: Palette.onAccent])
    }

    override func drawExtras() {
        underline.layer?.backgroundColor = Palette.accent.cgColor
        exportButton.layer?.backgroundColor = Palette.accent.cgColor
    }
    override func mouseDown(with e: NSEvent) { if isEnabled { hovering = true; onClick?() } }
    override func mouseUp(with e: NSEvent) {}
}

/// Text tabs with an accent underline under the selected one.
final class TabSwitch: NSView {
    var onChange: ((String) -> Void)?
    private let items: [(key: String, title: String, tip: String)]
    private let size: CGFloat
    private var buttons: [String: NSButton] = [:]
    private var bars: [String: NSView] = [:]
    var selected: String { didSet { apply() } }

    init(_ items: [(key: String, title: String, tip: String)], size: CGFloat, spacing: CGFloat) {
        self.items = items
        self.size = size
        selected = items[0].key
        super.init(frame: .zero)
        let row = NSStackView()
        row.spacing = spacing
        row.alignment = .top
        for item in items {
            let b = NSButton(title: item.title, target: self, action: #selector(tapped(_:)))
            b.isBordered = false
            b.identifier = NSUserInterfaceItemIdentifier(item.key)
            b.toolTip = item.tip
            let bar = NSView()
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 1
            let col = NSStackView(views: [b, bar])
            col.orientation = .vertical
            col.spacing = 3
            bar.widthAnchor.constraint(equalToConstant: 16).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 2).isActive = true
            buttons[item.key] = b
            bars[item.key] = bar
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
        for item in items {
            let on = item.key == selected
            buttons[item.key]?.attributedTitle = NSAttributedString(string: item.title, attributes: [
                .font: serif(size, on ? .semibold : .regular),
                .foregroundColor: on ? Palette.ink : Palette.muted])
            effectiveAppearance.performAsCurrentDrawingAppearance {
                bars[item.key]?.layer?.backgroundColor = (on ? Palette.accent : NSColor.clear).cgColor
            }
        }
    }
}

// MARK: - Settings popover

final class SettingsController: NSViewController {
    let folderLabel = label("", .systemFont(ofSize: 12), Palette.ink)
    let clipboardSwitch = NSSwitch()

    override func loadView() {
        let title = label(L.settings, serif(14, .semibold), Palette.ink)
        let folderCaption = label(L.saveTo, .systemFont(ofSize: 11), Palette.muted)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let open = NSButton(image: NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: L.openFolder)!,
                            target: self, action: #selector(openFolder))
        open.isBordered = false
        open.contentTintColor = Palette.muted
        open.toolTip = L.openInFinder
        let change = NSButton(title: L.change, target: self, action: #selector(chooseFolder))
        change.controlSize = .small
        change.bezelStyle = .rounded
        let folderRow = NSStackView(views: [folderLabel, open, NSView(), change])
        folderRow.spacing = 6

        clipboardSwitch.controlSize = .mini
        clipboardSwitch.state = copyToClipboard() ? .on : .off
        clipboardSwitch.target = self
        clipboardSwitch.action = #selector(clipboardToggled)
        let clipRow = NSStackView(views: [label(L.clipboard, .systemFont(ofSize: 12), Palette.ink), NSView(), clipboardSwitch])

        var views: [NSView] = [title, folderCaption, folderRow, clipRow]
        for text in L.settingsNotes {
            let note = NSTextField(wrappingLabelWithString: text)
            note.font = .systemFont(ofSize: 11)
            note.textColor = Palette.muted
            note.preferredMaxLayoutWidth = 268
            views.append(note)
        }
        let stack = NSStackView(views: views)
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
    func refreshFolderIfLoaded() { if isViewLoaded { refreshFolder() } }

    @objc func clipboardToggled() { defaults.set(clipboardSwitch.state == .on, forKey: clipboardKey) }

    @objc func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L.saveHere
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

// MARK: - Python cores

/// Runs one bundled core with /usr/bin/python3 and returns the JSON object on its last output line.
func runCore(_ name: String, _ args: [String]) -> [String: Any] {
    guard let script = Bundle.main.path(forResource: name, ofType: "py") else {
        return ["ok": false, "message": L.missingCore]
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = ["-I", script] + args + ["--json"]
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    do { try p.run() } catch {
        return ["ok": false, "message": L.pythonFailed(error.localizedDescription)]
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    _ = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    let line = text.split(separator: "\n").last.map(String.init) ?? ""
    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
        return ["ok": false, "message": p.terminationStatus == 0 ? L.coreNoOutput : L.coreFailed]
    }
    return obj
}

/// Core script for sources that read a list of local sessions (Claude Code, Antigravity).
func sessionCore(_ s: Source) -> String {
    s == .antigravity ? "antigravity_export_core" : "claude_export_core"
}

enum GPTMode { case checking, off, normal, debug, working }

/// Quick probe of ChatGPT's mode (the core still verifies port ownership before exporting).
func probeChatGPT(_ done: @escaping (GPTMode) -> Void) {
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

// MARK: - Main window

final class Controller: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let window: NSWindow
    let sourceTabs = TabSwitch(Source.allCases.map { ($0.rawValue, $0.title, L.sourceTip($0)) }, size: 16, spacing: 18)
    let claudeTabs = TabSwitch([("code", "Code", L.codeTip), ("chat", "Chat", L.chatTip)], size: 12, spacing: 10)
    let gear = NSButton()
    let popover = NSPopover()
    let settings = SettingsController()
    var tiles: [RoundTile] = []
    let customTile = CustomTile()
    let target = NSButton()           // What will be exported; click to change it
    let statusIcon = NSImageView()
    let status = NSTextField(wrappingLabelWithString: "")
    let revealButton = NSButton()
    var lastPath: String?
    var busy = false
    var picked: [Source: String] = [:]          // chosen session per source; none = newest
    var sessions: [[String: Any]] = []
    var gptMode: GPTMode = .checking
    var pollTimer: Timer?

    var source: Source { currentSource }
    var isChat: Bool { source == .claude && claudeTabs.selected == "chat" }
    var listsSessions: Bool { source == .antigravity || (source == .claude && !isChat) }

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        currentSource = Source(rawValue: defaults.string(forKey: sourceKey) ?? "") ?? .claude
        sourceTabs.selected = currentSource.rawValue
        claudeTabs.selected = defaults.string(forKey: claudeModeKey) == "chat" ? "chat" : "code"
        window.title = L.appName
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
        sourceChanged()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshTarget() }
    }

    func build() {
        let paper = PaperView()

        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L.settings)
        gear.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        gear.isBordered = false
        gear.contentTintColor = Palette.muted
        gear.toolTip = L.settingsTip
        gear.target = self
        gear.action = #selector(showSettings)

        sourceTabs.onChange = { [weak self] key in
            currentSource = Source(rawValue: key) ?? .claude
            defaults.set(key, forKey: sourceKey)
            self?.sourceChanged()
        }
        claudeTabs.onChange = { [weak self] key in
            defaults.set(key, forKey: claudeModeKey)
            self?.sourceChanged()
        }
        let header = NSStackView(views: [sourceTabs, NSView(), claudeTabs])
        header.alignment = .centerY

        target.isBordered = false
        target.alignment = .left
        target.lineBreakMode = .byTruncatingTail
        target.target = self
        target.action = #selector(targetTapped)
        target.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        status.preferredMaxLayoutWidth = 300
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
            stack.topAnchor.constraint(equalTo: paper.topAnchor, constant: 40),
            stack.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -12),
        ])
        window.contentView = paper
    }

    /// Repaint everything that uses the accent after the source changes.
    func repaint() {
        sourceTabs.apply()
        claudeTabs.apply()
        (tiles as [PressView] + [customTile]).forEach { $0.refresh() }
        customTile.setLimit(source.maxCustom)
    }

    func sourceChanged() {
        claudeTabs.isHidden = source != .claude
        sessions = []
        revealButton.isHidden = true
        repaint()
        setTarget("", link: false)
        refreshTarget()
        showHint()
    }

    // MARK: Target line

    func setTarget(_ text: String, link: Bool, dot: NSColor? = nil) {
        let s = NSMutableAttributedString()
        if let dot = dot {
            s.append(NSAttributedString(string: "\u{25CF}  ", attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: dot]))
        }
        s.append(NSAttributedString(string: text + (link ? (listsSessions ? "  \u{25BE}" : "  \u{203A}") : ""),
                                    attributes: [.font: serif(13, .regular), .foregroundColor: Palette.muted]))
        target.attributedTitle = s
        target.toolTip = link ? L.targetTip(source) : nil
    }

    func refreshTarget() {
        guard !busy else { return }
        switch source {
        case .chatgpt:
            probeChatGPT { [weak self] m in
                guard let self = self, !self.busy, self.source == .chatgpt else { return }
                self.gptMode = m
                self.showGPTMode()
            }
        case .claude where isChat:
            let ok = ChatReader.trusted()
            setTarget(ok ? L.chatReady : L.chatNeedsAccess, link: !ok)
        default:
            let s = source
            DispatchQueue.global(qos: .utility).async {
                let r = runCore(sessionCore(s), ["list"])
                DispatchQueue.main.async {
                    guard self.source == s, self.listsSessions else { return }
                    self.sessions = r["sessions"] as? [[String: Any]] ?? []
                    let chosen = self.picked[s]
                    let item = self.sessions.first { $0["id"] as? String == chosen } ?? self.sessions.first
                    if chosen != nil && item?["id"] as? String != chosen { self.picked[s] = nil }
                    if let item = item {
                        let t = item["title"] as? String ?? L.untitled
                        let n = item["turns"] as? Int ?? -1
                        self.setTarget(L.sessionLine(t, turns: n, auto: self.picked[s] == nil), link: true)
                    } else if r["ok"] as? Bool == false {
                        self.setTarget(r["message"] as? String ?? L.noSessions(s), link: false)
                    } else {
                        self.setTarget(L.noSessions(s), link: false)
                    }
                }
            }
        }
    }

    func showGPTMode() {
        switch gptMode {
        case .checking: setTarget(L.gptChecking, link: false, dot: Palette.idle)
        case .working: setTarget(L.gptLaunching, link: false, dot: Palette.idle)
        case .off: setTarget(L.gptOpenDebug, link: true, dot: Palette.idle)
        case .normal: setTarget(L.gptOpenDebug, link: true, dot: Palette.amber)
        case .debug: setTarget(L.gptReady, link: true, dot: Palette.emerald)
        }
    }

    @objc func targetTapped() {
        guard !busy else { return }
        switch source {
        case .chatgpt:
            if gptMode == .debug { activateChatGPT() } else { openDebug() }
        case .claude where isChat:
            if !ChatReader.trusted(prompt: true) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                show(L.enableAccess, .hint)
            }
        default:
            let menu = NSMenu()
            let auto = NSMenuItem(title: L.autoNewest, action: #selector(pickSession(_:)), keyEquivalent: "")
            auto.target = self
            auto.state = picked[source] == nil ? .on : .off
            menu.addItem(auto)
            menu.addItem(.separator())
            for s in sessions {
                let id = s["id"] as? String ?? ""
                let item = NSMenuItem(title: L.sessionMenuItem(s["title"] as? String ?? L.untitled,
                                                               updated: s["updated"] as? String ?? "",
                                                               surface: s["surface"] as? String),
                                      action: #selector(pickSession(_:)), keyEquivalent: "")
                item.representedObject = id
                item.target = self
                item.state = picked[source] == id ? .on : .off
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: target.bounds.height + 4), in: target)
        }
    }

    @objc func pickSession(_ item: NSMenuItem) {
        picked[source] = item.representedObject as? String
        refreshTarget()
    }

    // MARK: Status

    enum Tone { case hint, working, ok, error }

    func show(_ text: String, _ tone: Tone = .hint) {
        status.stringValue = text
        status.toolTip = nil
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

    func showHint() { show(L.hint(source, chat: isChat)) }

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
        target.isEnabled = !b
    }

    func setReveal() {
        revealButton.attributedTitle = NSAttributedString(string: L.revealInFinder,
            attributes: [.foregroundColor: Palette.accent, .font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        revealButton.isHidden = false
    }

    /// Shows a saved file: copies it to the clipboard if wanted, offers Reveal in Finder.
    func saved(_ path: String, _ message: String, markdown: String? = nil) {
        lastPath = path
        var msg = message
        if copyToClipboard(), let md = markdown ?? (try? String(contentsOfFile: path, encoding: .utf8)) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(md, forType: .string)
            msg += L.copied
        }
        show(msg, .ok)
        status.toolTip = path
        setReveal()
    }

    // MARK: Actions

    @objc func customExport() {
        let t = customTile.field.stringValue.trimmingCharacters(in: .whitespaces)
        guard let n = Int(t), (1...source.maxCustom).contains(n) else {
            show(L.customRange(source.maxCustom), .error)
            return
        }
        startExport(n)
    }

    func controlTextDidEndEditing(_ obj: Notification) { customTile.hovering = false }

    @objc func exportShortcut(_ sender: NSMenuItem) { if !busy { startExport(sender.tag) } }

    @objc func selectSource(_ sender: NSMenuItem) {
        guard !busy, Source.allCases.indices.contains(sender.tag) else { return }
        let s = Source.allCases[sender.tag]
        guard s != source else { return }
        currentSource = s
        sourceTabs.selected = s.rawValue
        defaults.set(s.rawValue, forKey: sourceKey)
        sourceChanged()
    }

    @objc func showSettings() {
        if popover.isShown { popover.performClose(nil); return }
        settings.refreshFolderIfLoaded()
        popover.show(relativeTo: gear.bounds, of: gear, preferredEdge: .maxY)
    }

    @objc func reveal() {
        guard let p = lastPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    // MARK: Export

    func startExport(_ n: Int, gptTarget: String? = nil) {
        guard !busy else { return }
        window.makeFirstResponder(nil)
        revealButton.isHidden = true
        switch source {
        case .chatgpt: gptExport(n, target: gptTarget)
        case .claude where isChat: chatExport(n)
        default: sessionExport(n)
        }
    }

    /// Claude Code and Antigravity: the core reads local files and saves the Markdown itself.
    func sessionExport(_ n: Int) {
        let s = source
        setBusy(true, tile: n)
        show(L.exporting(n), .working)
        var args = [n == 0 ? "all" : String(n), "--folder", currentFolder().path]
        if let id = picked[s] { args += ["--session", id] }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore(sessionCore(s), args)
            DispatchQueue.main.async {
                self.setBusy(false)
                self.refreshTarget()
                guard r["ok"] as? Bool == true, let path = r["file"] as? String else {
                    self.show(r["message"] as? String ?? L.exportFailed, .error)
                    return
                }
                self.saved(path, r["message"] as? String ?? L.exportedFallback, markdown: r["markdown"] as? String)
            }
        }
    }

    /// Claude Chat: read the Claude Desktop window via Accessibility.
    func chatExport(_ n: Int) {
        guard ChatReader.trusted() else {
            show(L.chatAccessError, .error)
            return
        }
        let debug = NSEvent.modifierFlags.contains(.option)   // Option-click saves the window tree for debugging
        setBusy(true, tile: n)
        show(debug ? L.capturingTree : L.readingClaude, .working)
        let folder = currentFolder()
        DispatchQueue.global(qos: .userInitiated).async {
            if debug {
                let r = ChatReader.dumpWindow(to: folder.appendingPathComponent(L.debugFolder))
                DispatchQueue.main.async {
                    self.setBusy(false)
                    guard let p = r.path else { self.show(r.message, .error); return }
                    self.lastPath = p
                    self.show(L.treeSaved(r.message), .ok)
                    self.setReveal()
                }
                return
            }
            let r = ChatReader.read(n)
            var path: String?, md: String?, message = r.error ?? L.exportFailed
            if r.error == nil {
                let text = ChatReader.markdown(r)
                let f = DateFormatter()
                f.dateFormat = "MM.dd_HH.mm"
                let url = folder.appendingPathComponent("\(f.string(from: Date()))_\(L.chatFileTag(all: n == 0, count: r.turns.count))_Claude.md")
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try text.write(to: url, atomically: true, encoding: .utf8)
                    path = url.path
                    md = text
                    message = L.chatSaved(requested: n, got: r.turns.count, partial: r.partial)
                } catch {
                    message = L.saveFailed(error.localizedDescription)
                }
            }
            DispatchQueue.main.async {
                self.setBusy(false)
                if let p = path { self.saved(p, message, markdown: md) } else { self.show(message, .error) }
            }
        }
    }

    // MARK: ChatGPT

    func activateChatGPT() {
        NSRunningApplication.runningApplications(withBundleIdentifier: chatGPTBundleID).first?.activate()
    }

    func gptArgs(_ action: String, target: String? = nil) -> [String] {
        var args = [action, "--folder", currentFolder().path]
        if let t = target { args += ["--target", t] }
        return args
    }

    func openDebug() {
        setBusy(true)
        gptMode = .working
        showGPTMode()
        show(L.gptOpening, .working)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore("chatgpt_export_core", self.gptArgs("open"))
            DispatchQueue.main.async {
                self.setBusy(false)
                if r["status"] as? String == "connected" {
                    self.gptMode = .debug
                    self.showGPTMode()
                    self.show(L.gptOpened, .ok)
                    self.activateChatGPT()
                } else if r["code"] as? String == "restart_required" {
                    self.gptMode = .normal
                    self.showGPTMode()
                    self.askRestart { self.openDebug() }
                } else {
                    self.refreshTarget()
                    self.show(r["message"] as? String ?? L.gptCouldNotOpen, .error)
                }
            }
        }
    }

    func gptExport(_ n: Int, target: String?) {
        setBusy(true, tile: n)
        show(L.gptExporting(n), .working)
        DispatchQueue.global(qos: .userInitiated).async {
            let r = runCore("chatgpt_export_core", self.gptArgs(n == 0 ? "all" : String(n), target: target))
            DispatchQueue.main.async {
                self.setBusy(false)
                self.refreshTarget()
                if r["status"] as? String == "ok", let path = r["path"] as? String {
                    self.saved(path, L.gptSaved(requested: n, rounds: r["rounds"] as? Int ?? 0, stopped: r["stopped"] as? Int ?? 0))
                    return
                }
                switch r["code"] as? String {
                case "restart_required": self.askRestart { self.startExport(n) }
                case "choose_window": self.askWindow(n, choices: r["choices"] as? [[String: Any]] ?? [])
                default: self.show(r["message"] as? String ?? L.exportFailed, .error)
                }
            }
        }
    }

    func askRestart(then next: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = L.restartTitle
        a.informativeText = L.restartInfo
        a.addButton(withTitle: L.restartButton)
        a.addButton(withTitle: L.cancel)
        a.beginSheetModal(for: window) { resp in
            guard resp == .alertFirstButtonReturn else {
                self.show(L.restartCancelled)
                return
            }
            self.restartChatGPT(then: next)
        }
    }

    // Clean quit (same as Cmd-Q), never force-kill.
    func restartChatGPT(then next: @escaping () -> Void) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: chatGPTBundleID)
        apps.forEach { $0.terminate() }
        setBusy(true)
        gptMode = .working
        showGPTMode()
        show(L.gptWaitingQuit, .working)
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline && apps.contains(where: { !$0.isTerminated }) {
                Thread.sleep(forTimeInterval: 0.3)
            }
            let quit = apps.allSatisfy { $0.isTerminated }
            DispatchQueue.main.async {
                self.setBusy(false)
                if quit {
                    self.show(L.gptQuitLaunching, .working)
                    next()
                } else {
                    self.refreshTarget()
                    self.show(L.gptDidNotQuit, .error)
                }
            }
        }
    }

    func askWindow(_ n: Int, choices: [[String: Any]]) {
        guard !choices.isEmpty else { show(L.gptNoWindowList, .error); return }
        let a = NSAlert()
        a.messageText = L.chooseWindowTitle
        a.informativeText = L.chooseWindowInfo
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for c in choices {
            let t = (c["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? L.gptUntitled
            popup.addItem(withTitle: L.windowItem(t, loaded: c["loaded_rounds"] as? Int ?? 0))
        }
        a.accessoryView = popup
        a.addButton(withTitle: L.exportButton)
        a.addButton(withTitle: L.cancel)
        a.beginSheetModal(for: window) { resp in
            guard resp == .alertFirstButtonReturn,
                  let id = choices[popup.indexOfSelectedItem]["id"] as? String else {
                self.show(L.cancelled)
                return
            }
            self.startExport(n, gptTarget: id)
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
        let prefs = NSMenuItem(title: L.settingsMenu, action: #selector(Controller.showSettings), keyEquivalent: ",")
        prefs.target = controller
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: L.editMenu)
        edit.addItem(withTitle: L.cut, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L.copy, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L.paste, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L.selectAll, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let exportItem = NSMenuItem()
        main.addItem(exportItem)
        let export = NSMenu(title: L.exportMenu)
        for n in [0, 1, 2, 3] {
            let item = NSMenuItem(title: L.exportAction(n), action: #selector(Controller.exportShortcut(_:)), keyEquivalent: "\(n)")
            item.tag = n
            item.target = controller
            export.addItem(item)
        }
        export.addItem(.separator())
        for (i, s) in Source.allCases.enumerated() {
            let item = NSMenuItem(title: s.title, action: #selector(Controller.selectSource(_:)), keyEquivalent: "\(i + 1)")
            item.keyEquivalentModifierMask = [.command, .option]
            item.tag = i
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
