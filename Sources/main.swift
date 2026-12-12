import AppKit
import Carbon
import ServiceManagement

// Tandem Stash: while files are dragged anywhere on the Mac (Tandem,
// Finder, Mail, a browser), a translucent square at the edge of the screen
// takes them onto Tandem's shelves 1–4, through `tandem-fm --shelve`.

let shelfCount = 4
// Below the shelves: 5 sends with AirDrop, 6 uploads to paste.xinu.at.
let airDropTile = 5, pasteTile = 6, tileCount = 6
let zoneSizes: [CGFloat] = [190, 236, 290]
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
    // Appear by the mouse when a drag starts, back to the edge after a drop.
    static var nearMouse: Bool {
        get { UserDefaults.standard.bool(forKey: "nearMouse") }
        set { UserDefaults.standard.set(newValue, forKey: "nearMouse") }
    }
    static var size: Int {  // 0 small, 1 medium, 2 large
        get { min(max(UserDefaults.standard.object(forKey: "size") as? Int ?? 1, 0), zoneSizes.count - 1) }
        set { UserDefaults.standard.set(newValue, forKey: "size") }
    }
    static var zoneSize: CGFloat { zoneSizes[size] }
    static var zoneHeight: CGFloat { zoneSize * 1.5 }  // three rows of two
    // A click on a shelf opens Tandem's pick window with its files on top.
    // Not only files: text, links, images and files that apps promise
    // (Mail, Photos, Drafts…), saved as files in Dropped.folder on the drop.
    static var anyDrag: Bool {
        get { UserDefaults.standard.object(forKey: "anyDrag") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "anyDrag") }
    }
    static var clickOpensPick: Bool {
        get { UserDefaults.standard.object(forKey: "clickOpensPick") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "clickOpensPick") }
    }
    static var shortcut: Shortcut? {
        get { (UserDefaults.standard.dictionary(forKey: "shortcut")).flatMap(Shortcut.init(dict:)) }
        set { UserDefaults.standard.set(newValue?.dict, forKey: "shortcut") }
    }
}

// MARK: - Global shortcut

struct Shortcut {
    var keyCode: UInt16
    var flags: NSEvent.ModifierFlags
    var key: String

    static let names: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
    ]

    init(keyCode: UInt16, flags: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.flags = flags.intersection([.control, .option, .shift, .command])
        self.key = key
    }

    init?(event e: NSEvent) {
        let key = Shortcut.names[e.keyCode] ?? e.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        self.init(keyCode: e.keyCode, flags: e.modifierFlags, key: key)
    }

    init?(dict: [String: Any]) {
        guard let code = dict["keyCode"] as? Int, let flags = dict["flags"] as? Int, let key = dict["key"] as? String else { return nil }
        self.init(keyCode: UInt16(code), flags: NSEvent.ModifierFlags(rawValue: UInt(flags)), key: key)
    }

    var dict: [String: Any] { ["keyCode": Int(keyCode), "flags": Int(flags.rawValue), "key": key] }

    var text: String {
        var t = ""
        if flags.contains(.control) { t += "⌃" }
        if flags.contains(.option) { t += "⌥" }
        if flags.contains(.shift) { t += "⇧" }
        if flags.contains(.command) { t += "⌘" }
        return t + key
    }

    var carbonFlags: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

// Carbon's hot keys work while any app is in front and need no permission.
enum HotKey {
    static var pressed: (() -> Void)?
    private static var ref: EventHotKeyRef?
    private static var installed = false

