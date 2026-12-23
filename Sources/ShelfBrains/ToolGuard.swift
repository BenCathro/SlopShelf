import Foundation
import ShelfCore

/// macOS counts a personal tool as part of Slop Shelf, so anything allowed for the shelf would be allowed for every tool.
/// This starts each one with those things blocked, using macOS's own sandbox. Only the shelf can lift a block, while the tool runs.
/// It limits what a tool reaches through Slop Shelf. It doesn't make code from a stranger safe to run.
struct ToolGuard {
    static let program = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    /// Everything else, such as Full Disk Access, is never available to a personal tool.
    static let askable: [ShelfPermissionKind] = [.microphone, .screenRecording, .automation, .filesAndFolders]

    /// Different at each launch and never told to the tool, so nothing it finds or saves can lift a block.
    private let secret = UUID().uuidString
    let dataFolder: URL, codeFolder: URL, home: URL
    var permissionFile: URL { Self.permissionFile(for: dataFolder) }

    init(dataFolder: URL, codeFolder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.dataFolder = dataFolder
        self.codeFolder = codeFolder
        self.home = home
    }

    /// The folders macOS itself asks about.
    private var askedFolders: [String] {
        ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"].map { path(home.appendingPathComponent($0)) } + ["/Volumes"]
    }

    var rules: String {
        func subpaths(_ list: [String]) -> String { list.map { "(subpath \(quoted($0)))" }.joined(separator: " ") }
        let library = home.appendingPathComponent("Library")
        let personal = [
            "Accounts", "Application Support/AddressBook", "Application Support/CallHistoryDB", "Application Support/com.apple.TCC", "Application Support/MobileSync",
            "Biome", "Calendars", "Containers", "Cookies", "Group Containers", "HomeKit", "HTTPStorages", "IdentityServices", "Mail", "Messages",
            "Metadata/CoreSpotlight", "PersonalizationPortrait", "Reminders", "Safari", "Suggestions", "WebKit"
        ].map { path(library.appendingPathComponent($0)) } + [path(home.appendingPathComponent(".Trash"))]
        let shelfNames = ["SlopShelf", "SlopShelf Trial"]
        let shelfData = Set(shelfNames.map { path(library.appendingPathComponent("Application Support/\($0)")) } + [path(ShelfPaths.support)]).sorted()
        let shelfPrograms = shelfNames.map { path(library.appendingPathComponent("Caches/\($0)")) }
            + ["/Applications", path(home.appendingPathComponent("Applications"))] + (Bundle.main.bundlePath.hasSuffix(".app") ? [path(Bundle.main.bundleURL)] : [])
        // The last rule that matches wins
        return """
        (version 1)
        (allow default)
        (deny generic-issue-extension file-issue-extension mach-issue-extension iokit-issue-extension)
        (deny device-camera)
        (deny device-microphone (require-not (extension \(name(.microphone)))))
        (deny appleevent-send (require-not (extension \(name(.automation)))))
        (deny mach-lookup (require-all (global-name "com.apple.replayd" "com.apple.windowserver.active") (require-not (extension \(name(.screenRecording))))))
        (deny file-read* file-write* \(subpaths(askedFolders + personal)))
        (deny file-read* file-write* (regex #"\\.photoslibrary(/|$)"))
        (allow file-read* file-write* (extension \(name(.filesAndFolders))))
        (deny file-read* file-write* \(subpaths(shelfData)))
        (deny file-write* \(subpaths(shelfPrograms)))
        (deny file-write* (regex #"/Library/Preferences/local\\.slopshelf"))
        (allow file-read* (subpath \(quoted(path(codeFolder)))))
        (allow file-read* file-write* (subpath \(quoted(path(dataFolder)))))
        (deny file-read* file-write* (literal \(quoted(path(permissionFile)))))
        """
    }

    /// Sent to the tool to lift one block.
    func tokens(for kind: ShelfPermissionKind) -> [String] {
        if kind == .filesAndFolders { return askedFolders.compactMap(token(forFile:)) }
        return Self.issue.map { [$0(unquoted(name(kind)), 0)].compactMap(Self.take) } ?? []
    }
    /// For a file or folder the user dropped on the tool or chose for it.
    func token(forFile path: String) -> String? { Self.take(Self.issueFile?(unquoted(name(.filesAndFolders)), path, 0)) }

    /// False if macOS ever stops applying the rules.
    static func isGuarded(_ pid: Int32) -> Bool { check.map { $0(pid, "device-camera", 0) == 1 } ?? false }

    private func name(_ kind: ShelfPermissionKind) -> String { "\"slopshelf.\(kind.rawValue).\(secret)\"" }
    private func unquoted(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "") }
    private func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    /// The sandbox compares real locations, so follow links such as /tmp, even when the last part doesn't exist yet.
    private func path(_ url: URL) -> String {
        if let real = realpath(url.path, nil) { defer { free(real) }; return String(cString: real) }
        let parent = url.deletingLastPathComponent()
        return parent.path == url.path || url.path == "/" ? url.path : (path(parent) as NSString).appendingPathComponent(url.lastPathComponent)
    }

    // Used by Apple's own apps and by browsers, but not described in Apple's public documentation
    private typealias Issue = @convention(c) (UnsafePointer<CChar>, UInt32) -> UnsafeMutablePointer<CChar>?
    private typealias IssueFile = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UInt32) -> UnsafeMutablePointer<CChar>?
    private typealias Check = @convention(c) (Int32, UnsafePointer<CChar>, Int32) -> Int32
    private static let issue = find("sandbox_extension_issue_generic", as: Issue.self)
    private static let issueFile = find("sandbox_extension_issue_file", as: IssueFile.self)
    private static let check = find("sandbox_check", as: Check.self)
    private static func find<T>(_ name: String, as: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) } }
    private static func take(_ s: UnsafeMutablePointer<CChar>?) -> String? {
        guard let s else { return nil }
        defer { free(s) }
        return String(cString: s)
    }

    static func permissionFile(for dataFolder: URL) -> URL {
        dataFolder.deletingLastPathComponent().appendingPathComponent(dataFolder.lastPathComponent + permissionSuffix)
    }
    static let permissionSuffix = ".permissions.json"
}

/// What the user has decided for one tool. Kept beside its data folder, where the tool can't reach it.
struct ToolChoices: Codable, Equatable {
    var allowed: Set<ShelfPermissionKind> = []
    var refused: Set<ShelfPermissionKind> = []
    /// Files and folders the user has given it, newest last, so it can still use them after a restart.
    var given: [String] = []

    static func load(_ file: URL) -> ToolChoices { (try? JSONDecoder().decode(ToolChoices.self, from: Data(contentsOf: file))) ?? .init() }
    func save(_ file: URL) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
        } catch { shelfLog("Couldn't save a tool's permissions: \(error.localizedDescription)", category: "Brains") }
    }
    mutating func give(_ paths: [String]) {
        given.removeAll(where: paths.contains)
        given = Array((given + paths).suffix(1000))
    }
}
