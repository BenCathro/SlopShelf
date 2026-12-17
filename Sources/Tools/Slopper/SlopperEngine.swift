import AppKit
import Foundation
import ShelfCore

// MARK: - Desktop Agent Apps (Primary) -------------------------------------------

/// Agentic desktop apps with direct local filesystem access (chat-only apps are intentionally excluded).
public enum DesktopAgentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case antigravity = "antigravity"
    case claude = "claude"
    case cursor = "cursor"
    case codex = "codex"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude: return "Claude Desktop"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        }
    }

    public var tagline: String {
        switch self {
        case .antigravity: return "Google AI agent app with local workspace access"
        case .claude: return "Claude Code / Cowork desktop app"
        case .cursor: return "AI-native coding agent editor"
        case .codex: return "OpenAI desktop coding agent"
        }
    }

    public var symbol: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claude: return "bubble.left.and.text.bubble.right.fill"
        case .cursor: return "cursorarrow.rays"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        }
    }

    public var candidateAppNames: [String] {
        switch self {
        case .antigravity: return ["Antigravity.app", "Google Antigravity.app"]
        case .claude: return ["Claude.app"]
        case .cursor: return ["Cursor.app"]
        case .codex: return ["Codex.app", "OpenAI Codex.app"]
        }
    }

    public var bundleIdentifiers: [String] {
        switch self {
        case .antigravity: return ["com.google.antigravity", "com.google.Antigravity"]
        case .claude: return ["com.anthropic.claudefordesktop"]
        case .cursor: return ["com.todesktop.230313mzl4w4u92"]
        case .codex: return ["com.openai.codex"]
        }
    }

    /// Short app-specific guidance shown inside Sloppr's Handoff Pop-Up.
    public var step1Instruction: String {
        switch self {
        case .antigravity: return "Open a New Chat and make sure mode is set to Local"
        case .claude: return "Open the Code / Cowork tab (or a New Chat with local folder access)"
        case .cursor: return "Open Agent chat (⌘L) in the opened tool folder"
        case .codex: return "Start a New Task in Local mode"
        }
    }

    public var step2Instruction: String {
        switch self {
        case .antigravity: return "Select the tool folder below as your workspace"
        case .claude: return "Point the session folder to the tool folder below"
        case .cursor: return "Cursor opens the folder directly (or use Copy Path below)"
        case .codex: return "Set the project folder to the tool folder below"
        }
    }
}

public struct DetectedDesktopAgent: Identifiable, Equatable, Sendable {
    public var id: String { kind.rawValue }
    public let kind: DesktopAgentKind
    public let appURL: URL
}

// MARK: - CLI Coding Agents (Secondary Backup) -----------------------------------

public enum CodingAgentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case antigravityCLI = "agy"
    case claudeCode = "claude"
    case geminiCLI = "gemini"
    case codexCLI = "codex"
    case openCode = "opencode"
    case goose = "goose"
    case aider = "aider"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .antigravityCLI: return "Antigravity CLI"
        case .claudeCode: return "Claude Code CLI"
        case .geminiCLI: return "Gemini CLI"
        case .codexCLI: return "Codex CLI"
        case .openCode: return "OpenCode"
        case .goose: return "Goose"
        case .aider: return "Aider"
        }
    }

    public var tagline: String {
        switch self {
        case .antigravityCLI: return "Google Antigravity terminal agent (agy)"
        case .claudeCode: return "Anthropic CLI coding agent"
        case .geminiCLI: return "Google CLI agent (free tier + paid)"
        case .codexCLI: return "OpenAI CLI coding agent"
        case .openCode: return "Open-source terminal agent (cloud & Splash/local)"
        case .goose: return "Block open-source local coding agent"
        case .aider: return "Terminal AI pair programmer (cloud & local)"
        }
    }

    public func buildArgs(prompt: String) -> [String] {
        switch self {
        case .antigravityCLI: return ["-p", prompt, "--mode", "accept-edits"]
        case .claudeCode: return ["-p", prompt, "--permission-mode", "acceptEdits"]
        case .geminiCLI: return ["-p", prompt, "--yolo"]
        case .codexCLI: return ["exec", "--full-auto", prompt]
        case .openCode: return ["run", prompt]
        case .goose: return ["run", "-t", prompt]
        case .aider: return ["--yes-always", "--message", prompt]
        }
    }
}

public struct DetectedCodingAgent: Identifiable, Equatable, Sendable {
    public var id: String { kind.rawValue }
    public let kind: CodingAgentKind
    public let executableURL: URL
}

// MARK: - Live Draft Build Status (`build-status.json`) --------------------------

public enum DraftBuildPhase: String, Codable, Equatable, Sendable {
    case planning = "planning"
    case building = "building"
    case readyToTest = "ready_to_test"
    case needsFix = "needs_fix"

    public var label: String {
        switch self {
        case .planning: return "Planning"
        case .building: return "Building"
        case .readyToTest: return "Ready to Test"
        case .needsFix: return "Needs Fix"
        }
    }
}

