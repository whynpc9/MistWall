import AppKit
import ColorSync
import WallpaperCore

enum Source: Equatable, Codable {
    case sample
    case file(URL)

    var url: URL {
        switch self {
        case .sample: (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appending(path: "Dusk.mp4")
        case .file(let url): url
        }
    }

    var label: String {
        switch self {
        case .sample: "暮色湖光"
        case .file(let url): url.lastPathComponent
        }
    }
}

struct Assignment: Equatable, Codable {
    var source: Source
    var sizing = Sizing.fill
    var paused = false
    var proxy: UUID?
    var useProxy = false

    /// The movie and its cached copy travel together. Framing and pause are local to the display.
    func placed(on destination: Assignment?) -> Assignment {
        var result = self
        result.sizing = destination?.sizing ?? .fill
        result.paused = destination?.paused ?? false
        return result
    }
}

struct Settings: Equatable, Codable {
    var assignments: [String: Assignment] = [:]
    var pauseWhenCovered = true
    var pauseOnLowPower = true
    var pauseOnBattery = false
    var allPaused = false
    // Maps hardware identities to the original assignment keys, including v0.1 UUIDs.
    var screenKeys: [String: String]?
    var ambiguousHardware: Set<String>?

    init(assignments: [String: Assignment] = [:], pauseWhenCovered: Bool = true,
         pauseOnLowPower: Bool = true, pauseOnBattery: Bool = false, allPaused: Bool = false,
         screenKeys: [String: String]? = nil, ambiguousHardware: Set<String>? = nil) {
        self.assignments = assignments
        self.pauseWhenCovered = pauseWhenCovered
        self.pauseOnLowPower = pauseOnLowPower
        self.pauseOnBattery = pauseOnBattery
        self.allPaused = allPaused
        self.screenKeys = screenKeys
        self.ambiguousHardware = ambiguousHardware
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assignments = try c.decodeIfPresent([String: Assignment].self, forKey: .assignments) ?? [:]
        pauseWhenCovered = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered) ?? true
        pauseOnLowPower = try c.decodeIfPresent(Bool.self, forKey: .pauseOnLowPower) ?? true
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        allPaused = try c.decodeIfPresent(Bool.self, forKey: .allPaused) ?? false
        screenKeys = try c.decodeIfPresent([String: String].self, forKey: .screenKeys)
        ambiguousHardware = try c.decodeIfPresent(Set<String>.self, forKey: .ambiguousHardware)
    }

    mutating func bind(_ screens: [Monitor]) -> [Monitor] {
        var bindings = screenKeys ?? [:]
        let counts = Dictionary(grouping: screens.compactMap(\.hardwareID), by: { $0 })
        // Some docks duplicate the EDID. Do not promote a duplicate serial to a unique identity
        // simply because one of the two displays has been unplugged.
        var ambiguous = ambiguousHardware ?? []
        for (key, values) in counts where values.count > 1 {
            ambiguous.insert(key)
            bindings[key] = nil
        }
        if !ambiguous.isEmpty { ambiguousHardware = ambiguous }
        // Reserve even disconnected monitors' keys. A reused port must not overwrite their settings.
        let reserved = Set(bindings.values)
        var used: Set<String> = []
        let matched = screens.map { input -> Monitor in
            var screen = input
            let key = screen.hardwareID.flatMap { ambiguous.contains($0) ? nil : $0 }
            let known = key.flatMap { bindings[$0] }
            var candidate = known ?? screen.id
            if used.contains(candidate) || (known == nil && reserved.contains(candidate)) {
                candidate = key ?? "display-\(screen.id)"
                while used.contains(candidate) || reserved.contains(candidate) { candidate += "-" }
            }
            used.insert(candidate)
            if let key { bindings[key] = candidate }
            screen.id = candidate
            return screen
        }
        screenKeys = bindings.isEmpty ? nil : bindings
        return matched
    }
}

struct SettingsFiles {
    let root: URL
    var settingsURL: URL { root.appending(path: "settings.json") }
    var copies: URL { root.appending(path: "Copies", directoryHint: .isDirectory) }

    func load() throws -> Settings {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return .init() }
        return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: settingsURL))
    }

    func save(_ settings: Settings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: settingsURL, options: .atomic)
    }

    func copyURL(_ id: UUID) -> URL { copies.appending(path: id.uuidString + ".mov") }

    func removeCopy(_ id: UUID?) {
        if let id { try? FileManager.default.removeItem(at: copyURL(id)) }
    }

    // Recover space after an interrupted export, preserving assignments for unplugged screens.
    func removeAbandonedCopies(keeping settings: Settings) {
        let inUse = Set(settings.assignments.values.compactMap(\.proxy))
        let urls = try? FileManager.default.contentsOfDirectory(at: copies,
                                                               includingPropertiesForKeys: [.isRegularFileKey])
        for url in urls ?? [] where url.pathExtension == "mov" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  !inUse.contains(id),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            removeCopy(id)
        }
    }

    func resolve(_ assignment: inout Assignment) -> URL {
        if let id = assignment.proxy {
            let url = copyURL(id)
            if FileManager.default.isReadableFile(atPath: url.path) {
                if assignment.useProxy { return url }
            } else {
                assignment.proxy = nil
                assignment.useProxy = false
            }
        }
        return assignment.source.url
    }
}

struct Monitor: Identifiable, Equatable {
    var id: String
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect
    let pixels: CGSize
    let builtIn: Bool
    var hardwareID: String?
    var isMain = false

    init(id: String, name: String, frame: CGRect, visibleFrame: CGRect? = nil, pixels: CGSize,
         builtIn: Bool, hardwareID: String? = nil, isMain: Bool = false) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.pixels = pixels
        self.builtIn = builtIn
        self.hardwareID = hardwareID
        self.isMain = isMain
    }

    static func hardwareKey(vendor: UInt32, model: UInt32, serial: UInt32) -> String? {
        guard vendor != 0, model != 0 else { return nil }
        if serial != 0 && serial != UInt32.max { return "panel-\(vendor)-\(model)-\(serial)" }
        // Portable displays may advertise no serial at all. Bind by model only while unambiguous.
        return "model-\(vendor)-\(model)"
    }

    @MainActor static func connected(knownKeys: Set<String> = []) -> [Monitor] {
        let screens = NSScreen.screens
        let ids = screens.map { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
        let keys = ids.map { id -> String in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display-\(id)" }
            return CFUUIDCreateString(nil, uuid) as String
        }
        return screens.indices.map { i in
            let screen = screens[i]
            let id = ids[i]
            let size = screen.convertRectToBacking(CGRect(origin: .zero, size: screen.frame.size)).size
            let hardware = hardwareKey(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                                       serial: CGDisplaySerialNumber(id))
            return Monitor(id: uniqueKey(keys[i], among: keys, display: id, knownKeys: knownKeys),
                           name: screen.localizedName, frame: screen.frame, visibleFrame: screen.visibleFrame,
                           pixels: size, builtIn: CGDisplayIsBuiltin(id) != 0, hardwareID: hardware,
                           isMain: CGDisplayIsMain(id) != 0)
        }
    }

    // Some identical displays expose the same EDID. Never let them share one live player.
    static func uniqueKey(_ key: String, among keys: [String], display: UInt32, knownKeys: Set<String> = []) -> String {
        let variant = "\(key)-\(display)"
        // Keep the same assignment when one of a pair of indistinguishable displays is unplugged.
        return knownKeys.contains(variant) || keys.filter { $0 == key }.count > 1 ? variant : key
    }
}
