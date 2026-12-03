import Foundation
import Observation

/// Where the cheatsheet panel opens. The shelf and the panel close each other, so both can use the bottom edge.
enum CheatsheetPosition: String, CaseIterable, Identifiable {
    case bottom, aboveShelf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bottom: "Bottom of the screen"
        case .aboveShelf: "Above the shelf"
        }
    }
}

@Observable
final class Preferences {
    static let shared = Preferences()

    static let defaultExcludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "org.keepassxc.keepassxc",
        "com.dashlane.dashlanephonefinal",
    ]

    /// 0 means keep forever.
    var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: Keys.retentionDays) }
    }

    var excludedBundleIDs: [String] {
        didSet { defaults.set(excludedBundleIDs, forKey: Keys.excludedBundleIDs) }
    }

    var isCapturePaused: Bool {
        didSet { defaults.set(isCapturePaused, forKey: Keys.isCapturePaused) }
    }

    /// Absolute path to bun, deno or node. Empty means auto-detect.
    var scriptRuntimePath: String {
        didSet { defaults.set(scriptRuntimePath, forKey: Keys.scriptRuntimePath) }
    }

    /// Global shortcut that opens the shelf.
    var shelfShortcut: Shortcut {
        didSet { defaults.set(try? JSONEncoder().encode(shelfShortcut), forKey: Keys.shelfShortcut) }
    }

    /// Global shortcut that opens the cheatsheet panel.
    var cheatsheetShortcut: Shortcut {
        didSet { defaults.set(try? JSONEncoder().encode(cheatsheetShortcut), forKey: Keys.cheatsheetShortcut) }
    }

    var cheatsheetPosition: CheatsheetPosition {
        didSet { defaults.set(cheatsheetPosition.rawValue, forKey: Keys.cheatsheetPosition) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.retentionDays: 30,
            Keys.excludedBundleIDs: Self.defaultExcludedBundleIDs,
            Keys.isCapturePaused: false,
            Keys.scriptRuntimePath: "",
        ])
        retentionDays = defaults.integer(forKey: Keys.retentionDays)
        excludedBundleIDs = defaults.stringArray(forKey: Keys.excludedBundleIDs) ?? Self.defaultExcludedBundleIDs
        isCapturePaused = defaults.bool(forKey: Keys.isCapturePaused)
        scriptRuntimePath = defaults.string(forKey: Keys.scriptRuntimePath) ?? ""
        shelfShortcut = defaults.data(forKey: Keys.shelfShortcut)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
            .flatMap { $0.isValid ? $0 : nil } ?? .shelfDefault
        cheatsheetShortcut = defaults.data(forKey: Keys.cheatsheetShortcut)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
            .flatMap { $0.isValid ? $0 : nil } ?? .cheatsheetDefault
        cheatsheetPosition = defaults.string(forKey: Keys.cheatsheetPosition).flatMap(CheatsheetPosition.init) ?? .bottom
    }

    private enum Keys {
        static let retentionDays = "retentionDays"
        static let excludedBundleIDs = "excludedBundleIDs"
        static let isCapturePaused = "isCapturePaused"
        static let scriptRuntimePath = "scriptRuntimePath"
        static let shelfShortcut = "shelfShortcut"
        static let cheatsheetShortcut = "cheatsheetShortcut"
        static let cheatsheetPosition = "cheatsheetPosition"
    }
}

enum AppPaths {
    /// Launch with `--args -ClipShelfSupportDirectory <path>` to keep test runs away from real history.
    static var supportDirectory: URL {
        let dir: URL
        if let override = UserDefaults.standard.string(forKey: "ClipShelfSupportDirectory"), !override.isEmpty {
            dir = URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            dir = base.appendingPathComponent("ClipShelf", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var scriptsDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("Scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var cheatsheetsDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("Cheatsheets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var storeURL: URL { supportDirectory.appendingPathComponent("History.store") }
}