public struct DraftBuildStatus: Codable, Equatable, Sendable {
    public var name: String
    public var tagline: String?
    public var symbol: String?
    public var accent: String?
    public var phase: DraftBuildPhase
    public var step: String
    public var isStoreUpdate: Bool?
    public var baseVersion: String?
    public var issueNumber: Int?
    public var updatedAt: String?

    public init(
        name: String,
        tagline: String? = nil,
        symbol: String? = "hammer.fill",
        accent: String? = "purple",
        phase: DraftBuildPhase = .planning,
        step: String = "Waiting for agent…",
        isStoreUpdate: Bool? = nil,
        baseVersion: String? = nil,
        issueNumber: Int? = nil,
        updatedAt: String? = nil
    ) {
        self.name = name
        self.tagline = tagline
        self.symbol = symbol
        self.accent = accent
        self.phase = phase
        self.step = step
        self.isStoreUpdate = isStoreUpdate
        self.baseVersion = baseVersion
        self.issueNumber = issueNumber
        self.updatedAt = updatedAt
    }
}

public struct SlopDraftItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let folderURL: URL
    public let status: DraftBuildStatus
    public let manifest: DropInManifest?
    public let hasValidEntrypoint: Bool
    public let hasCustomIcon: Bool
    public let modifiedAt: Date

    public var displayName: String {
        if let mName = manifest?.name, !mName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return mName
        }
        let sName = status.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return sName.isEmpty ? id : sName
    }

    public var displaySymbol: String {
        manifest?.symbol ?? status.symbol ?? "hammer.fill"
    }

    public var displayAccent: ShelfAccent {
        if let a = manifest?.accent { return a }
        if let raw = status.accent, let a = ShelfAccent(rawValue: raw.lowercased()) { return a }
        return .purple
    }

    public var isReadyToTest: Bool {
        manifest != nil && hasValidEntrypoint
    }

    public var effectivePhase: DraftBuildPhase {
        if isReadyToTest && (status.phase == .planning || status.phase == .building) {
            return .readyToTest
        }
        return status.phase
    }

    public var isStoreUpdate: Bool {
        status.isStoreUpdate == true
    }

    public var customIconURL: URL? {
        hasCustomIcon ? folderURL.appendingPathComponent("icon.svg") : nil
    }
}

public struct ShippedSlopItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let manifest: DropInManifest
    public let folderURL: URL
    public let isInSlopStore: Bool
    public let snapshots: [ToolSnapshot]
    public let hasCustomIcon: Bool

    public var customIconURL: URL? {
        hasCustomIcon ? folderURL.appendingPathComponent("icon.svg") : nil
    }
}

public struct HandoffSession: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case newDraft
        case editPersonal(snapshot: ToolSnapshot?)
        case updateStore(issue: ToolIssue?)
    }

    public let id = UUID()
    public let title: String
    public let folderURL: URL
    public let prompt: String
    public let agent: DetectedDesktopAgent
    public let kind: Kind
}

public struct MacHardwareProfile: Equatable, Sendable {
    public let chip: String
    public let modelID: String
    public let ramGB: Int
    public let cpuCores: Int
    public let freeDiskGB: Int
    public let macOSVersion: String

    public var shortSummary: String {
        "\(chip) · \(ramGB) GB RAM · \(freeDiskGB) GB free"
    }
}

// MARK: - Sloppr Detection, Drafts, Briefs & Hardware Setup Guides ---------------

public enum SlopperEngine {

    // MARK: App & CLI Detection

    public static func detectDesktopAgents() -> [DetectedDesktopAgent] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let appDirs = ["/Applications", "\(home)/Applications"]

