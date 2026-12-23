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
    public var testChecklist: [String]?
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
        testChecklist: [String]? = nil,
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
        self.testChecklist = testChecklist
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

    /// Concrete test steps supplied by the agent in `build-status.json` (or sensible fallback checks).
    public var resolvedTestChecklist: [String] {
        let cleaned = (status.testChecklist ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleaned.isEmpty {
            return cleaned
        }
        return [
            "Open \(displayName) from the purple test dot on your shelf",
            "Run its main action and verify the output",
            "Confirm layout, edge cases, and cancel/close work cleanly"
        ]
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
        var appDirs = ["/Applications", "\(home)/Applications"], anywhere = true
        #if DEBUG
        if let testAgents { (appDirs, anywhere) = ([testAgents], false) }
        #endif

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
            if matchedURL == nil, anywhere {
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
    public static func cloudSetupGuideURL(swiftTools: Bool = false) -> URL? {
        let found = swiftTools ? "open Sloppr again so it finds the app" : "click Re-scan in Sloppr"
        let prompt = """
        I'm using a macOS utility app called Slop Shelf (which has a tool builder called Sloppr) and I want to install an agentic AI desktop app with direct LOCAL computer/folder access so it can interview me and build small personal macOS drop-in tools inside ~/Library/Application Support/SlopShelf/Drafts/. \
        Important: I need an AGENT app that can read and write local files (NOT a chat-only app). \
        Please compare the best cloud-backed desktop agent apps for macOS right now: Google Antigravity, Claude Desktop (with Claude Code / Cowork local access), OpenAI Codex desktop app, and Cursor. \
        For each option, explain in beginner-friendly terms: (1) whether there is a free tier and current pricing, (2) where to download the macOS app, (3) how to start a local chat pointed at a folder on my Mac, and (4) how to \(found) once installed.\(swiftTools ? commandLineTools : "")
        """
        return googleAISearchURL(prompt: prompt)
    }

    /// Hardware-aware Local Setup guide explicitly steering toward Qwen4-35B-A3B via Splash inference (native harness or oMLX).
    public static func localSetupGuideURL(hardware: MacHardwareProfile, swiftTools: Bool = false) -> URL? {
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
        I want to run a 100% FREE local AI coding agent on my Apple Silicon Mac so Sloppr (inside Slop Shelf) can build small personal macOS drop-in tools (\(swiftTools ? "single-file Swift programs" : "HTML/JS WebViews or Python scripts")). \
        My Mac's exact hardware specs are: \(hardware.chip) (\(hardware.modelID)), \(hardware.ramGB) GB unified memory, \(hardware.cpuCores) CPU cores, \(hardware.freeDiskGB) GB free storage, running \(hardware.macOSVersion). \
        \(tierGuidance) \
        Please prioritize Qwen4-35B-A3B running through Splash inference (Inco AI's Apple Silicon engine — either Splash natively wired into a coding harness like `splash opencode` / Pi / OpenAI-compatible harness, OR via oMLX). Avoid recommending outdated Qwen 3.5 models. \
        Give me beginner-friendly step-by-step macOS commands to: (1) install Splash (`brew install incoai/tap/splash`) or oMLX, (2) download and serve the best Qwen4-35B-A3B quantization for \(hardware.ramGB) GB RAM, (3) wire it into a local coding harness (such as `splash opencode` or OpenCode/Goose), and (4) \(swiftTools ? "check it can edit files in a folder when I paste in a request copied from Sloppr" : "verify it works with Sloppr").\(swiftTools ? commandLineTools : "")
        """
        return googleAISearchURL(prompt: prompt)
    }

    private static let commandLineTools = " Also explain how to install Apple's free Command Line Tools with xcode-select --install, which Slop Shelf needs to build Swift tools."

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
        // Also skip IDs that installed tools use, so publishing this draft doesn't replace one.
        while fm.fileExists(atPath: folder.path)
            || (try? DropInToolFiles.validateToolID(slug)) == nil
            || DropInToolFiles.installedFolder(id: slug) != nil {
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
            try DropInToolFiles.validateToolID(toolID)
            let draftFolder = ShelfPaths.draftTools.appendingPathComponent(toolID, isDirectory: true)
            if FileManager.default.fileExists(atPath: draftFolder.path) {
                try DropInToolFiles.moveToBin(draftFolder)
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

    /// The installed tool that publishing `draft` would replace, unless the draft is an update to that same tool.
    public static func toolReplaced(byPublishing draft: SlopDraftItem, toolsRoot: URL = ShelfPaths.dropInTools) -> DropInManifest? {
        guard let manifest = draft.manifest,
              !(draft.isStoreUpdate && draft.id == manifest.id),
              let folder = DropInToolFiles.installedFolder(id: manifest.id, root: toolsRoot) else { return nil }
        return DropInToolFiles.manifest(in: folder) ?? manifest
    }

    /// Publishes a finished draft from `Drafts/<slug>/` into `Tools/<manifest.id>/` and records creator ownership.
    /// Refuses to replace a different tool with the same ID unless `replacingExisting` is set. The old build and the draft go to the Bin.
    @MainActor
    public static func publishDraft(
        _ draft: SlopDraftItem,
        replacingExisting: Bool = false,
        toolsRoot: URL = ShelfPaths.dropInTools,
        historyRoot: URL? = nil,
        moveToBin: (URL) throws -> Void = DropInToolFiles.moveToBin
    ) throws -> DropInManifest {
        guard let manifest = draft.manifest, draft.hasValidEntrypoint else {
            throw ShelfError("This draft needs a valid tool.json and entrypoint before publishing.")
        }
        try DropInToolFiles.validateToolID(manifest.id)
        if !replacingExisting, let existing = toolReplaced(byPublishing: draft, toolsRoot: toolsRoot) {
            throw ShelfError("“\(existing.name)” already uses the ID “\(manifest.id)”. Change \"id\" in this draft's tool.json, or replace that tool.")
        }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("slopshelf-pub-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        try DropInToolHistory.copyToolContents(
            from: draft.folderURL,
            to: staging,
            skipping: [".DS_Store", ".git", "__pycache__", "node_modules", "build-status.json"]
        )

        try DropInToolFiles.install(id: manifest.id, from: staging, root: toolsRoot, historyRoot: historyRoot, moveToBin: moveToBin)
        do {
            try moveToBin(draft.folderURL)
        } catch {
            shelfLog("Published '\(manifest.id)' but couldn't move its draft to the Bin: \(error.localizedDescription)", category: "Sloppr")
        }
        DropInToolCreatorRegistry.recordAuthored(manifest.id)
        shelfLog("Published draft '\(draft.id)' to DIY Slop as '\(manifest.id)'", category: "Sloppr")
        return manifest
    }

    /// Refreshes `SLOP_BRIEF.md` inside an existing draft folder so resumed or Edit/Fix sessions always get the latest architecture brief.
    public static func refreshBrief(
        for draft: SlopDraftItem,
        catalog: [ShelfToolSummary],
        issue: ToolIssue? = nil
    ) {
        let brief = buildBriefMarkdown(
            folderURL: draft.folderURL,
            slug: draft.manifest?.id ?? draft.id,
            roughIdea: draft.status.tagline ?? draft.displayName,
            catalog: catalog,
            isEdit: draft.isStoreUpdate,
            isStoreUpdate: draft.isStoreUpdate,
            existingManifest: draft.manifest,
            issue: issue
        )
        try? brief.write(to: draft.folderURL.appendingPathComponent("SLOP_BRIEF.md"), atomically: true, encoding: .utf8)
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
        let islandReminder = "Follow the Island-Only UI rules and Design System in `SLOP_BRIEF.md` (keep the entire tool self-contained inside Slop Shelf's 460px island — never spawn a separate desktop window — and put persistent preferences in `tool.json`'s `settings` so they appear in Slop Shelf's Settings page)."
        if let issue {
            return "\(setupPrefix)Read `\(briefPath)` and the existing files in this folder. \(islandReminder) Please help me fix GitHub Issue #\(issue.number) (\"\(issue.title)\") — ask any quick clarifying questions first, update `build-status.json` as you work, set `phase` to `ready_to_test` with a `testChecklist` when usable so I can hit the hammer in Sloppr to test it live, and bump `version` in `tool.json`."
        }
        if isEdit && isStoreUpdate {
            return "\(setupPrefix)Read `\(briefPath)` and the existing tool files in this folder. \(islandReminder) I want to update this Slop Store tool — start by asking me what bug I want to fix or feature I want to add, keep `build-status.json` updated (set `ready_to_test` with a `testChecklist` when usable so I can hit the hammer in Sloppr to test it live), and bump `version` in `tool.json` when ready."
        }
        if isEdit {
            return "\(setupPrefix)Read `\(briefPath)` and inspect the existing tool files in this folder. \(islandReminder) Start by asking me what I want to change, add, or fix in this tool before editing."
        }
        return "\(setupPrefix)Read `\(briefPath)` completely first (especially the Island-Only UI rules, Settings page separation, and Design System), then start a quick planning interview with me to flesh out my rough Slop Shelf tool idea: \"\(roughIdea)\" Cover what belongs on the compact island face vs. tucked into Settings, domain/technical must-haves, and finish the grill by asking what's wrong with normal tools or what I want mine to do differently. Once we have a usable build, update `build-status.json` to `ready_to_test` with a concise `testChecklist` so I can hit the hammer in Sloppr and test it live."
    }

    /// Formats any failed checklist items, failure explanations, and general testing notes for pre-filling the Edit / Fix chat box.
    public static func failedTestsSummary(
        checklist: [String],
        results: [String: DraftTestItemResult],
        generalNotes: String = ""
    ) -> String {
        var sections: [String] = []

        var failLines: [String] = []
        for item in checklist {
            guard let res = results[item], res.status == .failed else { continue }
            failLines.append("- Failed test: \(item)")
            let note = res.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty {
                failLines.append("  Details: \(note)")
            }
        }
        if !failLines.isEmpty {
            sections.append(failLines.joined(separator: "\n"))
        }

        let trimmedNotes = generalNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            sections.append("General testing notes / ideas:\n\(trimmedNotes)")
        }

        guard !sections.isEmpty else { return "" }
        return sections.joined(separator: "\n\n") + "\n\nOther notes / tweaks: "
    }

    /// Wraps a user's bug report or tweak description into a self-contained fix prompt to paste into a new AI chat.
    public static func fixPrompt(
        folderURL: URL,
        toolName: String,
        problemDescription: String,
        isStoreUpdate: Bool
    ) -> String {
        let briefPath = folderURL.appendingPathComponent("SLOP_BRIEF.md").path
        let cleaned = problemDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let versionNote = isStoreUpdate ? " Bump `version` in `tool.json` if appropriate." : ""
        let problemBlock: String
        if cleaned.isEmpty {
            problemBlock = "Start by asking me what bug I want to fix or what tweak I want to make to **\(toolName)** before editing."
        } else {
            problemBlock = """
            ## Problem / Change Requested
            \(cleaned)
            """
        }
        return """
        Set chat to local and use project folder `\(folderURL.path)`.

        Read `\(briefPath)` completely (including the Island-Only UI rules, Settings page separation, and `window.slopShelf` bridge) and inspect the existing files for **\(toolName)** in this folder.

        \(problemBlock)

        ## How to Fix & Hand Back
        1. Set `build-status.json` to `"phase": "building"` while making edits inside `\(folderURL.path)` (Slop Shelf hot-reloads the mounted test tool automatically).
        2. Keep the entire tool self-contained inside Slop Shelf's 460px island (never spawn a separate desktop window) and put persistent preferences in `tool.json`'s `"settings"` so they appear in Slop Shelf's Settings page.
        3. Ask 1–2 quick clarifying questions first only if the request is ambiguous; otherwise implement the fix cleanly and verify it.\(versionNote)
        4. When verified, update `build-status.json` to `"phase": "ready_to_test"`, update `"step"` briefly, and refresh `"testChecklist"` with the specific things I should test to confirm the fix works.
        """
    }

    /// Copies the compact handoff prompt to the clipboard and launches/activates the chosen desktop agent app.
    @MainActor
    public static func launchDesktopAgent(_ agent: DetectedDesktopAgent, folderURL: URL, prompt: String) {
        copyForAgent(prompt)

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

    /// Brings the agent back to the front, to carry on a chat.
    @MainActor
    public static func openDesktopAgent(_ agent: DetectedDesktopAgent, folderURL: URL) {
        openApp(agent.appURL, folderURL: agent.kind == .cursor ? folderURL : nil)
    }

    @MainActor
    public static func copyForAgent(_ prompt: String) {
        var board = NSPasteboard.general
        #if DEBUG
        if testAgents != nil { board = NSPasteboard(name: .init("slopshelf-test-\(getppid())")) }
        #endif
        board.clearContents()
        board.setString(prompt, forType: .string)
    }

    #if DEBUG
    /// For tests: a folder of stand-in agent apps, so real ones are never opened and the user's clipboard is left alone.
    private static var testAgents: String? { ProcessInfo.processInfo.environment["SLOPSHELF_TEST_AGENTS"] }
    #endif

    @MainActor
    private static func openApp(_ appURL: URL, folderURL: URL?) {
        #if DEBUG
        // Opening a stand-in for real made macOS warn that it was damaged when a test tidied up first
        if let testAgents {
            let note = URL(fileURLWithPath: testAgents).deletingLastPathComponent().appendingPathComponent("opened")
            let before = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
            try? (before + "\(appURL.lastPathComponent)\n").write(to: note, atomically: true, encoding: .utf8)
            return
        }
        #endif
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
               - **Island face vs. Settings page:** Which 2–4 primary controls belong on the compact island face, and which defaults/preferences belong tucked away in Slop Shelf's Settings page?
               - **Domain & technical must-haves:** Exact standards, formats, devices, or workflows (e.g. PAL 25/50/100fps vs NTSC, display refresh matching, specific audio/mic input selection & gain levels, output folder, post-run actions) — don't assume generic defaults!
               - **Inputs & output:** Drag-and-drop files/URLs/text vs. interactive controls, closed-notch live badge/status, Finder/clipboard output.
               - **Visual style, tool name, icon idea & macOS permissions/dependencies.**
               - **Always end the grill with an open-ended tailoring question:** *"What's frustrating about the normal/existing tools for this, or what do you want your tool to do differently?"* — do not skip this, as it uncovers the user's specific must-haves!
            3. Present a quick 1-paragraph plan (main island controls, Settings-page items, and whether any headless helper script is needed). Once the user confirms, update `build-status.json` to `"phase": "building"` and build the tool!
            """
        }

        return """
        # Slop Shelf Tool Build Brief

        You are building or updating a drop-in tool for **Slop Shelf**, a native macOS Dynamic Island utility shelf (`460px` wide dark Liquid Glass notch / floating island).
        **Working Folder (stay strictly inside this folder):** `\(folderURL.path)`

        ---

        ## NON-NEGOTIABLE Island Architecture Rules (Read First!)
        1. **Self-Contained Inside the Island — NEVER Spawn a Separate App Window:**
           - Your tool's **entire UI** must live inside Slop Shelf's `460px` island panel.
           - **DO NOT** create or launch a separate standalone desktop window, floating "Studio" window, or `.app` GUI bundle as the tool's interface!
           - The *only* acceptable transient UI outside the island is an ephemeral full-screen selection crosshair (e.g. picking a screen crop region) or subtle passive capture indicator while recording — never a control/settings window.
        2. **Main Island Face vs. Settings Page (Strict Separation):**
           - **Main Island Face:** Action-first and uncluttered. Show ONLY the controls the user touches every run (e.g. source toggle, Record/Start/Pause/Stop button, live timer/level meter, quick status). **Never dump a tall stack of configuration toggles/pickers onto the main island face!**
           - **Settings Page (`"settings"` in `tool.json`):** Put persistent defaults and infrequently changed preferences (save folder, default format/codec, default framerate/PAL presets, default microphone/device, post-recording action, behavior toggles) into `"settings": [...]` in `tool.json`. Slop Shelf renders them natively in its swipeable **`<Tool> Settings`** card, persists them across restarts, injects them as `SLOP_SETTING_<UPPER_ID>` / `SLOP_SETTINGS_JSON`, and syncs them live into web tools via `window.slopShelf.settings` and the `slopshelf:settings` event.
        3. **Pick `"kind": "web"` vs. `"kind": "script"` Correctly:**
           - **Use `"kind": "web"` (Default for ALL interactive & native-powered tools):** Whenever the tool needs custom layout, interactive buttons, live meters/timers, device pickers, or multi-step workflows — **even when it needs macOS APIs, Python, ffmpeg, ScreenCaptureKit, CoreAudio, or a small compiled Swift CLI helper** — build the UI in `index.html` inside the island and invoke headless local helpers via `window.slopShelf.run(...)` and `window.slopShelf.spawn(...)`!
           - **Use `"kind": "script"` ONLY for ultra-simple one-shot utilities:** Use `"kind": "script"` *only* when 0–3 quick per-run fields + a single "Run" button + optional drag-and-drop files is genuinely the entire UX (e.g., drop PDF → compress, count words). **Never use `"kind": "script"` as a launcher for another window!**

        ---

        \(modeBlock)

        ---

        ## Existing Slop Store Tools (Check for Overlap First)
        \(catalogLines)

        ---

        ## Slop Shelf Visual Design System (Apple HIG + Dynamic Island)
        Match Slop Shelf's native macOS Dynamic Island look so your tool feels built-in:
        - **Sizing:** Design cleanly for **`460px` width** (`"preferredSize": "standard"` default; use `"compact"` `380px` or `"wide"` `560px` only if genuinely required). Keep height concise (`180–380px` ideal, clamped `120–640px`), zero horizontal overflow, and avoid internal scrollbars on the main face. Call `window.slopShelf.setHeight(px)` whenever your UI expands/collapses so the island glides smoothly.
        - **Spacing & Rhythm:** Outer padding `8px 18px 16px 18px`; `10px` between sections; `8px` between controls in a row; `4px` between tightly related labels.
        - **Surfaces & Controls (injected CSS variables):**
          - Page background MUST stay `transparent` (`var(--shelf-bg)`) so Slop Shelf's pure-black/charcoal Liquid Glass shell shows through.
          - Section cards: `background: var(--shelf-card)` (`rgba(255,255,255,0.07)`), `border-radius: var(--shelf-radius-card)` (`14px`), `padding: 10px 12px`.
          - Interactive buttons/pills/selects: `background: var(--shelf-surface)` (`rgba(255,255,255,0.10)`), hover `var(--shelf-surface-hover)` (`rgba(255,255,255,0.16)`), `border: 1px solid var(--shelf-border)` (`rgba(255,255,255,0.14)`), capsule radius (`999px`) for buttons/segmented pills or `var(--shelf-radius)` (`12px`) for inputs.
        - **Typography:** `-apple-system, BlinkMacSystemFont, sans-serif`; `13px` semibold card headlines; `12px` medium labels; `11px` `var(--shelf-muted)` captions/hints. Always apply `font-variant-numeric: tabular-nums` to timers, percentages, framerates, audio levels, and counters.
        - **Semantic Colours:** `var(--shelf-accent)` (your tool's accent), `var(--shelf-blue)` (`#0A84FF` primary action), `var(--shelf-green)` (`#30D158` ready/success), `var(--shelf-orange)` (`#FF9F0A` warning/caution), `var(--shelf-red)` (`#FF736B` recording/destructive/error).
        - **Custom Icon (`icon.svg`):** Optional clean square SVG (`viewBox="0 0 100 100"`, transparent background, `12..88` bounds for square icons / `8..92` for circular or tapered icons, true transparent cutouts — never paint a solid black background).

        ---

        ## Live Status Protocol (`build-status.json`)
        Sloppr watches `\(folderURL.path)/build-status.json` live to show a **Slop In Progress** card (tool name, icon, phase, running step, and guided testing checklist).
        Update `build-status.json` whenever the name, icon, or build stage changes:
        ```json
        {
          "name": "Short Tool Name",
          "tagline": "Concise 1-line description",
          "symbol": "valid.sf.symbol",
          "accent": "purple",
          "phase": "planning | building | ready_to_test | needs_fix",
          "step": "Short human-friendly status (e.g. Writing index.html…)",
          "testChecklist": [
            "Open the tool in the island and verify its compact layout",
            "Open Settings and verify tool preferences appear and persist",
            "Run the main workflow and check the output",
            "Test an edge case or cancel mid-run"
          ],
          "isStoreUpdate": \(isStoreUpdate ? "true" : "false")
        }
        ```
        - Valid `accent` values: `blue`, `red`, `green`, `orange`, `purple`, `pink`, `teal`, `indigo`, `monochrome`.
        - When `tool.json` and the entrypoint are verified, set `"phase": "ready_to_test"` and populate `"testChecklist"` with 3–6 concise, specific checks tailored to what the user needs to test (Sloppr displays these as checkboxes and unlocks publishing once they're all ticked off).

        ---

        ## Guided Shelf Testing Workflow (Hammer + Checklist)
        Sloppr gives the user a guided live testing loop right on their shelf once your draft reaches `ready_to_test`:
        1. **Launching the test:** When `tool.json`, the entrypoint, and `"phase": "ready_to_test"` exist in `\(folderURL.path)`, Sloppr prompts the user to **hit the purple hammer button** on their **Slop In Progress** card to mount and open the tool live on their shelf.
        2. **Where the test tool appears:** Slop Shelf mounts this draft at the **far right of the top tool dot bar** and the **bottom of "Your Slop Shelf"** in Slop Manager, styled in **Sloppr purple** (purple dashed-ring dot, purple **`TEST` / `In Test`** badge, and a purple **Sloppr Test Build** footer bar).
        3. **Guided testing checklist:** Sloppr walks the user through every item in your `testChecklist`. Publishing to **\(isStoreUpdate ? "Slop Store" : "My Slop Shelf")** stays hidden until the user has ticked off every check.
        4. **Automatic live hot-reload & Edit / Fix loop:** If something isn't right, the user hits the **Edit / Fix** wrench button next to the hammer to describe the issue and paste a fix prompt into chat. Whenever you save edits inside `\(folderURL.path)` (`index.html`, scripts, `icon.svg`, or `tool.json`), Slop Shelf automatically reloads the mounted test tool on the shelf. Set `"phase": "building"` while editing, then `"phase": "ready_to_test"` with an updated `testChecklist` when verified.
        5. **Guide the user at each checkpoint:**
           - Once your first usable build is ready, tell the user to **hit the hammer button in Sloppr** (and look for the purple test dot at the far right of their shelf) and work through the testing checklist.
           - After each fix or iteration, tell the user the test tool has hot-reloaded on their shelf and ask them to re-check the relevant item.
           - Once all checks are ticked off, Sloppr will ask if they'd like to **\(isStoreUpdate ? "Push Update PR" : "Publish to My Slop Shelf")**.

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
          "symbol": "<valid SF Symbol name, e.g. wand.and.stars, photo, timer, record.circle>",
          "category": "Utilities",
          "accent": "purple",
          "preferredSize": "standard",
          "personal": \(isStoreUpdate ? "false" : "true"),
          "kind": "web",
          "entrypoint": "index.html",
          "preferredHeight": 260,
          "accepts": ["files", "urls", "text"],
          "settings": [
            { "id": "save_folder", "label": "Save Folder", "type": "folder", "defaultValue": "~/Desktop" },
            { "id": "preset", "label": "Default Preset", "type": "picker", "options": ["Fast", "Balanced", "Quality"], "defaultValue": "Balanced" },
            { "id": "auto_copy", "label": "Copy Result", "type": "toggle", "defaultValue": "true" }
          ],
          "permissions": [
            { "kind": "filesAndFolders", "reason": "Saves output files directly to your chosen folder.", "optional": true }
          ]
        }
        ```
        - Valid `category` values: `Media`, `Files`, `Automation`, `Utilities`, `Community`.
        - Valid `settings` / `fields` types: `"toggle"` (`"true"`/`"false"`), `"picker"` (`options` array), `"folder"` (native macOS folder chooser), `"text"` (single-line input).
        - Valid `permissions` `kind` values: `screenRecording`, `microphone`, `filesAndFolders`, `automation`, `fullDiskAccess`, `appManagement`. Declaring permissions surfaces them cleanly inside Slop Shelf's centralized Permissions UI and `<Tool> Settings` header!

        ---

        ## Runtime APIs (`"kind": "web"` Bridge & `"kind": "script"` Protocol)

        ### A. `"kind": "web"` (`window.slopShelf` JS Bridge — Preferred for Interactive & Hybrid Tools)
        Slop Shelf injects `window.slopShelf` and all `--shelf-*` CSS variables at document start:
        - **Settings (synced live with Slop Shelf's Settings page):**
          - `window.slopShelf.settings` — synchronous initial object `{ [id]: value }`
          - `await window.slopShelf.getSettings()` — fetches latest persisted settings
          - `await window.slopShelf.setSetting(id, value)` — persists a setting (works for both declared `"settings"` and extra tool state like selected mic/preset!) and syncs the Settings page live
          - `window.addEventListener('slopshelf:settings', (e) => { /* e.detail is updated settings map */ })`
        - **One local page:** the bridge only works on pages inside your tool folder, never in embedded frames, and web links open in the browser.
        - **Running Local Headless Scripts & Native Helpers (stays strictly inside your tool folder):**
          - `const res = await window.slopShelf.run('helper.py', ['--list-mics'], { EXTRA_VAR: '1' })` → `{ ok, code, stdout, stderr, error? }`
          - `const { runId } = await window.slopShelf.spawn('recorder.sh', ['--start'])` — long-running helper tracked by Slop Shelf (automatically terminated cleanly on Cancel or Quit; file changes made while it runs load once it finishes)
          - `window.slopShelf.kill(runId)` — cleanly terminates a spawned helper (`SIGTERM` → `SIGKILL`)
          - `window.addEventListener('slopshelf:proc', (e) => { /* { runId, event: 'stdout'|'stderr'|'exit', line?, code?, cancelled?, error? } */ })`
          - Every script run/spawned automatically receives `SLOP_TOOL_DIR`, `SLOP_TOOL_ID`, `SLOP_SETTINGS_JSON`, `SLOP_SETTING_<UPPER_ID>`, and `SLOP_INPUT_JSON`.
        - **Dynamic Island Chrome, Live Status & Under-Notch Bar:**
          - `window.slopShelf.setBadge(badge)` — updates the closed-notch bar / floating mini-pill (`null` to clear):
            - `{ type: 'recording', text: 'REC 00:12' }` — **highest priority**, renders a glowing crimson **Knight Rider sliding scanner light** under the notch (and red live pill on non-notch displays) and automatically focuses this tool when reopening the shelf!
            - `{ type: 'live', text: '00:12' }` — ambient live status text
            - `{ type: 'progress', value: 0.4 }` (`value: null` for indeterminate sliding blue bar)
            - `{ type: 'ready' }`, `{ type: 'done' }`, `{ type: 'failed' }`
          - `window.slopShelf.setMenuBarTitle('REC 00:12')` — shows concise live status right next to Slop Shelf's macOS menu bar icon (pass `null` or `''` to clear)
          - `window.slopShelf.notify('Saved clip.mov', { type: 'done' })` — flashes closed-shelf notification pill (with sound if enabled)
          - `window.slopShelf.setKeepsOpen(true | false)` — keeps the island open during active interaction
          - `window.slopShelf.hold(true | false)` — temporarily holds the island open during interactive menus/pickers
          - `window.slopShelf.closeShelf()` — cleanly glides the island closed (e.g. when starting a screen recording)
          - `window.slopShelf.setHeight(px)` — smoothly resizes island height (`120–640px`)
          - `window.addEventListener('slopshelf:lifecycle', (e) => { /* { event: 'opened' | 'closed', byHand?: boolean } */ })`
        - **Inter-Tool Handoff (Droppr & Other Shelf Tools):**
          - `await window.slopShelf.sendToDroppr(paths, { open: false })` — parks one or more local file paths straight into **Droppr** (auto-enabling Droppr if needed) → `{ ok, count }`
          - `await window.slopShelf.sendToTool(toolId, { files?, text?, url?, open: true })` — hands output files/text/URLs to another Slop Shelf tool (or `null` for smart routing) → `{ ok }`
          - `window.slopShelf.openTool(toolId)` and `window.slopShelf.openSettings()` (opens this tool's native Settings card)
        - **Native macOS Files, Clipboard, Share Sheet, Sounds, Haptics & Permissions:**
          - `window.slopShelf.revealInFinder(path)` / `window.slopShelf.openFile(path)` (opens in default macOS app)
          - `window.slopShelf.shareFile(paths)` — opens native macOS AirDrop / Share sheet anchored to the island
          - `window.slopShelf.copy(text)` / `window.slopShelf.copyFiles(paths)` (copies real file objects to clipboard so `Cmd+V` pastes files into Finder/NLEs/Slack!) / `await window.slopShelf.readClipboard()` → `{ text, files }`
          - `await window.slopShelf.pickFolder({ prompt, message, initialPath })` and `await window.slopShelf.pickFiles({ multiple, extensions, prompt, message, initialPath })`
          - `window.slopShelf.playSound('done' | 'pop' | 'error' | 'tick')` (respects Slop Shelf's Sound setting) & `window.slopShelf.haptic('tap' | 'success' | 'warning')`
          - `await window.slopShelf.getPermissions()` → `{ [kind]: 'granted' | 'notGranted' | 'userRefused' }` and `window.slopShelf.requestPermission(kind)`
          - `await window.slopShelf.confirm({ title, message, confirmTitle, cancelTitle })` → `boolean` and `window.slopShelf.alert({ title, message })`
          - `await window.slopShelf.getInput()` / `clearInput()` + `slopshelf:input` event (`{ files: [...], text: "..." }`)
          - `window.slopShelf.openURL(url)` (http/https)
          - Feature detection: `window.slopShelf.version` (`2`) and `window.slopShelf.capabilities` array.

        ### B. `"kind": "script"` (Simple One-Shot File/Command Utilities Only)
        - Include `"interpreter": "/usr/bin/env"`, `"interpreterArgs": ["python3"]` (or `"/bin/zsh"`), `"accepts": ["files"]` / `"urls"` / `"text"`, optional `"fileExtensions"`, minimal per-run `"fields"` (0–3 max — put defaults in `"settings"`!), and `"actionTitle"`.
        - Inputs arrive via `SLOP_INPUT_JSON`, `SLOP_FIELD_<UPPER_ID>`, `SLOP_SETTINGS_JSON`, and `SLOP_SETTING_<UPPER_ID>`.
        - Print `SLOP_PROGRESS <0.0-1.0> <status>` for live progress and `SLOP_RESULT_FILE <path>` to expose a **Show in Finder** button.

        ### C. Native macOS Helpers (ScreenCaptureKit, CoreAudio, Display Modes, etc.)
        - Need native Swift frameworks? Put compact `.swift` source files inside this folder and **compile a headless CLI binary lazily on first run into `~/Library/Caches/SlopShelf/\(slug)/`** (checking source mtimes so edits recompile automatically) — **NEVER store a compiled binary or `.app` bundle inside `\(folderURL.path)`!**
        - Headless helpers launched via `window.slopShelf.run` / `spawn` inherit Slop Shelf's TCC permissions (Screen Recording, Microphone, Files & Folders) automatically — no separate `.app` bundle or duplicate permission prompt needed!

        ---

        ## Hard Safety, Packaging & Quality Rules
        - Never modify files outside `\(folderURL.path)` (except compiling runtime caches under `~/Library/Caches/SlopShelf/` or saving user-requested outputs).
        - Keep the tool folder lightweight (**max 500 KB per file, 1.5 MB total** so it passes Slop Store preflight checks) — never commit compiled binaries, `.app` bundles, `node_modules`, or downloaded third-party binaries inside the tool folder.
        - Never hardcode personal paths like `/Users/<username>/...` or API keys/secrets (use `~` or relative paths so the tool can be safely shared to the Slop Store later).
        - Make scripts executable (`chmod +x`) and validate `tool.json` is valid JSON before marking `"ready_to_test"`.
        """
    }

    /// Backwards-compatible CLI vibe-code prompt builder used by the CLI Backup runner.
    public static func buildVibeCodePrompt(userRequest: String, conversationContext: String) -> String {
        let toolsDir = ShelfPaths.dropInTools.path
        return """
        You are building a personal drop-in tool for the macOS app **Slop Shelf** (a 460px Dynamic Island utility shelf; the tool appears in the user's "DIY Slop" tab).

        ## Target Installation Directory
        Create a new folder inside:
        `\(toolsDir)/<short-kebab-slug>/`

        ## Core Island Architecture Rules
        - **Self-contained inside the 460px island:** NEVER spawn a separate standalone desktop window or `.app` GUI.
        - **Separate main controls from Settings:** Keep the main island UI lean and action-first; put persistent defaults/preferences into `"settings": [...]` in `tool.json` so Slop Shelf renders them natively in its Settings page.
        - **Prefer `"kind": "web"`** (`index.html` + optional headless local helper scripts via `window.slopShelf.run(...)` / `spawn(...)`) for interactive or native-powered tools; use `"kind": "script"` only for ultra-simple one-shot utilities.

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
          "preferredSize": "standard",
          "personal": true,
          "kind": "web",
          "entrypoint": "index.html",
          "preferredHeight": 260,
          "settings": []
        }
        ```
        - Web tools receive `--shelf-*` CSS variables and `window.slopShelf` v2 (`settings`, `getSettings`, `setSetting`, `run`, `spawn`, `kill`, `setBadge` including `'recording'` red Knight Rider under-notch bar, `setMenuBarTitle`, `notify`, `setKeepsOpen`, `hold`, `closeShelf`, `setHeight`, `sendToDroppr`, `sendToTool`, `openTool`, `openSettings`, `revealInFinder`, `openFile`, `shareFile`, `copy`, `copyFiles`, `readClipboard`, `pickFolder`, `pickFiles`, `playSound`, `haptic`, `getPermissions`, `requestPermission`, `confirm`, `alert`, `getInput`, `openURL`, plus `slopshelf:lifecycle` events).
        - Script tools receive `SLOP_INPUT_JSON`, `SLOP_FIELD_<UPPER_ID>`, `SLOP_SETTINGS_JSON`, `SLOP_SETTING_<UPPER_ID>`, and support `SLOP_PROGRESS` / `SLOP_RESULT_FILE`.
        - Never modify files outside `\(toolsDir)/`, never commit compiled binaries or `.app` bundles, and never hardcode personal paths or secrets.
        - Verify `tool.json` is valid JSON and keep your final reply concise.

        \(conversationContext.isEmpty ? "" : "## Previous Conversation\n\(conversationContext)\n\n")## User Request
        \(userRequest)
        """
    }
}
