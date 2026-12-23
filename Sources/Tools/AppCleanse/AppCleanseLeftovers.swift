import Foundation

/// Leftovers that name-matching in `~/Library` can't see: startup files with unrelated names,
/// Terminal shortcuts into the app, and hidden folders in the home folder.
enum AppCleanseLeftovers {
    struct Match {
        let url: URL
        let confidence: AppArtifactConfidence
        let reason: String
        var warning: String? = nil
    }

    // MARK: Startup files

    /// Startup files (`LaunchAgents` / `LaunchDaemons`) that launch something inside `owned`.
    /// One that only mentions the app as an argument may be the user's own script, so it's just a suggestion.
    static func startupFiles(in dirs: [URL], launching owned: [URL]) -> [Match] {
        dirs.flatMap(children).compactMap { file in
            guard file.pathExtension.lowercased() == "plist",
                  !file.lastPathComponent.lowercased().hasPrefix("com.apple."),
                  let plist = NSDictionary(contentsOf: file) as? [String: Any] else { return nil }
            let args = plist["ProgramArguments"] as? [String] ?? []
            guard let program = plist["Program"] as? String ?? args.first else { return nil }
            if let owner = owner(of: program, in: owned) {
                return Match(url: file, confidence: .direct, reason: "Startup file that launches a program in \(owner.lastPathComponent)")
            }
            if let owner = owned.first(where: { o in args.contains { mentions($0, path: o.path) } }) {
                return Match(url: file, confidence: .related, reason: "Startup file that mentions \(owner.lastPathComponent) — may be your own script")
            }
            return nil
        }
    }

    /// True if `text` contains `path` as a whole path, so `/A/Foo.app` isn't found in `/A/Foo.app2`.
    private static func mentions(_ text: String, path: String) -> Bool {
        var rest = text[...]
        while let r = rest.range(of: path) {
            guard let next = rest[r.upperBound...].first else { return true }
            if next == "/" || next == "\"" || next == "'" || next.isWhitespace { return true }
            rest = rest[r.upperBound...]
        }
        return false
    }

    // MARK: Terminal shortcuts

    /// Links in command folders (e.g. `~/.local/bin`) that point into `apps`.
    static func terminalShortcuts(in dirs: [URL], into apps: [URL]) -> [Match] {
        dirs.flatMap(children).compactMap { link in
            guard isLink(link), let owner = owner(of: link.path, in: apps) else { return nil }
            return Match(url: link, confidence: .direct, reason: "Terminal shortcut into \(owner.lastPathComponent)")
        }
    }

    /// The item in `owned` that holds `path`, following links even when the final target no longer exists.
    private static func owner(of path: String, in owned: [URL]) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        var current = URL(fileURLWithPath: path).standardizedFileURL
        for _ in 0..<8 {
            for candidate in [current.path, AppProcessFinder.realPath(current.path)] {
                if let hit = owned.first(where: { o in
                    [o.standardizedFileURL.path, AppProcessFinder.realPath(o.path)].contains { candidate == $0 || candidate.hasPrefix($0 + "/") }
                }) { return hit }
            }
            guard let next = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else { return nil }
            current = URL(fileURLWithPath: next, relativeTo: current.deletingLastPathComponent()).standardizedFileURL
        }
        return nil
    }

    // MARK: Hidden home folders

    /// Hidden names that belong to macOS, the shell or shared credentials, whatever an app is called.
    private static let protectedHiddenNames: Set<String> = [
        "ssh", "gnupg", "config", "cache", "local", "trash", "git", "gitconfig", "bash", "zsh", "sh", "profile",
        "aws", "kube", "netrc", "npm", "cups", "ds_store", "bin", "share", "state", "homebrew"
    ]

    /// `~/.appname` and per-app folders in `~/.local/share`, `~/.local/state` and `~/.cache`.
    /// Always suggestions: command-line tools use these too, and they can hold real work.
    static func hiddenFolders(
        home: URL,
        profile: AppCleanseEngine.MatchProfile,
        belongsToOtherApp: (String) -> Bool
    ) -> [Match] {
        var wanted = profile.exactIdentifiers
        for name in profile.exactNames where name.count >= 3 {
            wanted.insert(name)
            wanted.insert(name.replacingOccurrences(of: " ", with: "-"))
            wanted.insert(name.replacingOccurrences(of: " ", with: "_"))
        }
        wanted.subtract(protectedHiddenNames)

        var candidates = children(of: home).compactMap { url -> (URL, String)? in
            let name = url.lastPathComponent
            return name.hasPrefix(".") ? (url, String(name.dropFirst())) : nil
        }
        for sub in [".local/share", ".local/state", ".cache"] {
            candidates += children(of: home.appendingPathComponent(sub)).map { ($0, $0.lastPathComponent) }
        }
        return candidates.compactMap { url, name in
            let lower = name.lowercased()
            let stem = (lower as NSString).deletingPathExtension
            guard wanted.contains(lower) || wanted.contains(stem), !belongsToOtherApp(name) else { return nil }
            return Match(
                url: url,
                confidence: .related,
                reason: "Hidden item with the app's name — command-line tools may use it too",
                warning: contentWarning(for: url)
            )
        }
    }

    /// Looks a few levels down for things that would hurt to lose.
    static func contentWarning(for folder: URL) -> String? {
        guard !isLink(folder),
              let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        var hasGit = false, hasKeys = false, visited = 0
        for case let url as URL in walker {
            visited += 1
            if visited > 50_000 || (hasGit && hasKeys) { break }
            if walker.level >= 6 { walker.skipDescendants() }
            let name = url.lastPathComponent.lowercased()
            if name == ".git" {
                hasGit = true
                walker.skipDescendants()
            } else if name == "node_modules" || name == ".build" {
                walker.skipDescendants()
            } else if ["pem", "p12", "key"].contains(url.pathExtension.lowercased())
                        || ["id_rsa", "id_ed25519", "auth.json", ".env"].contains(name)
                        || ["credential", "keypair", "secret"].contains(where: name.contains) {
                hasKeys = true
            }
        }
        switch (hasGit, hasKeys) {
        case (true, true): return "Contains code projects and sign-in keys. Check for unsaved work first."
        case (true, false): return "Contains code projects. Check for unsaved work first."
        case (false, true): return "Contains sign-in details or keys."
        case (false, false): return nil
        }
    }

    // MARK: Helpers

    /// Direct children, hidden ones included.
    private static func children(of dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().map { dir.appendingPathComponent($0) }
    }

    static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}