    @discardableResult
    static func register(_ s: Shortcut?) -> Bool {
        unregister()
        guard let s else { return true }
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.pressed?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        let id = EventHotKeyID(signature: OSType(0x5354_5348), id: 1)  // "STSH"
        return RegisterEventHotKey(UInt32(s.keyCode), s.carbonFlags, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    static func unregister() {
        if let r = ref { UnregisterEventHotKey(r) }
        ref = nil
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

    // Older Tandems don't know --shelve or --clear-shelves and would open a
    // window instead: look for the option in the program before using it.
    // Remembered per program and its date, so the file is read only once.
    private static var known: [String: Bool] = [:]
    static func knows(_ option: String, _ bin: String) -> Bool {
        let date = (try? FileManager.default.attributesOfItem(atPath: bin)[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(bin)|\(date)|\(option)"
        if let answer = known[key] { return answer }
        guard let data = FileManager.default.contents(atPath: bin) else { return false }
        let answer = data.range(of: option.data(using: .utf16LittleEndian)!) != nil
            || data.range(of: option.data(using: .utf8)!) != nil
        known[key] = answer
        return answer
    }
    static func canShelve(_ bin: String) -> Bool { knows("--shelve", bin) }

    // Takes everything off a shelf (the files stay); done gets an error, if any.
    static func clear(shelf: Int, done: @escaping (String?) -> Void) {
        guard let bin = binary() else { return done("Tandem.app was not found") }
        guard knows("--clear-shelves", bin) else { return done("this Tandem is too old for tandem-fm --clear-shelves") }
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["--clear-shelves", String(shelf)]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            var problem: String?
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus != 0 {
                    problem = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "failed"
                }
            } catch {
                problem = error.localizedDescription
            }
            DispatchQueue.main.async { done(problem) }
        }
    }

    // How many items each shelf holds: `tandem-fm --shelves --counts`
    // ("1<TAB>n" per line), or Tandem's state.toml for an older Tandem.
    static func shelfCounts() -> [Int] {
        if let bin = binary(), knows("--shelves", bin) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["--shelves", "--counts"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                p.waitUntilExit()
                var counts = [Int](repeating: 0, count: shelfCount)
                for line in text.split(separator: "\n") {
                    let f = line.split(separator: "\t")
                    if f.count == 2, let n = Int(f[0]), let c = Int(f[1]), n >= 1, n <= shelfCount { counts[n - 1] = c }
                }
                if p.terminationStatus == 0 { return counts }
            }
        }
        return stateFileCounts()
    }

    private static func stateFileCounts() -> [Int] {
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

    // Tandem's pick window with the shelf's files on top.
    static func pick(shelf: Int) -> String? {
        guard let bin = binary() else { return "Tandem.app was not found" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["--pick", "--shelf", String(shelf)]
        do { try p.run() } catch { return error.localizedDescription }
        return nil
    }

    // Puts the files on a shelf; done gets how many were new, or an error.
    static func shelve(_ paths: [String], on shelf: Int, done: @escaping (Result<Int, Error>) -> Void) {
        guard let bin = binary() else {
            done(.failure(NSError(domain: "stash", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Tandem.app was not found"])))
            return
        }
        guard canShelve(bin) else {
            done(.failure(NSError(domain: "stash", code: 1,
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
                    done(.failure(NSError(domain: "stash", code: Int(p.terminationStatus),
                                          userInfo: [NSLocalizedDescriptionKey: problem.trimmingCharacters(in: .whitespacesAndNewlines)])))
                }
            }
        }
    }
}

// MARK: - Colours

// Tandem's theme, chosen the way Tandem chooses it, so the stash always
// looks like the app it feeds: [view] theme in tandem-fm.toml, or with
// "system" themeDark / themeLight by the Mac's appearance. A theme file of
// your own wins over a shipped one of the same name; the shipped ones are
// copied into this app when it's built (Resources/themes).
struct Palette {
    var base, tile, edge, text, dim, accent, accentText: NSColor

    static let tandemDark = Palette(base: NSColor(hex: "#1F2126")!, tile: NSColor(hex: "#1A1C20")!,
                                    edge: NSColor(hex: "#4A4F5A")!, text: NSColor(hex: "#E4E6EA")!,
                                    dim: NSColor(hex: "#8A909A")!, accent: NSColor(hex: "#6C9CFF")!,
                                    accentText: NSColor(hex: "#1A1C20")!)
    static let tandemLight = Palette(base: NSColor(hex: "#FFFFFF")!, tile: NSColor(hex: "#EEF0F3")!,
                                     edge: NSColor(hex: "#A9AFB9")!, text: NSColor(hex: "#1D2127")!,
                                     dim: NSColor(hex: "#6B7280")!, accent: NSColor(hex: "#2F6FED")!,
                                     accentText: NSColor(hex: "#FFFFFF")!)

    static func current() -> Palette {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let toml = home.appendingPathComponent("Library/Preferences/tandem-fm/tandem-fm.toml")
        let settings = (try? String(contentsOf: toml, encoding: .utf8)) ?? ""
        func value(_ key: String) -> String? {
            for line in settings.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix(key + " =") || t.hasPrefix(key + "=") else { continue }
                return t.split(separator: "\"").dropFirst().first.map(String.init)
            }
            return nil
        }
        let darkMac = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var id = value("theme") ?? "system"
        if id == "dark" || id == "light" { id = "tandem-" + id }  // older settings
        if id.isEmpty || id == "system" {
            id = darkMac ? value("themeDark") ?? "tandem-dark" : value("themeLight") ?? "tandem-light"
        }
        if id == "tandem-dark" { return tandemDark }
        if id == "tandem-light" { return tandemLight }
        let candidates = [
            home.appendingPathComponent("Library/Application Support/tandem-fm/themes/\(id).json"),
            Bundle.main.resourceURL?.appendingPathComponent("themes/\(id).json"),
        ].compactMap { $0 }
        for file in candidates {
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let c = json["colors"] as? [String: String] ?? [:]
            var p = (json["dark"] as? Bool ?? true) ? tandemDark : tandemLight
            func pick(_ keys: String...) -> NSColor? { keys.lazy.compactMap { c[$0].flatMap(NSColor.init(hex:)) }.first }
            p.base = pick("base") ?? p.base
            p.tile = pick("window", "header") ?? p.tile
            p.edge = pick("control", "border") ?? p.edge
            p.text = pick("text") ?? p.text
            p.dim = pick("dimText") ?? p.dim
            p.accent = pick("accent") ?? p.accent
            p.accentText = pick("activeRowText", "accentText") ?? p.accentText
            return p
        }
        return darkMac ? tandemDark : tandemLight  // missing or broken file, as Tandem does
    }
}

extension NSColor {
    // "#RRGGBB" or "#RRGGBBAA", as in Tandem's themes.
    convenience init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        guard h.hasPrefix("#") else { return nil }
        h.removeFirst()
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        let rgba = h.count == 6 ? (v << 8) | 0xFF : v
        self.init(srgbRed: CGFloat((rgba >> 24) & 0xFF) / 255, green: CGFloat((rgba >> 16) & 0xFF) / 255,
                  blue: CGFloat((rgba >> 8) & 0xFF) / 255, alpha: CGFloat(rgba & 0xFF) / 255)
    }
}

// MARK: - paste.xinu.at

// Uploads to paste.xinu.at (filebin) with the API key from
// ~/.config/secrets.env (XINU_USER, XINU_APIKEY). Folders go up as a zip.
// The key travels in the request body, never on a command line.
enum Paste {
    static let site = URL(string: "https://paste.xinu.at")!
    static let secrets = NSHomeDirectory() + "/.config/secrets.env"

    static func apiKey() -> String? {
        guard let text = try? String(contentsOfFile: secrets, encoding: .utf8) else { return nil }
        for raw in text.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard line.hasPrefix("XINU_APIKEY="), let eq = line.firstIndex(of: "=") else { continue }
            var v = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { v = String(v.dropFirst().dropLast()) }
            return v.isEmpty ? nil : v
        }
        return nil
    }

    // done gets the links, or an error to show.
    static func upload(_ urls: [URL], done: @escaping (Result<[String], Error>) -> Void) {
        func fail(_ text: String) {
            DispatchQueue.main.async {
                done(.failure(NSError(domain: "paste", code: 1, userInfo: [NSLocalizedDescriptionKey: text])))
            }
        }
        guard let key = apiKey() else { return fail("no XINU_APIKEY in ~/.config/secrets.env") }
        DispatchQueue.global().async {
            var files: [URL] = []
            var temp: [URL] = []
            defer { temp.forEach { try? FileManager.default.removeItem(at: $0) } }
            for url in urls {
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                guard isDir.boolValue else { files.append(url); continue }
                let zip = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathComponent(url.lastPathComponent + ".zip")
                try? FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-c", "-k", "--keepParent", url.path, zip.path]
                guard (try? p.run()) != nil else { return fail("could not zip \(url.lastPathComponent)") }
                p.waitUntilExit()
                guard p.terminationStatus == 0 else { return fail("could not zip \(url.lastPathComponent)") }
                files.append(zip)
                temp.append(zip.deletingLastPathComponent())
            }
            let boundary = "stash-" + UUID().uuidString
            var body = Data()
            func field(_ name: String, _ value: String) {
                body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
            }
            field("apikey", key)
            for (i, f) in files.enumerated() {
                guard let data = try? Data(contentsOf: f) else { return fail("could not read \(f.lastPathComponent)") }
                let name = f.lastPathComponent.replacingOccurrences(of: "\"", with: "'")
                body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file[\(i + 1)]\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
                body.append(data)
                body.append("\r\n".data(using: .utf8)!)
            }
            body.append("--\(boundary)--\r\n".data(using: .utf8)!)
            var request = URLRequest(url: site.appendingPathComponent("api/v2.1.0/file/upload"))
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 300
            let sem = DispatchSemaphore(value: 0)
            var result: Result<[String], Error> = .failure(NSError(domain: "paste", code: 1))
            URLSession.shared.uploadTask(with: request, from: body) { data, _, error in
                defer { sem.signal() }
                if let error { result = .failure(error); return }
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                if json["status"] as? String == "success", let d = json["data"] as? [String: Any],
                   let links = d["urls"] as? [String], !links.isEmpty {
                    result = .success(links)
                } else {
                    let message = json["message"] as? String ?? "unexpected answer from paste.xinu.at"
                    result = .failure(NSError(domain: "paste", code: 2, userInfo: [NSLocalizedDescriptionKey: message]))
                }
            }.resume()
            sem.wait()
            DispatchQueue.main.async { done(result) }
        }
    }
}

// MARK: - Drops that aren't files

// What a drag carries besides files becomes a file in ~/Downloads/Stash, so
// a shelf, AirDrop and the paste site can take it like any other: text as a
// .txt, a web link as a .webloc, a picture as a .png, a promised file as
// itself (written there by the app it comes from).
enum Dropped {
    static var folder: URL {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads/Stash/" + day.string(from: Date()))
    }

    static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static let types: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .string, .png, .tiff, .rtf] + promiseTypes

    // Whether the stash should come up for what's on the drag pasteboard.
    static func wanted(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        if types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) { return true }
        guard Prefs.anyDrag else { return false }
        return types.contains { Dropped.types.contains($0) }
    }

    // A file name from some text: its first words, without what file names
    // can't hold; "name 2.txt" when "name.txt" is taken.
    static func freeURL(_ base: String, _ ext: String, in dir: URL) -> URL {
        var name = base.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        if name.count > 50 { name = String(name.prefix(50)).trimmingCharacters(in: .whitespaces) + "…" }
        if name.isEmpty || name.hasPrefix(".") { name = "Dropped " + name }
        var url = dir.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(name) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }

    // The files a drop stands for; done runs on the main queue, maybe later
    // (promised files are written by their app). Empty: nothing usable.
    static func files(from pb: NSPasteboard, done: @escaping ([URL]) -> Void) {
        let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return done(files) }
        guard Prefs.anyDrag else { return done([]) }
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        if let promises = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            let group = DispatchGroup()
            var got: [URL] = []
            let lock = NSLock()
            let queue = OperationQueue()
            for promise in promises {
                group.enter()
                var left = max(promise.fileNames.count, 1)
                promise.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: queue) { url, error in
                    lock.lock()
                    if error == nil { got.append(url) }
                    left -= 1
                    let last = left == 0
                    lock.unlock()
                    if last { group.leave() }
                }
            }
            group.notify(queue: .main) { done(got) }
            return
        }
        var out: [URL] = []
        if let image = NSImage(pasteboard: pb), pb.availableType(from: [.png, .tiff]) != nil,
           let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let url = freeURL("Picture", "png", in: dir)
            if (try? png.write(to: url)) != nil { out.append(url) }
        } else if let links = pb.readObjects(forClasses: [NSURL.self]) as? [URL], !links.isEmpty {
            for link in links where !link.isFileURL {
                let title = pb.string(forType: NSPasteboard.PasteboardType("public.url-name"))
                    ?? (link.host ?? "Link") + link.path
                let url = freeURL(title, "webloc", in: dir)
                let plist = try? PropertyListSerialization.data(fromPropertyList: ["URL": link.absoluteString], format: .xml, options: 0)
                if (try? plist?.write(to: url)) != nil { out.append(url) }
            }
        } else if let text = pb.string(forType: .string), !text.isEmpty {
            let url = freeURL(text, "txt", in: dir)
            if (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil { out.append(url) }
        }
        done(out)
    }
}

