import AppKit
import Foundation

public struct AppReleaseInfo: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let zipURL: URL
    public let htmlURL: URL
}

/// Self-updater backed by GitHub Releases.
/// Downloading via URLSession avoids attaching `com.apple.quarantine`, so friends don't repeat Gatekeeper prompts after first install.
@MainActor
public final class AppUpdater: ObservableObject {
    public enum StatusKind: Equatable, Sendable {
        case info
        case success
        case warning
        case error
    }

    @Published public var availableUpdate: AppReleaseInfo?
    @Published public var checking = false
    @Published public var updating = false
    @Published public var statusText = ""
    @Published public var statusKind: StatusKind = .info

    public init() {}

    public func clearStatus() {
        statusText = ""
        statusKind = .info
    }

    public func dismissAvailableUpdate() {
        availableUpdate = nil
        if statusKind == .info && !updating {
            clearStatus()
        }
    }

    public func checkForUpdates(silent: Bool = false) async {
        guard !checking, !updating else { return }
        checking = true
        defer { checking = false }

        do {
            guard let url = URL(string: "https://api.github.com/repos/\(ShelfConfig.githubRepo)/releases/latest") else { return }
            var req = URLRequest(url: url)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("SlopShelf/\(ShelfConfig.appVersion)", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await DependencyManager.quickSession.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                if !silent {
                    statusKind = .warning
                    statusText = "No releases published yet (HTTP \(http.statusCode))."
                }
                return
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else { return }
            let cleanVersion = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            guard ShelfVersion.isNewer(cleanVersion, than: ShelfConfig.appVersion) else {
                availableUpdate = nil
                if !silent {
                    statusKind = .success
                    statusText = "You're on the latest version (\(ShelfConfig.appVersion))."
                }
                return
            }
            let assets = json["assets"] as? [[String: Any]] ?? []
            guard let zipAsset = assets.first(where: { ($0["name"] as? String ?? "").hasSuffix(".zip") }),
                  let dlStr = zipAsset["browser_download_url"] as? String,
                  let dlURL = URL(string: dlStr) else {
                if !silent {
                    statusKind = .warning
                    statusText = "Update \(cleanVersion) found on GitHub (no .zip asset)."
                }
                return
            }
            let htmlURL = URL(string: json["html_url"] as? String ?? "https://github.com/\(ShelfConfig.githubRepo)/releases")!
            let notes = json["body"] as? String ?? ""
            availableUpdate = AppReleaseInfo(version: cleanVersion, notes: notes, zipURL: dlURL, htmlURL: htmlURL)
            statusKind = .info
            statusText = "Slop Shelf \(cleanVersion) is available."
        } catch {
            shelfLog("Update check failed: \(error.localizedDescription)", category: "Updater")
            if !silent {
                statusKind = .error
                statusText = "Couldn't check for updates right now."
            }
        }
    }

    private nonisolated static let unpackPrefix = "slopshelf-update-"

    /// Waits for the app (pid `$4`) to quit, swaps in the new version and reopens with `$5`.
    /// It only ever moves things: the old app stays until the new one is in place, and is put back if that fails.
    /// `$1` installed app, `$2` new app, `$3` unpack folder (cleared at the next launch by `cleanUpLeftovers`).
    nonisolated static let relaunchScript = """
    #!/bin/sh
    while kill -0 "$4" 2>/dev/null; do sleep 0.1; done
    old="$(dirname "$1")/.$(basename "$1").previous"
    [ -e "$old" ] && mv "$old" "$3/older.app"
    if mv "$1" "$old"; then
      if mv "$2" "$1"; then
        mv "$old" "$3/previous.app"
      else
        [ -e "$1" ] && mv "$1" "$3/incomplete.app"
        mv "$old" "$1"
      fi
    fi
    "$5" "$1"
    rm -f "$0"
    """

    /// Clears unpacked updates left by earlier installs.
    public nonisolated static func cleanUpLeftovers(in folder: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent.hasPrefix(unpackPrefix) {
            try? fm.removeItem(at: item)
        }
    }

    public func installAvailableUpdate() async {
        guard let release = availableUpdate, !updating else { return }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        updating = true
        statusKind = .info
        statusText = "Downloading Slop Shelf \(release.version)…"

        let fm = FileManager.default
        var leftovers: [URL] = []
        defer { leftovers.forEach { try? fm.removeItem(at: $0) } }
        do {
            let zipFile = try await DependencyManager.download(release.zipURL.absoluteString, label: "Slop Shelf") { [weak self] _, got, total in
                Task { @MainActor in
                    if total > 0 {
                        let pct = Int((Double(got) / Double(total)) * 100)
                        self?.statusText = "Downloading update… \(pct)%"
                    }
                }
            }
            leftovers.append(zipFile)
            let extractDir = fm.temporaryDirectory.appendingPathComponent("\(Self.unpackPrefix)\(UUID().uuidString)", isDirectory: true)
            leftovers.append(extractDir)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            statusText = "Unpacking update…"
            try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zipFile.path, extractDir.path], logCategory: "Updater")

            let contents = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            guard let newApp = contents.first(where: { $0.pathExtension == "app" }) else {
                throw ShelfError("Update archive didn't contain an .app bundle.")
            }

            let targetApp = Bundle.main.bundleURL
            let pid = ProcessInfo.processInfo.processIdentifier

            // Hand off swap + relaunch to a tiny detached shell script so the current process can exit cleanly first.
            let scriptURL = fm.temporaryDirectory.appendingPathComponent("slopshelf-relaunch-\(UUID().uuidString).sh")
            leftovers.append(scriptURL)
            try Self.relaunchScript.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = [scriptURL.path, targetApp.path, newApp.path, extractDir.path, "\(pid)", "/usr/bin/open"]
            try helper.run()

            statusText = "Restarting…"
            NSApp.terminate(nil)

            // Only reached if the user chose to keep running, so call off the swap.
            helper.terminate()
            updating = false
            statusKind = .warning
            statusText = "Update not installed because Slop Shelf is still busy. Try again when it has finished."
        } catch {
            updating = false
            statusKind = .error
            statusText = "Update failed: \(error.localizedDescription)"
            shelfLog("Self-update failed: \(error.localizedDescription)", category: "Updater")
        }
    }
}
