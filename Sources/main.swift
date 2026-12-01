import AppKit
import ServiceManagement

// Tandem Drop Zone: while files are dragged anywhere on the Mac (Tandem,
// Finder, Mail, a browser), a translucent square at the edge of the screen
// takes them onto Tandem's shelves 1–4, through `tandem-fm --shelve`.

let shelfCount = 4
let zoneSize: CGFloat = 236
let edgeGap: CGFloat = 18

enum Prefs {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }
    static var leftEdge: Bool {
        get { UserDefaults.standard.bool(forKey: "leftEdge") }
        set { UserDefaults.standard.set(newValue, forKey: "leftEdge") }
    }
}

// MARK: - Tandem

enum Tandem {
    static let configDir = ProcessInfo.processInfo.environment["TANDEM_CONFIG_DIR"]

    static func binary() -> String? {
        var candidates: [String] = []
        if let own = UserDefaults.standard.string(forKey: "tandemBinary") { candidates.append(own) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "de.mooned.tandem-fm") {
            candidates.append(url.appendingPathComponent("Contents/MacOS/tandem-fm").path)
        }
        candidates.append("/Applications/Tandem.app/Contents/MacOS/tandem-fm")
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // Older Tandems don't know --shelve and would open a window instead.
    static func canShelve(_ bin: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: bin) else { return false }
        let utf16 = "--shelve".data(using: .utf16LittleEndian)!
        return data.range(of: utf16) != nil || data.range(of: "--shelve".data(using: .utf8)!) != nil
    }