// MARK: - The zone

final class ZoneView: NSView {
    var counts = [Int](repeating: 0, count: shelfCount) { didSet { needsDisplay = true } }
    var hover: Int? { didSet { if hover != oldValue { needsDisplay = true } } }
    var flash: (shelf: Int, text: String)? { didSet { needsDisplay = true } }
    var palette = Palette.tandemDark { didSet { needsDisplay = true } }
    var keyboard = false { didSet { needsDisplay = true } }  // shown by the shortcut: keys pick a shelf
    var onDrop: ((Int, [URL]) -> Void)?
    var onClick: ((Int) -> Void)?  // set while a click on a shelf does something

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(Dropped.types)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with e: NSEvent) { if onClick != nil { hover = tile(at: convert(e.locationInWindow, from: nil)) } }
    override func mouseExited(with e: NSEvent) { if onClick != nil && !keyboard { hover = nil } }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) {
        guard let onClick, let i = tile(at: convert(e.locationInWindow, from: nil)) else { return }
        onClick(i + 1)
    }

    private let pad: CGFloat = 14
    private let gap: CGFloat = 10

    // Shelves 1 2 on top, 3 4 below them, then AirDrop (5) and paste (6).
    func tileRect(_ i: Int) -> NSRect {
        let inner = bounds.insetBy(dx: pad, dy: pad)
        let w = (inner.width - gap) / 2, h = (inner.height - 2 * gap) / 3
        let col = CGFloat(i % 2), row = CGFloat(i / 2)
        return NSRect(x: inner.minX + col * (w + gap), y: inner.maxY - h - row * (h + gap), width: w, height: h)
    }

    func tile(at p: NSPoint) -> Int? {
        (0..<tileCount).first { tileRect($0).insetBy(dx: -gap / 2, dy: -gap / 2).contains(p) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let c = palette
        c.base.withAlphaComponent(0.96).setFill()
        bounds.fill()
        for i in 0..<tileCount {
            let r = tileRect(i)
            let shelf = i < shelfCount
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            let lit = hover == i || flash?.shelf == i + 1
            (lit ? c.accent : c.tile).setFill()
            path.fill()
            (lit ? c.accent : c.edge.withAlphaComponent(0.45)).setStroke()
            path.lineWidth = lit ? 2 : 1
            path.stroke()

            let number = "\(i + 1)" as NSString
            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 34, weight: .semibold),
                .foregroundColor: lit ? c.accentText : (shelf && counts[i] == 0 ? c.dim : c.text),
            ]
            let ns = number.size(withAttributes: numberAttrs)
            number.draw(at: NSPoint(x: r.midX - ns.width / 2, y: r.midY - ns.height / 2 + 9), withAttributes: numberAttrs)

            let caption: String
            if let f = flash, f.shelf == i + 1 {
                caption = f.text
            } else if i + 1 == airDropTile {
                caption = hover == i && keyboard ? "↵ open AirDrop" : "AirDrop"
            } else if i + 1 == pasteTile {
                caption = hover == i && keyboard ? "↵ open the site" : "paste.xinu.at"
            } else if hover == i, keyboard {
                caption = "↵ open  ·  x clear"
            } else if hover == i, onClick != nil {
                caption = "open in Tandem"
            } else {
                caption = counts[i] == 0 ? "empty" : counts[i] == 1 ? "1 item" : "\(counts[i]) items"
            }
            let capAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: lit ? c.accentText.withAlphaComponent(0.8) : c.dim,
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
        hover = nil
        Dropped.files(from: sender.draggingPasteboard) { [weak self] urls in
            if !urls.isEmpty { self?.onDrop?(i + 1, urls) }
        }
        return true
    }
}

