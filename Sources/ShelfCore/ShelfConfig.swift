import Foundation

/// Central configuration for Slop Shelf.
/// Update `githubRepo`, `toolsRegistryURL`, and `feedbackEndpoint` once your repos are created.
public enum ShelfConfig {
    public static let appName = "Slop Shelf"
    public static let appMaturity: ShelfMaturity = .beta
    /// True only in the separate test app written by `scripts/trial.sh`.
    public static let isTrial = Bundle.main.object(forInfoDictionaryKey: "ShelfTrial") as? Bool ?? false
    /// The way back to the earlier built-in tools, which run inside the shelf. Goes once the new ones have been agreed:
    /// `defaults write local.slopshelf.app shelf.useOldTools -bool true`, then reopen.
    public static let usesOldTools = !isTrial && UserDefaults.standard.bool(forKey: "shelf.useOldTools")
    public static let bundleIdentifier = "local.slopshelf.app"

    /// Main app repository for Releases (auto-updates) and Issues (1-click feedback).
    public static var githubRepo: String {
        UserDefaults.standard.string(forKey: "shelf.githubRepo") ?? "BenCathro/SlopShelf"
    }

    /// JSON catalog of GitHub-installable drop-in tools (Option C).
    public static var toolsRegistryURL: URL {
        if let custom = UserDefaults.standard.string(forKey: "shelf.toolsRegistryURL"),
           let url = URL(string: custom) {
            return url
        }
        return URL(string: "https://raw.githubusercontent.com/BenCathro/SlopShelf/main/registry.json")!
    }

    /// Cloudflare Worker URL for zero-login 1-click GitHub Issue filing (see infra/feedback-worker).
    /// When nil, Slop Shelf falls back to opening a pre-filled GitHub Issue URL in the user's browser.
    public static var feedbackEndpoint: URL? {
        if let custom = UserDefaults.standard.string(forKey: "shelf.feedbackEndpoint"),
           !custom.isEmpty,
           let url = URL(string: custom) {
            return url
        }
        return URL(string: "https://slopshelf-feedback.lop--helf.workers.dev")
    }

    /// Base URL for the Slop Shelf Cloudflare Worker (feedback issues, tool PR submissions, and private-repo tool issue queries).
    public static var workerBaseURL: URL? {
        guard let ep = feedbackEndpoint else { return nil }
        var comps = URLComponents(url: ep, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        return comps?.url
    }

    public static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0-dev"
    }

    public static var buildNumber: String? {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty,
              build != appVersion else { return nil }
        return build
    }

    public static var displayVersion: String {
        if let build = buildNumber {
            return "\(appVersion) (\(build))"
        }
        return appVersion
    }
}

/// Standard filesystem locations for Slop Shelf.
public enum ShelfPaths {
    public static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // The separate trial build keeps its own data so it can't disturb the everyday shelf
        let name = ShelfConfig.isTrial ? "SlopShelf Trial" : "SlopShelf"
        let dir = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Legacy VidRippa / YT Grab support folder so existing users don't have to re-download ~150 MB of binaries.
    public static let legacyYTGrabBin: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YT Grab/bin", isDirectory: true)
    }()

    public static let bin: URL = {
        if let override = ProcessInfo.processInfo.environment["SLOPSHELF_BIN"]
            ?? ProcessInfo.processInfo.environment["YTGRAB_BIN"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let dir = support.appendingPathComponent("bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static let dropInTools: URL = {
        let dir = support.appendingPathComponent("Tools", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Staging folder for tools currently being built or updated via Sloppr ("Slop In Progress").
    public static let draftTools: URL = {
        let dir = support.appendingPathComponent("Drafts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Timestamped pre-edit rollback snapshots for drop-in tools (`History/<tool-id>/<timestamp>/`).
    public static let toolHistory: URL = {
        let dir = support.appendingPathComponent("History", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static var logFile: URL { support.appendingPathComponent("slopshelf.log") }
    public static var rotatedLogFile: URL { support.appendingPathComponent("slopshelf.1.log") }

    /// Resolves a managed binary, falling back to legacy `YT Grab/bin` if already installed there.
    public static func binary(_ name: String) -> URL {
        let primary = bin.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: primary.path) {
            return primary
        }
        let legacy = legacyYTGrabBin.appendingPathComponent(name)
        if FileManager.default.isExecutableFile(atPath: legacy.path) {
            return legacy
        }
        return primary
    }

    /// Always returns the canonical SlopShelf bin destination (for installs/updates).
    public static func installBinary(_ name: String) -> URL {
        bin.appendingPathComponent(name)
    }
}

/// Namespaced UserDefaults wrapper so each tool's preferences stay isolated.
public struct ShelfStore: Sendable {
    public let prefix: String

    public init(toolID: String) {
        self.prefix = "tool.\(toolID)."
    }

    private func key(_ k: String) -> String { prefix + k }

    public func string(_ k: String, legacyKey: String? = nil) -> String? {
        let d = UserDefaults.standard
        if let v = d.string(forKey: key(k)) { return v }
        if let legacyKey, let v = d.string(forKey: legacyKey) { return v }
        return nil
    }

    public func set(_ value: String?, for k: String) {
        UserDefaults.standard.set(value, forKey: key(k))
    }

    public func bool(_ k: String, default defaultValue: Bool = false, legacyKey: String? = nil) -> Bool {
        let d = UserDefaults.standard
        if let v = d.object(forKey: key(k)) as? Bool { return v }
        if let legacyKey, let v = d.object(forKey: legacyKey) as? Bool { return v }
        return defaultValue
    }

    public func set(_ value: Bool, for k: String) {
        UserDefaults.standard.set(value, forKey: key(k))
    }

    public func integer(_ k: String, default defaultValue: Int = 0, legacyKey: String? = nil) -> Int {
        let d = UserDefaults.standard
        if let v = d.object(forKey: key(k)) as? Int { return v }
        if let legacyKey, let v = d.object(forKey: legacyKey) as? Int { return v }
        return defaultValue
    }

    public func set(_ value: Int, for k: String) {
        UserDefaults.standard.set(value, forKey: key(k))
    }
}

/// Numeric version comparison avoiding substring false-negatives (e.g. "7.1.1" vs "7.1" or "2026.12.10" vs "2026.12.1").
public enum ShelfVersion {
    /// Normalizes version strings like "v2.1.4-beta" or "2026.03.05" into numeric segments.
    public static func components(_ raw: String) -> [Int] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        // Keep only the leading numeric-and-dot version prefix
        let prefix = s.prefix { $0.isNumber || $0 == "." }
        return prefix.split(separator: ".").compactMap { Int($0) }
    }

    /// Returns true if `candidate` is strictly newer than `current`.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let c = components(candidate)
        let h = components(current)
        guard !c.isEmpty, !h.isEmpty else {
            return candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                != current.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let count = max(c.count, h.count)
        for i in 0..<count {
            let cv = i < c.count ? c[i] : 0
            let hv = i < h.count ? h[i] : 0
            if cv != hv { return cv > hv }
        }
        return false
    }
}

public struct ShelfError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