        var found: [DetectedDesktopAgent] = []
        for kind in DesktopAgentKind.allCases {
            var matchedURL: URL?
            for dir in appDirs {
                for appName in kind.candidateAppNames {
                    let candidate = URL(fileURLWithPath: dir).appendingPathComponent(appName)
                    if fm.fileExists(atPath: candidate.path) {
                        matchedURL = candidate
                        break
                    }
                }
                if matchedURL != nil { break }
            }
            if matchedURL == nil {
                for bid in kind.bundleIdentifiers {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                        matchedURL = url
                        break
                    }
                }
            }
            if let url = matchedURL {
                found.append(DetectedDesktopAgent(kind: kind, appURL: url))
            }
        }
        return found
    }

    public static func detectInstalledAgents() -> [DetectedCodingAgent] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        var searchDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.volta/bin",
            "/usr/bin"
        ]

        let nvmVersions = URL(fileURLWithPath: "\(home)/.nvm/versions/node")
        if let versions = try? fm.contentsOfDirectory(at: nvmVersions, includingPropertiesForKeys: nil) {
            for v in versions.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                searchDirs.append(v.appendingPathComponent("bin").path)
            }
        }

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for p in pathEnv.split(separator: ":") {
                let s = String(p)
                if !searchDirs.contains(s) { searchDirs.append(s) }
            }
        }

        var found: [DetectedCodingAgent] = []
        for kind in CodingAgentKind.allCases {
            for dir in searchDirs {
                let candidate = URL(fileURLWithPath: dir).appendingPathComponent(kind.rawValue)
                if fm.isExecutableFile(atPath: candidate.path) {
                    found.append(DetectedCodingAgent(kind: kind, executableURL: candidate))
                    break
                }
            }
        }
        return found
    }

    public static func hardwareProfile() -> MacHardwareProfile {
        func sysctlStr(_ key: String) -> String {
            var size = 0
            sysctlbyname(key, nil, &size, nil, 0)
            guard size > 0 else { return "" }
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname(key, &buf, &size, nil, 0)
            return String(cString: buf)
        }

        let chip = sysctlStr("machdep.cpu.brand_string")
        let modelID = sysctlStr("hw.model")
        let ramBytes = ProcessInfo.processInfo.physicalMemory
        let ramGB = max(1, Int((Double(ramBytes) / 1_073_741_824.0).rounded()))
        let cores = ProcessInfo.processInfo.processorCount
        let macOS = ProcessInfo.processInfo.operatingSystemVersionString

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let values = try? homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let freeBytes = values?.volumeAvailableCapacityForImportantUsage
            ?? values?.volumeAvailableCapacity.map(Int64.init)
            ?? 0
        let freeDiskGB = Int(freeBytes / 1_000_000_000)

        return MacHardwareProfile(
            chip: chip.isEmpty ? "Apple Silicon Mac" : chip,
            modelID: modelID,
            ramGB: ramGB,
            cpuCores: cores,
            freeDiskGB: freeDiskGB,
            macOSVersion: macOS
        )
    }

    // MARK: Guided Setup URLs (Cloud Agent Apps & Qwen4 + Splash / oMLX Local Setup)

    /// Guides users specifically to agentic desktop apps with local computer access (Antigravity, Claude Desktop/Code, Codex, Cursor).
    public static func cloudSetupGuideURL() -> URL? {
        let prompt = """
        I'm using a macOS utility app called Slop Shelf (which has a tool builder called Sloppr) and I want to install an agentic AI desktop app with direct LOCAL computer/folder access so it can interview me and build small personal macOS drop-in tools inside ~/Library/Application Support/SlopShelf/Drafts/. \
        Important: I need an AGENT app that can read and write local files (NOT a chat-only app). \
        Please compare the best cloud-backed desktop agent apps for macOS right now: Google Antigravity, Claude Desktop (with Claude Code / Cowork local access), OpenAI Codex desktop app, and Cursor. \
        For each option, explain in beginner-friendly terms: (1) whether there is a free tier and current pricing, (2) where to download the macOS app, (3) how to start a local chat pointed at a folder on my Mac, and (4) how to click Re-scan in Sloppr once installed.
        """
        return googleAISearchURL(prompt: prompt)
    }

    /// Hardware-aware Local Setup guide explicitly steering toward Qwen4-35B-A3B via Splash inference (native harness or oMLX).
    public static func localSetupGuideURL(hardware: MacHardwareProfile) -> URL? {
        let tierGuidance: String
        if hardware.ramGB >= 48 {
            tierGuidance = """
            My Mac has \(hardware.ramGB) GB unified memory, which can run Qwen4-35B-A3B at 4-bit or higher quantization (e.g. UD-Q4_K_M or 4-bit MLX) directly via Splash inference (brew install incoai/tap/splash) with DFlash2 speculative decoding, or via oMLX.
            """
        } else if hardware.ramGB >= 24 {
            tierGuidance = """
            My Mac has \(hardware.ramGB) GB unified memory. Focus on running Qwen4-35B-A3B (NOT older Qwen 3.5!) using Splash inference (brew install incoai/tap/splash) or oMLX (e.g. Qwen4-35B-A3B-oQ4e-mtp with SSD offloading for Qwen4's 20B n-gram/engram table so active MoE weights fit cleanly in unified memory).
            """
        } else if hardware.ramGB >= 16 {
            tierGuidance = """
            My Mac has 16 GB unified memory. Focus on whether and how to run Qwen4-35B-A3B (NOT older Qwen 3.5!) using low-bit quantization (2-bit / light 3-bit such as Unsloth UD-IQ2_XXS) with SSD offloading for the 20B engram lookup table and a capped 16K-32K 4-bit KV cache via Splash inference or oMLX, plus honestly explain the quality/speed trade-offs on 16 GB and mention a smaller fallback if needed.
            """
        } else {
            tierGuidance = """
            My Mac only has \(hardware.ramGB) GB unified memory, which is too small for Qwen4-35B-A3B. Be honest about that limitation, suggest the best lightweight local coding model for \(hardware.ramGB) GB RAM, and recommend using a free-tier cloud agent desktop app like Google Antigravity instead.
            """
        }

        let prompt = """
        I want to run a 100% FREE local AI coding agent on my Apple Silicon Mac so Sloppr (inside Slop Shelf) can build small personal macOS drop-in tools (HTML/JS WebViews or Python scripts). \
        My Mac's exact hardware specs are: \(hardware.chip) (\(hardware.modelID)), \(hardware.ramGB) GB unified memory, \(hardware.cpuCores) CPU cores, \(hardware.freeDiskGB) GB free storage, running \(hardware.macOSVersion). \
        \(tierGuidance) \
        Please prioritize Qwen4-35B-A3B running through Splash inference (Inco AI's Apple Silicon engine — either Splash natively wired into a coding harness like `splash opencode` / Pi / OpenAI-compatible harness, OR via oMLX). Avoid recommending outdated Qwen 3.5 models. \
        Give me beginner-friendly step-by-step macOS commands to: (1) install Splash (`brew install incoai/tap/splash`) or oMLX, (2) download and serve the best Qwen4-35B-A3B quantization for \(hardware.ramGB) GB RAM, (3) wire it into a local coding harness (such as `splash opencode` or OpenCode/Goose), and (4) verify it works with Sloppr.
        """
        return googleAISearchURL(prompt: prompt)
    }

    public static func googleAISearchURL(prompt: String) -> URL? {
        var comps = URLComponents(string: "https://www.google.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "udm", value: "50"),
            URLQueryItem(name: "q", value: prompt)
        ]
        return comps?.url
    }

    // MARK: Draft & Brief Generation (`SLOP_BRIEF.md` + `build-status.json`)

    public static func makeSlug(from raw: String) -> String {
        let lower = raw.lowercased()
        var slug = ""
        var prevDash = false
        for ch in lower {
            if ch.isLetter || ch.isNumber {
                slug.append(ch)
                prevDash = false
            } else if !prevDash && !slug.isEmpty {
                slug.append("-")
                prevDash = true
            }
            if slug.count >= 28 { break }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty {
            slug = "slop-tool-\(Int(Date().timeIntervalSince1970) % 10000)"
        }
        return slug
    }

    public static func makeTitle(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "New Slop Tool" }
        let words = trimmed.split(whereSeparator: \.isWhitespace).prefix(5)
        let joined = words.joined(separator: " ")
        return joined.count > 32 ? String(joined.prefix(31)) + "…" : joined
    }

    /// Creates a new staging draft inside `Drafts/<slug>/` with `SLOP_BRIEF.md` and initial `build-status.json`.
    public static func createDraft(
        roughIdea: String,
        catalog: [ShelfToolSummary],
        agentName: String
    ) throws -> SlopDraftItem {
        let fm = FileManager.default
        try fm.createDirectory(at: ShelfPaths.draftTools, withIntermediateDirectories: true)

        var slug = makeSlug(from: roughIdea)
        var folder = ShelfPaths.draftTools.appendingPathComponent(slug, isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: folder.path) {
            slug = "\(makeSlug(from: roughIdea))-\(counter)"
            folder = ShelfPaths.draftTools.appendingPathComponent(slug, isDirectory: true)
            counter += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let title = makeTitle(from: roughIdea)
        let status = DraftBuildStatus(
            name: title,
            tagline: roughIdea,
            symbol: "hammer.fill",
            accent: "purple",
            phase: .planning,
            step: "Waiting to start in \(agentName)…",
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        try writeStatus(status, in: folder)

        let brief = buildBriefMarkdown(
            folderURL: folder,
            slug: slug,
            roughIdea: roughIdea,
            catalog: catalog,
            isEdit: false,
            isStoreUpdate: false,
            existingManifest: nil,
            issue: nil
        )
        try brief.write(to: folder.appendingPathComponent("SLOP_BRIEF.md"), atomically: true, encoding: .utf8)

        return loadDraft(at: folder) ?? SlopDraftItem(
            id: slug,
            folderURL: folder,
            status: status,
            manifest: nil,
            hasValidEntrypoint: false,
            hasCustomIcon: false,
            modifiedAt: Date()
        )
    }

    /// Prepares an edit/bug-fix session:
    /// - Personal tools (`!isStoreTool`): auto-saves a rollback snapshot in `History/<id>/` and refreshes `SLOP_BRIEF.md` in place.
    /// - Store-published tools (`isStoreTool`): forks a working update copy into `Drafts/<id>/` so the live Store build stays untouched.
    public static func prepareEditSession(
        toolID: String,
        sourceFolder: URL,
        isStoreTool: Bool,
        catalog: [ShelfToolSummary],
        agentName: String,
        issue: ToolIssue? = nil
    ) throws -> (targetFolder: URL, snapshot: ToolSnapshot?, draft: SlopDraftItem?) {
        let existingManifest: DropInManifest? = {
            guard let data = try? Data(contentsOf: sourceFolder.appendingPathComponent("tool.json")) else { return nil }
            return try? JSONDecoder().decode(DropInManifest.self, from: data)
        }()

        if isStoreTool {
            let fm = FileManager.default
            let draftFolder = ShelfPaths.draftTools.appendingPathComponent(toolID, isDirectory: true)
            if fm.fileExists(atPath: draftFolder.path) {
                try fm.removeItem(at: draftFolder)
            }
            try DropInToolHistory.copyToolContents(from: sourceFolder, to: draftFolder)

            let stepText = issue.map { "Fixing GitHub issue #\($0.number) in \(agentName)…" }
                ?? "Updating Slop Store tool in \(agentName)…"
            let status = DraftBuildStatus(
                name: existingManifest?.name ?? toolID,
                tagline: existingManifest?.tagline,
                symbol: existingManifest?.symbol ?? "wrench.and.screwdriver",
                accent: existingManifest?.accent?.rawValue ?? "purple",
                phase: .planning,
                step: stepText,
                isStoreUpdate: true,
                baseVersion: existingManifest?.version ?? "1.0.0",
                issueNumber: issue?.number,
                updatedAt: ISO8601DateFormatter().string(from: Date())
            )
            try writeStatus(status, in: draftFolder)

            let brief = buildBriefMarkdown(
                folderURL: draftFolder,
                slug: toolID,
                roughIdea: issue.map { "Fix issue #\($0.number): \($0.title)" } ?? "Improve or fix \(existingManifest?.name ?? toolID)",
                catalog: catalog,
                isEdit: true,
                isStoreUpdate: true,
                existingManifest: existingManifest,
                issue: issue
            )
            try brief.write(to: draftFolder.appendingPathComponent("SLOP_BRIEF.md"), atomically: true, encoding: .utf8)
            return (draftFolder, nil, loadDraft(at: draftFolder))
        } else {
            let snap = try DropInToolHistory.snapshot(
                toolID: toolID,
                sourceFolder: sourceFolder,
                label: "Before edit session"
            )
            let brief = buildBriefMarkdown(
                folderURL: sourceFolder,
                slug: toolID,
                roughIdea: "Iterate or fix bugs in \(existingManifest?.name ?? toolID)",
                catalog: catalog,
                isEdit: true,
                isStoreUpdate: false,
                existingManifest: existingManifest,
                issue: issue
            )
            try brief.write(to: sourceFolder.appendingPathComponent("SLOP_BRIEF.md"), atomically: true, encoding: .utf8)
            return (sourceFolder, snap, nil)
        }
    }

    public static func writeStatus(_ status: DraftBuildStatus, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(status)
        try data.write(to: folder.appendingPathComponent("build-status.json"), options: .atomic)
    }

    /// Scans `ShelfPaths.draftTools` for all active "Slop In Progress" drafts.
    public static func loadAllDrafts() -> [SlopDraftItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: ShelfPaths.draftTools,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return entries
            .compactMap { loadDraft(at: $0) }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    public static func loadDraft(at folder: URL) -> SlopDraftItem? {
        let fm = FileManager.default
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }

        let statusURL = folder.appendingPathComponent("build-status.json")
        let manifestURL = folder.appendingPathComponent("tool.json")
        let briefURL = folder.appendingPathComponent("SLOP_BRIEF.md")
        guard fm.fileExists(atPath: statusURL.path)
                || fm.fileExists(atPath: manifestURL.path)
                || fm.fileExists(atPath: briefURL.path) else {
            return nil
        }

        let manifest: DropInManifest? = {
            guard let data = try? Data(contentsOf: manifestURL) else { return nil }
            return try? JSONDecoder().decode(DropInManifest.self, from: data)
        }()

        let status: DraftBuildStatus = {
            if let data = try? Data(contentsOf: statusURL),
               let decoded = try? JSONDecoder().decode(DraftBuildStatus.self, from: data) {
                return decoded
            }
            return DraftBuildStatus(
                name: manifest?.name ?? folder.lastPathComponent,
                tagline: manifest?.tagline,
                symbol: manifest?.symbol ?? "hammer.fill",
                accent: manifest?.accent?.rawValue ?? "purple",
                phase: manifest != nil ? .readyToTest : .planning,
                step: manifest != nil ? "Ready to test in shelf" : "Waiting for agent…"
            )
        }()

        let hasEntry: Bool
        if let m = manifest {
            hasEntry = fm.fileExists(atPath: folder.appendingPathComponent(m.entrypoint).path)
        } else {
            hasEntry = false
        }

        let hasIcon = fm.fileExists(atPath: folder.appendingPathComponent("icon.svg").path)
        let modDate = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()

        return SlopDraftItem(
            id: folder.lastPathComponent,
            folderURL: folder,
            status: status,
            manifest: manifest,
            hasValidEntrypoint: hasEntry,
            hasCustomIcon: hasIcon,
            modifiedAt: modDate
        )
    }

    /// Publishes a finished draft from `Drafts/<slug>/` into `Tools/<manifest.id>/` and records creator ownership.
    @MainActor
    public static func publishDraft(_ draft: SlopDraftItem) throws -> DropInManifest {
        guard let manifest = draft.manifest, draft.hasValidEntrypoint else {
            throw ShelfError("This draft needs a valid tool.json and entrypoint before publishing.")
        }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("slopshelf-pub-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(
            from: draft.folderURL,
            to: staging,
            skipping: [".DS_Store", ".git", "__pycache__", "node_modules", "build-status.json"]
        )

        let dst = ShelfPaths.dropInTools.appendingPathComponent(manifest.id, isDirectory: true)
        try DependencyManager.replaceAtomically(destination: dst, with: staging)
        try? fm.removeItem(at: draft.folderURL)
        DropInToolCreatorRegistry.recordAuthored(manifest.id)
        shelfLog("Published draft '\(draft.id)' to My Slop as '\(manifest.id)'", category: "Sloppr")
        return manifest
    }

    // MARK: Compact Handoff Prompts & Desktop App Activation

    public static func handoffPrompt(
        folderURL: URL,
        roughIdea: String,
        isEdit: Bool,
        isStoreUpdate: Bool,
        issue: ToolIssue? = nil
    ) -> String {
        let briefPath = folderURL.appendingPathComponent("SLOP_BRIEF.md").path
        let setupPrefix = "Set chat to local and use project folder `\(folderURL.path)`. "
        if let issue {
            return "\(setupPrefix)Read `\(briefPath)` and the existing files in this folder. Please help me fix GitHub Issue #\(issue.number) (\"\(issue.title)\") — ask any quick clarifying questions first, update `build-status.json` as you work, set `phase` to `ready_to_test` when usable so I can toggle \"Test in shelf\" in Sloppr, and bump `version` in `tool.json`."
        }
        if isEdit && isStoreUpdate {
            return "\(setupPrefix)Read `\(briefPath)` and the existing tool files in this folder. I want to update this Slop Store tool — start by asking me what bug I want to fix or feature I want to add, keep `build-status.json` updated (set `ready_to_test` when usable so I can toggle \"Test in shelf\" in Sloppr), and bump `version` in `tool.json` when ready."
        }
        if isEdit {
            return "\(setupPrefix)Read `\(briefPath)` and inspect the existing tool files in this folder. Start by asking me what I want to change, add, or fix in this tool before editing."
        }
        return "\(setupPrefix)Read `\(briefPath)` first, then start a quick planning interview with me to flesh out my rough Slop Shelf tool idea: \"\(roughIdea)\" Once we have a usable build, update `build-status.json` to `ready_to_test` so I can toggle \"Test in shelf\" in Sloppr and test it live."
    }

    /// Copies the compact handoff prompt to the clipboard and launches/activates the chosen desktop agent app.
    @MainActor
    public static func launchDesktopAgent(_ agent: DetectedDesktopAgent, folderURL: URL, prompt: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)

        switch agent.kind {
        case .claude:
            // Try Claude Desktop's Code deep-link; clipboard still holds the prompt as a seamless backup.
            var comps = URLComponents(string: "claude://code/new")
            comps?.queryItems = [
                URLQueryItem(name: "q", value: prompt),
                URLQueryItem(name: "folder", value: folderURL.path)
            ]
            if let url = comps?.url, NSWorkspace.shared.open(url) {
                return
            }
            openApp(agent.appURL, folderURL: nil)
        case .cursor:
            openApp(agent.appURL, folderURL: folderURL)
        case .antigravity, .codex:
            openApp(agent.appURL, folderURL: nil)
        }
    }

    @MainActor
    private static func openApp(_ appURL: URL, folderURL: URL?) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let folderURL {
            NSWorkspace.shared.open([folderURL], withApplicationAt: appURL, configuration: cfg)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg)
        }
    }

    // MARK: `SLOP_BRIEF.md` Specification Document

    public static func buildBriefMarkdown(
        folderURL: URL,
        slug: String,
        roughIdea: String,
        catalog: [ShelfToolSummary],
        isEdit: Bool,
        isStoreUpdate: Bool,
        existingManifest: DropInManifest?,
        issue: ToolIssue?
    ) -> String {
        let catalogLines: String
        if catalog.isEmpty {
            catalogLines = "- (No Slop Store catalog loaded yet.)"
        } else {
            catalogLines = catalog.map { item in
                let kindTag = item.isNative ? "Built-in Swift" : "Community Drop-In"
                return "- **\(item.name)** (`\(item.id)`, \(kindTag)): \(item.tagline)"
            }.joined(separator: "\n")
        }

        let modeBlock: String
        if let issue {
            modeBlock = """
            ## Session Goal: Fix Slop Store Issue #\(issue.number)
            - **Tool:** \(existingManifest?.name ?? slug) (`\(slug)`, current version `\(existingManifest?.version ?? "1.0.0")`)
            - **Issue Title:** \(issue.title)
            - **Issue Details:**
            > \(issue.body.replacingOccurrences(of: "\n", with: "\n> "))

            This is a **staging update copy** of a live Slop Store tool. Do NOT edit files outside `\(folderURL.path)`.
            1. Ask 1–3 quick clarifying questions if anything in the bug report is ambiguous.
            2. Fix the issue cleanly and bump `"version"` in `tool.json` (e.g. patch bump `1.0.0` → `1.0.1`).
            3. Keep `build-status.json` updated as you progress so Sloppr displays live status.
            """
        } else if isEdit && isStoreUpdate {
            modeBlock = """
            ## Session Goal: Update Slop Store Tool (`\(existingManifest?.name ?? slug)`)
            This folder is a **staging fork** of the live Slop Store tool (current version `\(existingManifest?.version ?? "1.0.0")`) so the published version stays safe while you iterate.
            1. Start by asking the user what bug they want to fix or feature they want to add.
            2. Keep `build-status.json` updated as you work.
            3. Bump `"version"` in `tool.json` when ready so the creator can submit an update PR to the Slop Store.
            """
        } else if isEdit {
            modeBlock = """
            ## Session Goal: Edit / Fix Personal Tool (`\(existingManifest?.name ?? slug)`)
            Slop Shelf has already saved an automatic rollback snapshot before this session.
            1. Inspect the existing files in `\(folderURL.path)`.
            2. Ask the user 2–3 quick questions about what they want to change, add, or fix.
            3. Apply changes cleanly inside `\(folderURL.path)` and test them so the user can reload live in Slop Shelf.
            """
        } else {
            modeBlock = """
            ## User's Rough Tool Idea
            > \(roughIdea)

            ## Step 1 — Grill & Plan First (DO NOT code yet!)
            Before writing any tool code:
            1. **Check the Existing Slop Store Tools list below.** If an existing tool already does what the user wants (or is very close):
               - Point it out immediately!
               - If it's missing a feature, ask whether they'd like to **(a)** submit a feature request for the existing tool via Slop Shelf's Feedback button, or **(b)** build a custom personal tool/fork tailored to their workflow.
            2. **Run a short, friendly planning interview (3–5 concise questions)** to nail down:
               - Exact inputs (drag-and-drop files, URLs, clipboard text, or interactive UI controls)
               - Core workflow & output (copy text, save file, preview, show in Finder)
               - Visual style, tool name, and icon idea
               - Edge cases / macOS dependencies
            3. Once the user confirms the plan, update `build-status.json` to `"phase": "building"` and build the tool!
            """
        }

        return """
        # Slop Shelf Tool Build Brief

        You are building or updating a drop-in tool for **Slop Shelf**, a native macOS Dynamic Island utility shelf.
        **Working Folder (stay strictly inside this folder):** `\(folderURL.path)`

        \(modeBlock)

        ---

        ## Existing Slop Store Tools (Check for Overlap First)
        \(catalogLines)

        ---

        ## Live Status Protocol (`build-status.json`)
        Sloppr watches `\(folderURL.path)/build-status.json` live to show a **Slop In Progress** card (tool name, icon, phase, and running step).
        Update `build-status.json` whenever the name, icon, or build stage changes:
        ```json
        {
          "name": "Short Tool Name",
          "tagline": "Concise 1-line description",
          "symbol": "valid.sf.symbol",
          "accent": "purple",
          "phase": "planning | building | ready_to_test | needs_fix",
          "step": "Short human-friendly status (e.g. Writing index.html…)",
          "isStoreUpdate": \(isStoreUpdate ? "true" : "false")
        }
        ```
        - Valid `accent` values: `blue`, `red`, `green`, `orange`, `purple`, `pink`, `teal`, `indigo`, `monochrome`.
        - Optional custom logo: drop a clean square `icon.svg` (transparent background, `viewBox="0 0 100 100"`) in this folder and Slop Shelf will display it automatically!
        - Set `"phase": "ready_to_test"` and `"step": "Ready to test in shelf"` once `tool.json` and the entrypoint are verified.

        ---

        ## Live Testing Workflow (`Test in shelf`)
        Sloppr gives the user a live **Test in shelf** loop once your draft reaches a usable state:
        1. **Unlocking the toggle:** As soon as a valid `tool.json` and working entrypoint exist in `\(folderURL.path)` (and `build-status.json` is set to `"phase": "ready_to_test"`), Sloppr automatically reveals a **"Test in shelf"** toggle on the user's **Slop In Progress** card.
        2. **Where the dev tool appears:** When the user turns **"Test in shelf"** ON, Slop Shelf mounts this draft directly at the **far right of the top tool dot bar** and the **bottom of "Your Slop Shelf"** in Slop Manager. It is clearly marked as in development with an **amber dashed-ring dot**, an amber **`DEV` / `In Dev`** badge, and an **In Development** footer bar.
        3. **Real shelf testing:** While mounted in shelf, the user can test real two-finger swiping, Dynamic Island / floating-island sizing, drag-and-drop, clipboard routing, and live notifications without publishing yet.
        4. **Automatic live hot-reload:** Whenever you save edits inside `\(folderURL.path)` (`index.html`, scripts, `icon.svg`, or `tool.json`), Slop Shelf automatically reloads the mounted dev tool on the shelf. Set `"phase": "building"` while making edits, then set `"phase": "ready_to_test"` once your changes are saved and verified.
        5. **Guide the user at each checkpoint:**
           - Once your first usable build is ready, explicitly tell the user to flip **"Test in shelf"** ON in Sloppr (and look for the amber dev dot at the far right of their shelf) so they can try it live and share feedback.
           - After each fix or iteration, tell the user the dev tool has reloaded on their shelf (or they can click the reload icon in its amber In-Development bar) and ask them to verify the change.
           - Once the user is happy with it, remind them they can click **\(isStoreUpdate ? "Push Update PR" : "Publish to My Slop")** in Sloppr to graduate it out of development.

        ---

        ## Required `tool.json` Manifest Schema
        Every tool MUST have a valid `tool.json` at `\(folderURL.path)/tool.json`:
        ```json
        {
          "id": "\(slug)",
          "name": "<Short Tool Name>",
          "version": "\(existingManifest?.version ?? "1.0.0")",
          "tagline": "<Concise 1-line description>",
          "details": "<2-3 sentence description of how it works>",
          "symbol": "<valid SF Symbol name, e.g. wand.and.stars, photo, timer, curlybraces>",
          "category": "Utilities",
          "accent": "purple",
          "personal": \(isStoreUpdate ? "false" : "true"),
          "kind": "web" or "script",
          "entrypoint": "index.html" or "run.py",
          "preferredHeight": 260
        }
        ```

        ### Choosing `"kind": "web"` vs `"kind": "script"`
        - **Use `"kind": "web"`** (self-contained HTML/CSS/JS `index.html`, zero build step) for interactive mini-apps, calculators, timers, converters, formatters, color pickers, scratchpads, or visual utilities.
          - Slop Shelf automatically injects dark-mode CSS variables: `--shelf-bg`, `--shelf-surface`, `--shelf-border`, `--shelf-accent`, `--shelf-text`, `--shelf-muted`, `--shelf-radius`.
          - JS bridge available: `window.slopShelf.copy(text)` and `window.slopShelf.openURL(url)`.
          - **Layout rules:** Design cleanly for **`460px` width**, transparent background, rounded Apple-style dark controls, zero horizontal overflow, concise vertical height (200–380px).
        - **Use `"kind": "script"`** (Python 3 or zsh) when processing local files or running macOS commands.
          - Include `"interpreter": "/usr/bin/env"`, `"interpreterArgs": ["python3"]`, `"accepts": ["files"]` (or `"urls"`, `"text"`), optional `"fileExtensions"`, `"fields"` (`type`: `"text" | "toggle" | "picker"`), and `"actionTitle"`.
          - Inputs arrive via `SLOP_INPUT_JSON` (`{"files": [...], "text": "..."}`) and `SLOP_FIELD_<UPPER_ID>`.
          - Print `SLOP_PROGRESS <0.0-1.0> <status>` for live progress and `SLOP_RESULT_FILE <path>` to expose a **Show in Finder** button.

        ## Hard Safety & Quality Rules
        - Never modify files outside `\(folderURL.path)`.
        - Never hardcode personal paths like `/Users/<username>/...` or API keys/secrets (use `~` or relative paths so the tool can be safely shared to the Slop Store later).
        - Make scripts executable (`chmod +x`) and validate `tool.json` is valid JSON before marking `"ready_to_test"`.
        """
    }

    /// Backwards-compatible CLI vibe-code prompt builder used by the CLI Backup runner.
    public static func buildVibeCodePrompt(userRequest: String, conversationContext: String) -> String {
        let toolsDir = ShelfPaths.dropInTools.path
        return """
        You are building a personal drop-in tool for the macOS app **Slop Shelf** (it will appear in the user's "My Slop" tab).

        ## Target Installation Directory
        Create a new folder inside:
        `\(toolsDir)/<short-kebab-slug>/`

        ## Required `tool.json` Manifest Schema
        Every tool MUST contain a valid `tool.json` at the root of its folder:
        ```json
        {
          "id": "<short-kebab-slug>",
          "name": "<Short Tool Name>",
          "version": "1.0.0",
          "tagline": "<Concise 1-line description>",
          "details": "<2-3 sentence description of how it works>",
          "symbol": "<valid SF Symbol name>",
          "category": "Utilities",
          "accent": "purple",
          "personal": true,
          "kind": "web" or "script",
          "entrypoint": "index.html" or "run.py",
          "preferredHeight": 260
        }
        ```
        - Choose `"kind": "web"` (self-contained HTML/CSS/JS `index.html`, no external build step) for interactive utilities, designing cleanly for **460px width** with transparent background and `--shelf-*` CSS variables.
        - Choose `"kind": "script"` (Python 3 or zsh) for local file/command processing (`SLOP_INPUT_JSON`, `SLOP_FIELD_<UPPER_ID>`, `SLOP_PROGRESS`, `SLOP_RESULT_FILE`).
        - Never modify files outside `\(toolsDir)/` and never hardcode personal paths or secrets.
        - Verify `tool.json` is valid JSON and keep your final reply concise.

        \(conversationContext.isEmpty ? "" : "## Previous Conversation\n\(conversationContext)\n\n")## User Request
        \(userRequest)
        """
    }
}
