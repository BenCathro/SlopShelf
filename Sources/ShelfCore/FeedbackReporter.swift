import AppKit
import Foundation

public enum FeedbackCategory: String, CaseIterable, Identifiable, Sendable {
    case bug = "bug"
    case enhancement = "enhancement"
    case toolRequest = "tool-request"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .bug: return "Bug"
        case .enhancement: return "Idea"
        case .toolRequest: return "Tool Request"
        }
    }
}

public struct FeedbackSubmissionResult: Sendable {
    public let openedInBrowser: Bool
    public let issueURL: URL?

    /// Link to the issue just created, e.g. "View issue #12". Nil when the browser already opened it.
    public var issueLink: ShelfLink? {
        guard !openedInBrowser, let issueURL else { return nil }
        let number = Int(issueURL.lastPathComponent).map { " #\($0)" } ?? ""
        return ShelfLink("View issue\(number) on GitHub", url: issueURL)
    }
}

/// Builds sanitized diagnostic reports and sends them straight to GitHub Issues
/// (via optional Cloudflare Worker for zero-login 1-click filing, or pre-filled GitHub Issue URL).
@MainActor
public enum FeedbackReporter {
    public static func systemDiagnostics(enabledTools: [String]) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let chip = hardwareModel()
        let screens = NSScreen.screens.enumerated().map { i, s in
            let notch = s.safeAreaInsets.top > 0 ? "notch (\(Int(s.safeAreaInsets.top))pt)" : "no notch"
            return "Display \(i + 1): \(Int(s.frame.width))×\(Int(s.frame.height)) @\(Int(s.backingScaleFactor))x, \(notch)"
        }.joined(separator: "\n")

        return """
        - **Slop Shelf:** \(ShelfConfig.appVersion)
        - **macOS:** \(os)
        - **Hardware:** \(chip)
        - **Enabled Tools:** \(enabledTools.isEmpty ? "none" : enabledTools.joined(separator: ", "))
        - **Displays:**
        \(screens.split(separator: "\n").map { "  - \($0)" }.joined(separator: "\n"))
        """
    }

    public static func buildIssueBody(
        message: String,
        includeDiagnostics: Bool,
        enabledTools: [String]
    ) -> String {
        var parts: [String] = []
        let trimmed = ShelfLogger.redactForSharing(message).trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(trimmed.isEmpty ? "_Describe what happened or what you'd like to see:_" : trimmed)

        if includeDiagnostics {
            parts.append("### Environment\n" + systemDiagnostics(enabledTools: enabledTools))
            let tail = ShelfLogger.shared.recentLines(35, redacted: true)
            parts.append("<details>\n<summary>Recent Logs (redacted)</summary>\n\n```text\n\(tail)\n```\n</details>")
        }
        return parts.joined(separator: "\n\n")
    }

    public static func prefilledGitHubURL(
        category: FeedbackCategory,
        title: String,
        body: String,
        toolID: String? = nil
    ) -> URL? {
        var comps = URLComponents(string: "https://github.com/\(ShelfConfig.githubRepo)/issues/new")
        // Keep query comfortably under GitHub's ~8KB URL limit
        let cappedBody = body.count > 4500 ? String(body.prefix(4500)) + "\n…(truncated)" : body
        var labels = [category.rawValue, "from-app"]
        if let toolID = sanitizedToolID(toolID) {
            labels.append("tool:\(toolID)")
        }
        comps?.queryItems = [
            URLQueryItem(name: "labels", value: labels.joined(separator: ",")),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: cappedBody)
        ]
        return comps?.url
    }

    public nonisolated static func sanitizedToolID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let clean = raw.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return clean.isEmpty ? nil : String(clean.prefix(48))
    }

    /// Sends directly to `ShelfConfig.feedbackEndpoint` if configured; otherwise opens a 1-click pre-filled GitHub Issue in the browser.
    public static func submit(
        category: FeedbackCategory,
        title: String,
        message: String,
        includeDiagnostics: Bool,
        enabledTools: [String],
        toolID: String? = nil
    ) async throws -> FeedbackSubmissionResult {
        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "[\(category.title)] Feedback from Slop Shelf \(ShelfConfig.appVersion)"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = buildIssueBody(message: message, includeDiagnostics: includeDiagnostics, enabledTools: enabledTools)
        let cleanToolID = sanitizedToolID(toolID)

        if let endpoint = ShelfConfig.feedbackEndpoint {
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var payload: [String: Any] = [
                "title": finalTitle,
                "body": body,
                "category": category.rawValue
            ]
            if let cleanToolID {
                payload["toolID"] = cleanToolID
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, resp) = try await DependencyManager.quickSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw ShelfError("Feedback server returned an error. Falling back to GitHub in browser.")
            }
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let issueURL = (json["url"] as? String).flatMap(URL.init(string:))
            return FeedbackSubmissionResult(openedInBrowser: false, issueURL: issueURL)
        }

        guard let url = prefilledGitHubURL(category: category, title: finalTitle, body: body, toolID: cleanToolID) else {
            throw ShelfError("Couldn't construct GitHub Issue URL.")
        }
        NSWorkspace.shared.open(url)
        return FeedbackSubmissionResult(openedInBrowser: true, issueURL: url)
    }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let modelStr = String(cString: model)

        var brandSize = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &brandSize, nil, 0)
        var brand = [CChar](repeating: 0, count: max(brandSize, 1))
        sysctlbyname("machdep.cpu.brand_string", &brand, &brandSize, nil, 0)
        let brandStr = String(cString: brand)
        return brandStr.isEmpty ? modelStr : "\(brandStr) (\(modelStr))"
    }
}