// Takes keys without bringing the app forward: Esc closes it.
final class ZonePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?  // true: handled
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
    // ⌘Q or ⌘W while the stash has the keys: close the stash, never quit it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.modifierFlags.contains(.command), key == "q" || key == "w" {
            onEscape?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

final class Zone {
    let panel: ZonePanel
    let view: ZoneView
    private var hideWork: DispatchWorkItem?
    private(set) var byMouse = false  // shown by the mouse, not at the edge

    init() {
        let size = Prefs.zoneSize, height = Prefs.zoneHeight
        panel = ZonePanel(contentRect: NSRect(x: 0, y: 0, width: size, height: height),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.alphaValue = 0
        panel.acceptsMouseMovedEvents = true

        // A solid card in Tandem's colours (see Palette), not a blur.
        let blur = NSView(frame: NSRect(x: 0, y: 0, width: size, height: height))
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        blur.autoresizingMask = [.width, .height]
        view = ZoneView(frame: blur.bounds)
        view.autoresizingMask = [.width, .height]
        blur.addSubview(view)
        panel.contentView = blur
    }

    var isShown: Bool { panel.isVisible && panel.alphaValue > 0 }

    private func screen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private func edgeFrame(on screen: NSScreen) -> NSRect {
        let frame = screen.visibleFrame, size = Prefs.zoneSize, height = Prefs.zoneHeight
        let x = Prefs.leftEdge ? frame.minX + edgeGap : frame.maxX - size - edgeGap
        return NSRect(x: x, y: frame.midY - height / 2, width: size, height: height)
    }

    // Beside the mouse, on the side of the chosen edge if it fits: close, but
    // not under the pointer, so nothing lands on a shelf by accident.
    private func mouseFrame(on screen: NSScreen) -> NSRect {
        let frame = screen.visibleFrame, size = Prefs.zoneSize, m = NSEvent.mouseLocation, gap: CGFloat = 48
        let right = m.x + gap, left = m.x - gap - size
        let fitsRight = right + size <= frame.maxX - edgeGap, fitsLeft = left >= frame.minX + edgeGap
        var x = Prefs.leftEdge ? (fitsLeft ? left : right) : (fitsRight ? right : left)
        x = min(max(x, frame.minX + edgeGap), frame.maxX - size - edgeGap)
        let height = Prefs.zoneHeight
        let y = min(max(m.y - height / 2, frame.minY + edgeGap), frame.maxY - height - edgeGap)
        return NSRect(x: x, y: y, width: size, height: height)
    }

    func show(byMouse: Bool, key: Bool = false) {
        hideWork?.cancel()
        guard let screen = screen() else { return }
        self.byMouse = byMouse
        view.palette = Palette.current()  // a changed theme shows the next time
        panel.contentView?.layer?.borderColor = view.palette.edge.withAlphaComponent(0.6).cgColor
        panel.contentView?.layer?.borderWidth = 1
        panel.setFrame(byMouse ? mouseFrame(on: screen) : edgeFrame(on: screen), display: true)
        view.counts = Tandem.shelfCounts()
        view.flash = nil
        view.hover = nil
        if key { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0.94
        }
    }

    // After a drop by the mouse: off to the edge, where it would have been.
    func slideToEdge() {
        guard byMouse, let screen = NSScreen.screens.first(where: { $0.frame.intersects(panel.frame) }) ?? screen() else { return }
        byMouse = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(edgeFrame(on: screen), display: true)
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
        if Dropped.wanted(pb.types ?? []) {
            onFileDrag?()
        }
    }
}

// MARK: - Settings

// Records a shortcut: click, then press the keys. Esc stops, ⌫ clears.
final class ShortcutButton: NSButton {
    var shortcut: Shortcut? { didSet { showShortcut() } }
    var onChange: ((Shortcut?) -> Void)?
    var onRecording: ((Bool) -> Void)?
    private var monitor: Any?

