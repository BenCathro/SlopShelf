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

    public func installAvailableUpdate() async {
        guard let release = availableUpdate, !updating else { return }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        updating = true
        statusKind = .info
        statusText = "Downloading Slop Shelf \(release.version)…"

        do {
            let zipFile = try await DependencyManager.download(release.zipURL.absoluteString, label: "Slop Shelf") { [weak self] _, got, total in
                Task { @MainActor in
                    if total > 0 {
                        let pct = Int((Double(got) / Double(total)) * 100)
                        self?.statusText = "Downloading update… \(pct)%"
                    }
                }
            }
            let fm = FileManager.default
            let extractDir = fm.temporaryDirectory.appendingPathComponent("slopshelf-update-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            statusText = "Unpacking update…"
            try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", zipFile.path, extractDir.path], logCategory: "Updater")
            try? fm.removeItem(at: zipFile)

            let contents = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            guard let newApp = contents.first(where: { $0.pathExtension == "app" }) else {
                try? fm.removeItem(at: extractDir)
                throw ShelfError("Update archive didn't contain an .app bundle.")
            }

            let targetApp = Bundle.main.bundleURL
            let pid = ProcessInfo.processInfo.processIdentifier

            // Hand off swap + relaunch to a tiny detached shell script so the current process can exit cleanly first.
            let script = """
            #!/bin/sh
            while kill -0 \(pid) 2>/dev/null; do sleep 0.1; done
            rm -rf "$1" && mv "$2" "$1" && open "$1"
            rm -rf "$3" "$0"
            """
            let scriptURL = fm.temporaryDirectory.appendingPathComponent("slopshelf-relaunch-\(UUID().uuidString).sh")
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = [scriptURL.path, targetApp.path, newApp.path, extractDir.path]
            try helper.run()

            statusText = "Restarting…"
            NSApp.terminate(nil)
        } catch {
            updating = false
            statusKind = .error
            statusText = "Update failed: \(error.localizedDescription)"
            shelfLog("Self-update failed: \(error.localizedDescription)", category: "Updater")
        }
    }
}