    // How many items each shelf holds, from Tandem's state.toml.
    static func shelfCounts() -> [Int] {
        var counts = [Int](repeating: 0, count: shelfCount)
        let path = configDir.map { $0 + "/tandem-fm/state.toml" }
            ?? NSHomeDirectory() + "/Library/Preferences/State/tandem-fm/state.toml"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return counts }
        var inShelves = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inShelves = line == "[shelves]"
                continue
            }
            guard inShelves, let eq = line.firstIndex(of: "=") else { continue }
            guard let n = Int(line[..<eq].trimmingCharacters(in: .whitespaces)), n >= 1, n <= shelfCount else { continue }
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let data = value.data(using: .utf8),
               let list = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                counts[n - 1] = list.count
            }
        }
        return counts
    }

    // Puts the files on a shelf; done gets how many were new, or an error.
    static func shelve(_ paths: [String], on shelf: Int, done: @escaping (Result<Int, Error>) -> Void) {
        guard let bin = binary() else {
            done(.failure(NSError(domain: "dropzone", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Tandem.app was not found"])))
            return
        }
        guard canShelve(bin) else {
            done(.failure(NSError(domain: "dropzone", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "this Tandem is too old for tandem-fm --shelve"])))
            return
        }
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["--shelve", "--shelf", String(shelf)] + paths
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do {
                try p.run()
                p.waitUntilExit()
            } catch {
                DispatchQueue.main.async { done(.failure(error)) }
                return
            }
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let problem = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            // "shelf 2: 3 added, 5 on it"
            let added = text.split(separator: ":").dropFirst().first
                .flatMap { Int($0.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") } ?? 0
            DispatchQueue.main.async {
                if p.terminationStatus == 0 {
                    done(.success(added))
                } else {
                    done(.failure(NSError(domain: "dropzone", code: Int(p.terminationStatus),
                                          userInfo: [NSLocalizedDescriptionKey: problem.trimmingCharacters(in: .whitespacesAndNewlines)])))
                }
            }
        }
    }
}

// MARK: - The zone

final class ZoneView: NSView {
    var counts = [Int](repeating: 0, count: shelfCount) { didSet { needsDisplay = true } }
    var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    var flash: (shelf: Int, text: String)? { didSet { needsDisplay = true } }
    var onDrop: ((Int, [URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private let pad: CGFloat = 14
    private let gap: CGFloat = 10

    // Shelves 1 2 on top, 3 4 below.
    func tileRect(_ i: Int) -> NSRect {
        let inner = bounds.insetBy(dx: pad, dy: pad)
        let w = (inner.width - gap) / 2, h = (inner.height - gap) / 2
        let col = CGFloat(i % 2), row = CGFloat(i / 2)
        return NSRect(x: inner.minX + col * (w + gap), y: inner.maxY - h - row * (h + gap), width: w, height: h)
    }

    func tile(at p: NSPoint) -> Int? {
        (0..<shelfCount).first { tileRect($0).insetBy(dx: -gap / 2, dy: -gap / 2).contains(p) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()
        for i in 0..<shelfCount {
            let r = tileRect(i)
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            let lit = hover == i || flash?.shelf == i + 1
            (lit ? accent.withAlphaComponent(0.55) : NSColor.white.withAlphaComponent(0.10)).setFill()
            path.fill()
            (lit ? accent : NSColor.white.withAlphaComponent(0.22)).setStroke()
            path.lineWidth = lit ? 2 : 1
            path.stroke()

            let number = "\(i + 1)" as NSString
            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(lit ? 1 : 0.85),
            ]
            let ns = number.size(withAttributes: numberAttrs)
            number.draw(at: NSPoint(x: r.midX - ns.width / 2, y: r.midY - ns.height / 2 + 9), withAttributes: numberAttrs)

            let caption: String
            if let f = flash, f.shelf == i + 1 {
                caption = f.text
            } else {
                caption = counts[i] == 0 ? "empty" : counts[i] == 1 ? "1 item" : "\(counts[i]) items"
            }
            let capAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.75),
            ]
            let cs = (caption as NSString).size(withAttributes: capAttrs)
            (caption as NSString).draw(at: NSPoint(x: r.midX - cs.width / 2, y: r.midY - cs.height / 2 - 20), withAttributes: capAttrs)
        }
    }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        hover = tile(at: convert(sender.draggingLocation, from: nil))
        // A copy: a file put on a shelf stays where it is.
        return hover == nil ? [] : .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { hover = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let i = tile(at: convert(sender.draggingLocation, from: nil)) else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        hover = nil
        guard !urls.isEmpty else { return false }
        onDrop?(i + 1, urls)
        return true
    }
}

final class Zone {
    let panel: NSPanel
    let view: ZoneView
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: zoneSize, height: zoneSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.alphaValue = 0

        let blur = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: zoneSize, height: zoneSize))
        blur.appearance = NSAppearance(named: .vibrantDark)  // readable over light and dark windows alike
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 24
        blur.layer?.masksToBounds = true
        view = ZoneView(frame: blur.bounds)
        view.autoresizingMask = [.width, .height]
        blur.addSubview(view)
        panel.contentView = blur
    }

    var isShown: Bool { panel.isVisible && panel.alphaValue > 0 }

    func show() {
        hideWork?.cancel()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let x = Prefs.leftEdge ? frame.minX + edgeGap : frame.maxX - zoneSize - edgeGap
        panel.setFrame(NSRect(x: x, y: frame.midY - zoneSize / 2, width: zoneSize, height: zoneSize), display: false)
        view.counts = Tandem.shelfCounts()
        view.flash = nil
        view.hover = nil
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0.94
        }
    }

    func hide(after delay: TimeInterval = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                if self.panel.alphaValue == 0 { self.panel.orderOut(nil) }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

// MARK: - Noticing drags

// Like Yoink and Dropover: a new drag shows as a change on the drag pasteboard
// while the mouse is dragged. Watching mouse moves needs no permission.
final class DragWatcher {
    var onFileDrag: (() -> Void)?
    private var seen = NSPasteboard(name: .drag).changeCount
    private var monitors: [Any] = []

    func start() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged], handler: { [weak self] _ in
            self?.check()
        }) {
            monitors.append(m)
        }
    }

    private func check() {
        let pb = NSPasteboard(name: .drag)
        guard pb.changeCount != seen else { return }
        seen = pb.changeCount
        let types = pb.types ?? []
        if types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) {
            onFileDrag?()
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let zone = Zone()
    private let watcher = DragWatcher()
    private var poll: Timer?
    private var dropped = false
    private var statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Drop Zone On", action: #selector(toggleEnabled), keyEquivalent: "")
    private let leftItem = NSMenuItem(title: "Left Edge", action: #selector(setLeft), keyEquivalent: "")
    private let rightItem = NSMenuItem(title: "Right Edge", action: #selector(setRight), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Tandem Drop Zone")
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        for i in [enabledItem, leftItem, rightItem] { i.target = self; menu.addItem(i) }
        menu.addItem(.separator())
        let preview = NSMenuItem(title: "Show Drop Zone", action: #selector(showPreview), keyEquivalent: "")
        preview.target = self
        menu.addItem(preview)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Tandem Drop Zone", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        refreshMenu()
        if let bin = Tandem.binary() {
            setStatus(Tandem.canShelve(bin) ? "Drag files anywhere to shelve them" : "Tandem is too old: update it for --shelve")
        } else {
            setStatus("Tandem.app not found")
        }

        zone.view.onDrop = { [weak self] shelf, urls in self?.drop(urls, on: shelf) }
        watcher.onFileDrag = { [weak self] in self?.dragStarted() }
        watcher.start()
    }

    private func dragStarted() {
        guard Prefs.enabled, !zone.isShown else { return }
        dropped = false
        zone.show()
        // The drag is over once the button is up: then the zone goes.
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            if NSEvent.pressedMouseButtons & 1 == 0 {
                t.invalidate()
                if !self.dropped { self.zone.hide() }
            }
        }
    }

    private func drop(_ urls: [URL], on shelf: Int) {
        dropped = true
        let paths = urls.map(\.path)
        zone.view.flash = (shelf, "adding…")
        Tandem.shelve(paths, on: shelf) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let added):
                self.zone.view.counts = Tandem.shelfCounts()
                self.zone.view.flash = (shelf, added == 0 ? "already there" : "+\(added) added")
                self.setStatus("Shelf \(shelf): \(added) added")
            case .failure(let error):
                self.zone.view.flash = (shelf, "failed")
                self.setStatus("Shelving failed: \(error.localizedDescription)")
            }
            self.zone.hide(after: 0.7)
        }
    }

    private func setStatus(_ text: String) { statusLine.title = text }

    private func refreshMenu() {
        enabledItem.state = Prefs.enabled ? .on : .off
        leftItem.state = Prefs.leftEdge ? .on : .off
        rightItem.state = Prefs.leftEdge ? .off : .on
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleEnabled() { Prefs.enabled.toggle(); refreshMenu() }
    @objc private func setLeft() { Prefs.leftEdge = true; refreshMenu() }
    @objc private func setRight() { Prefs.leftEdge = false; refreshMenu() }

    @objc private func showPreview() {
        zone.show()
        zone.hide(after: 2.5)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            setStatus("Open at Login: \(error.localizedDescription)")
        }
        refreshMenu()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