    convenience init() {
        self.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(clicked)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        showShortcut()
    }

    private func showShortcut() { title = shortcut?.text ?? "Record Shortcut" }

    @objc private func clicked() { monitor == nil ? start() : stop() }

    private func start() {
        title = "Type the keys…"
        onRecording?(true)  // its own keys must reach us, not show the stash
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            let mods = e.modifierFlags.intersection([.command, .control, .option])
            if e.keyCode == 53 && mods.isEmpty {
                self.stop()
            } else if (e.keyCode == 51 || e.keyCode == 117) && mods.isEmpty {
                self.shortcut = nil
                self.onChange?(nil)
                self.stop()
            } else if mods.isEmpty && !(Shortcut.names[e.keyCode]?.hasPrefix("F") ?? false) {
                NSSound.beep()  // a plain letter would be lost to every app
            } else if let s = Shortcut(event: e) {
                self.shortcut = s
                self.onChange?(s)
                self.stop()
            }
            return nil
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        showShortcut()
        onRecording?(false)
    }
}

// An accessory app has no menu bar, so ⌘W, ⌘Q and Esc reach nothing unless
// the window takes them: all three close it (Quit is in the status menu).
final class ClosingWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        // ⌃⌥⌘Q too: a Keyboard Maestro macro here turns ⌘Q into that.
        let quit: Set<NSEvent.ModifierFlags.RawValue> = [NSEvent.ModifierFlags.command.rawValue,
                                                          NSEvent.ModifierFlags([.command, .option, .control]).rawValue]
        if e.keyCode == 13 && mods == .command || e.keyCode == 12 && quit.contains(mods.rawValue) {
            close()
            return true
        }
        return super.performKeyEquivalent(with: e)
    }
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    var changed: (() -> Void)?
    private let enabled = NSButton(checkboxWithTitle: "Show the stash whenever files are dragged", target: nil, action: nil)
    private let anyDrag = NSButton(checkboxWithTitle: "Also for text, links and pictures from any app\n(saved as files in ~/Downloads/Stash)", target: nil, action: nil)
    private let edge = NSPopUpButton()
    private let nearMouse = NSButton(checkboxWithTitle: "Appear by the mouse when a drag starts,\nthen slide back to the edge after the drop", target: nil, action: nil)
    private let size = NSSegmentedControl(labels: ["Small", "Medium", "Large"], trackingMode: .selectOne, target: nil, action: nil)
    private let shortcut = ShortcutButton()
    private let clickOpens = NSButton(checkboxWithTitle: "Clicking a shelf opens Tandem's pick window\nwith that shelf's files on top", target: nil, action: nil)
    private let login = NSButton(checkboxWithTitle: "Open Tandem Stash at login", target: nil, action: nil)
    private let note = NSTextField(wrappingLabelWithString: "")

    init() {
        let window = ClosingWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Tandem Stash Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        edge.addItems(withTitles: ["Left", "Right"])
        for c in [enabled, anyDrag, nearMouse, clickOpens, login] as [NSControl] + [edge, size] {
            c.target = self
            c.action = #selector(save)
        }
        shortcut.onChange = { [weak self] s in
            Prefs.shortcut = s
            self?.registerShortcut()
        }
        shortcut.onRecording = { [weak self] on in
            if on { HotKey.unregister() } else { self?.registerShortcut() }
        }
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearShortcut))
        clear.bezelStyle = .rounded
        let keys = NSStackView(views: [shortcut, clear])
        let label = { (t: String) in NSTextField(labelWithString: t) }
        let grid = NSGridView(views: [
            [label("Drags:"), enabled],
            [NSGridCell.emptyContentView, anyDrag],
            [label("Screen edge:"), edge],
            [NSGridCell.emptyContentView, nearMouse],
            [label("Size:"), size],
            [label("Shortcut:"), keys],
            [NSGridCell.emptyContentView, note],
            [label("Shelves:"), clickOpens],
            [label("Login:"), login],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 12
        grid.columnSpacing = 10
        grid.row(at: 6).topPadding = -6
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            note.widthAnchor.constraint(equalToConstant: 280),
        ])
        window.contentView = content
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        load()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func load() {
        enabled.state = Prefs.enabled ? .on : .off
        edge.selectItem(at: Prefs.leftEdge ? 0 : 1)
        nearMouse.state = Prefs.nearMouse ? .on : .off
        size.selectedSegment = Prefs.size
        shortcut.shortcut = Prefs.shortcut
        clickOpens.state = Prefs.clickOpensPick ? .on : .off
        anyDrag.state = Prefs.anyDrag ? .on : .off
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        registerShortcut(quiet: true)
    }

    @objc private func save(_ sender: Any?) {
        Prefs.enabled = enabled.state == .on
        Prefs.leftEdge = edge.indexOfSelectedItem == 0
        Prefs.nearMouse = nearMouse.state == .on
        Prefs.size = size.selectedSegment
        Prefs.clickOpensPick = clickOpens.state == .on
        Prefs.anyDrag = anyDrag.state == .on
        if (sender as? NSButton) === login {
            do {
                if login.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                note.stringValue = "Open at login: \(error.localizedDescription)"
            }
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
        changed?()
    }

    @objc private func clearShortcut() {
        shortcut.stop()
        shortcut.shortcut = nil
        Prefs.shortcut = nil
        registerShortcut()
    }

    private func registerShortcut(quiet: Bool = false) {
        let s = Prefs.shortcut
        if HotKey.register(s) {
            note.stringValue = s == nil ? "Set keys to show the stash from any app."
                : "\(s!.text) shows the stash; press it again or Esc to close it."
        } else {
            note.stringValue = "\(s!.text) is taken by another app: choose other keys."
        }
        if !quiet { changed?() }
    }

    func windowWillClose(_ notification: Notification) { shortcut.stop() }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var zone = Zone()
    private let watcher = DragWatcher()
    private var poll: Timer?
    private var dropped = false
    private var pinned = false  // shown by the shortcut: stays until closed
    private var settings: SettingsWindow?
    private var statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Show While Dragging", action: #selector(toggleEnabled), keyEquivalent: "")
    private let showItem = NSMenuItem(title: "Show Stash", action: #selector(toggleShown), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Tandem Stash")
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        for i in [enabledItem, showItem] { i.target = self; menu.addItem(i) }
        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        // No ⌘Q: the stash takes the keys while it's shown, and a ⌘Q meant for
        // the app behind it must not quit the stash.
        menu.addItem(NSMenuItem(title: "Quit Tandem Stash", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        item.menu = menu
        if let bin = Tandem.binary() {
            setStatus(Tandem.canShelve(bin) ? "Drag files anywhere to shelve them" : "Tandem is too old: update it for --shelve")
        } else {
            setStatus("Tandem.app not found")
        }

        setUpZone()
        HotKey.pressed = { [weak self] in self?.toggleShown() }
        HotKey.register(Prefs.shortcut)
        watcher.onFileDrag = { [weak self] in self?.dragStarted() }
        watcher.start()
        refreshMenu()
    }

    // URLs, for Tandem's commands and for anything that opens a URL
    // (Keyboard Maestro, Raycast, Shortcuts, a Stream Deck, `open`):
    //   tandem-stash://toggle    show the stash, or hide it when it's up
    //   tandem-stash://show      the same (what Tandem's "Stash: show or hide" sends)
    //   tandem-stash://open      show it; nothing when it's up already
    //   tandem-stash://hide      hide it; nothing when it's hidden
    //   tandem-stash://settings  the settings window
    //   tandem-stash://airdrop?path=/a&path=/b  the AirDrop sheet with these files
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "tandem-stash" {
            let shown = pinned || zone.isShown
            switch url.host?.lowercased() {
            case "settings": openSettings()
            case "toggle", "show": toggleShown()
            case "open": if !shown { toggleShown() }
            case "hide", "close": if shown { close() }
            case "airdrop":
                let paths = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .filter { $0.name == "path" }.compactMap(\.value) ?? []
                let files = paths.map { URL(fileURLWithPath: $0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
                if !files.isEmpty { shareWithAirDrop(files) } else { NSSound.beep() }
            default: NSSound.beep()
            }
        }
    }

    private func setUpZone() {
        zone.view.onDrop = { [weak self] shelf, urls in self?.drop(urls, on: shelf) }
        zone.panel.onEscape = { [weak self] in self?.close() }
        zone.panel.onKey = { [weak self] e in self?.key(e) ?? false }
    }

    private func dragStarted() {
        guard Prefs.enabled, !zone.isShown else { return }
        dropped = false
        pinned = false
        zone.view.onClick = nil
        zone.show(byMouse: Prefs.nearMouse)
        // The drag is over once the button is up: then the zone goes.
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            if NSEvent.pressedMouseButtons & 1 == 0 {
                t.invalidate()
                if !self.dropped && !self.pinned { self.zone.hide() }
            }
        }
    }

    private func drop(_ urls: [URL], on shelf: Int) {
        dropped = true
        if shelf == airDropTile { return airDrop(urls) }
        if shelf == pasteTile { return paste(urls) }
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
            if self.pinned {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    if self?.pinned == true { self?.zone.view.flash = nil }
                }
            } else if self.zone.byMouse {
                self.zone.slideToEdge()
                self.zone.hide(after: 1.2)
            } else {
                self.zone.hide(after: 0.7)
            }
        }
    }

    // The shortcut: show the stash and keep it, to drop onto or click a shelf.
    @objc private func toggleShown() {
        if pinned || zone.isShown {
            close()
            return
        }
        pinned = true
        zone.view.onClick = Prefs.clickOpensPick ? { [weak self] tile in self?.activate(tile) } : nil
        zone.show(byMouse: Prefs.nearMouse, key: true)
        zone.view.keyboard = true
        zone.view.hover = 0  // keys start on shelf 1
        refreshMenu()
    }

    // While shown by the shortcut: arrows (and 1–4) pick a shelf, Return opens
    // it in Tandem's pick window, x takes everything off it.
    private func key(_ e: NSEvent) -> Bool {
        guard pinned else { return false }
        let current = zone.view.hover ?? 0
        switch e.keyCode {
        case 123: zone.view.hover = (current + tileCount - 1) % tileCount  // ←
        case 124: zone.view.hover = (current + 1) % tileCount              // →
        case 125: zone.view.hover = (current + 2) % tileCount              // ↓ the row below
        case 126: zone.view.hover = (current + tileCount - 2) % tileCount  // ↑ the row above
        case 36, 76: activate(current + 1)                                 // Return, Enter
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "x": if current < shelfCount { clearShelf(current + 1) }
            case let c? where ("1"..."6").contains(c) && c.count == 1: zone.view.hover = Int(c)! - 1
            default: return false
            }
        }
        return true
    }

    // Return or a click: a shelf opens in the pick window, 5 the AirDrop
    // window, 6 the paste site.
    private func activate(_ tile: Int) {
        switch tile {
        case airDropTile:
            close()
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"))
        case pasteTile:
            close()
            NSWorkspace.shared.open(Paste.site)
        default:
            openPick(tile)
        }
    }

    // Dropped on 5: macOS's AirDrop sheet with these files, devices to pick.
    private func airDrop(_ urls: [URL]) {
        if shareWithAirDrop(urls) {
            finish(airDropTile, "AirDrop…", status: "AirDrop: \(urls.count) item(s)")
        } else {
            finish(airDropTile, "no AirDrop", status: "AirDrop is not available")
        }
    }

    // Also for tandem-stash://airdrop (Tandem's "Send with AirDrop").
    @discardableResult
    private func shareWithAirDrop(_ urls: [URL]) -> Bool {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            return false
        }
        NSApp.activate(ignoringOtherApps: true)  // the sheet needs us in front
        service.perform(withItems: urls)
        return true
    }

    // Dropped on 6: uploaded to paste.xinu.at, the links on the clipboard.
    private func paste(_ urls: [URL]) {
        zone.view.flash = (pasteTile, "uploading…")
        Paste.upload(urls) { [weak self] result in
            switch result {
            case .success(let links):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(links.joined(separator: "\n"), forType: .string)
                self?.finish(pasteTile, links.count == 1 ? "link copied" : "\(links.count) links copied",
                             status: "Uploaded: " + links.joined(separator: " "))
            case .failure(let error):
                self?.finish(pasteTile, "failed", status: "Upload failed: \(error.localizedDescription)")
            }
        }
    }

    // A tile's result, then the zone goes as after a drop on a shelf.
    private func finish(_ tile: Int, _ text: String, status: String) {
        zone.view.flash = (tile, text)
        setStatus(status)
        if pinned {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if self?.zone.view.flash?.shelf == tile { self?.zone.view.flash = nil }
            }
        } else if zone.byMouse {
            zone.slideToEdge()
            zone.hide(after: 1.5)
        } else {
            zone.hide(after: 1.2)
        }
    }

    private func clearShelf(_ shelf: Int) {
        zone.view.flash = (shelf, "clearing…")
        Tandem.clear(shelf: shelf) { [weak self] problem in
            guard let self else { return }
            self.zone.view.counts = Tandem.shelfCounts()
            self.zone.view.flash = (shelf, problem == nil ? "cleared" : "failed")
            self.setStatus(problem.map { "Clearing failed: \($0)" } ?? "Shelf \(shelf) cleared")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                if self?.zone.view.flash?.shelf == shelf { self?.zone.view.flash = nil }
            }
        }
    }

    private func close() {
        pinned = false
        zone.view.keyboard = false
        zone.view.onClick = nil
        zone.hide()
        refreshMenu()
    }

    private func openPick(_ shelf: Int) {
        close()
        if let problem = Tandem.pick(shelf: shelf) { setStatus("Pick window: \(problem)") }
    }

    private func setStatus(_ text: String) { statusLine.title = text }

    private func refreshMenu() {
        enabledItem.state = Prefs.enabled ? .on : .off
        showItem.title = pinned ? "Hide Stash" : "Show Stash"
        if let s = Prefs.shortcut { showItem.title += "  " + s.text }
    }

    @objc private func toggleEnabled() { Prefs.enabled.toggle(); refreshMenu() }

    @objc private func openSettings() {
        if settings == nil {
            settings = SettingsWindow()
            settings?.changed = { [weak self] in self?.settingsChanged() }
        }
        settings?.present()
    }

    private func settingsChanged() {
        // A new size needs a new panel.
        if zone.panel.frame.width != Prefs.zoneSize && !zone.isShown {
            zone.panel.orderOut(nil)
            zone = Zone()
            setUpZone()
        }
        refreshMenu()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
