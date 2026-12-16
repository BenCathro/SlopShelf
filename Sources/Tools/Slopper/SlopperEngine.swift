import AppKit
import Foundation
import ShelfCore

// MARK: - Detected Local Coding Agents -------------------------------------------

public enum CodingAgentKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case claudeCode = "claude"
    case geminiCLI = "gemini"
    case codexCLI = "codex"
    case openCode = "opencode"
    case goose = "goose"
    case aider = "aider"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .geminiCLI: return "Gemini CLI"
        case .codexCLI: return "Codex CLI"
        case .openCode: return "OpenCode"
        case .goose: return "Goose"
        case .aider: return "Aider"
        }
    }

    public var tagline: String {
        switch self {
        case .claudeCode: return "Anthropic CLI coding agent"
        case .geminiCLI: return "Google CLI agent (free tier + paid)"
        case .codexCLI: return "OpenAI CLI coding agent"
        case .openCode: return "Open-source terminal agent (cloud & local)"
        case .goose: return "Block open-source local coding agent"
        case .aider: return "Terminal AI pair programmer (cloud & local)"
        }
    }

    public func buildArgs(prompt: String) -> [String] {
        switch self {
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

// MARK: - Slopper Detection, Hardware Specs & Prompt Builder ---------------------

public enum SlopperEngine {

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

        // Include active nvm node bin directories (very common on macOS for npm-installed CLI agents!)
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

    /// Builds the Google AI Search URL (`udm=50`) for guided Cloud Agent setup (covering both free & paid plans).
    public static func cloudSetupGuideURL() -> URL? {
        let prompt = """
        I'm using a macOS utility app called Slop Shelf (which has a tool builder called Slopper) and I want to install an AI coding agent with local computer access so Slopper can vibe-code and install small personal macOS tools into ~/Library/Application Support/SlopShelf/Tools/. \
        Please compare the best cloud-backed local coding agents available right now (including FREE tiers like Google Gemini CLI, and paid plans like Claude Code, OpenAI Codex CLI, and OpenCode). \
        For each option, explain: (1) current pricing and whether there is a free tier, (2) where to download and sign up, (3) exact macOS Terminal install commands, and (4) how to verify it works so Slopper auto-detects it when I click Re-scan. Keep it beginner-friendly.
        """
        return googleAISearchURL(prompt: prompt)
    }

    /// Builds the Google AI Search URL (`udm=50`) with this Mac's real hardware specs for Free Local Setup.
    public static func localSetupGuideURL(hardware: MacHardwareProfile) -> URL? {
        let prompt = """
        I want to run a 100% FREE local AI coding agent on my Mac so an app called Slopper (inside Slop Shelf) can vibe-code small personal macOS tools (HTML/JS WebViews or Python/shell scripts with a tool.json manifest). \
        My Mac's exact hardware specs are: \(hardware.chip) (\(hardware.modelID)), \(hardware.ramGB) GB unified memory, \(hardware.cpuCores) CPU cores, \(hardware.freeDiskGB) GB free storage, running \(hardware.macOSVersion). \
        First, tell me honestly whether my Mac's RAM and chip can comfortably run a local coding model well enough for this. \
        Then recommend the current best beginner-friendly setup for my hardware: (1) best local coding model & quantization for \(hardware.ramGB) GB RAM, (2) best local inference engine/server for Apple Silicon (e.g. Ollama, LM Studio, or oMLX), (3) best local coding agent CLI harness that Slopper auto-detects (e.g. OpenCode, Goose, or Aider), and (4) step-by-step commands to install, connect the harness to the local server, and click Re-scan in Slopper.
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

    /// Wraps the user's vibe-coding request with Slop Shelf's exact Drop-In Tool specification & design rules.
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
          "symbol": "<valid SF Symbol name, e.g. wand.and.stars, photo, timer, curlybraces>",
          "category": "Utilities",
          "accent": "purple",
          "personal": true,
          "kind": "web" or "script",
          "entrypoint": "index.html" or "run.py",
          "preferredHeight": 260
        }
        ```
        - Choose `"kind": "web"` (self-contained HTML/CSS/JS `index.html`, no external build step) for interactive utilities, calculators, timers, converters, text formatters, scratchpads, or visual mini-apps. Slop Shelf automatically injects dark-mode CSS variables (`--shelf-surface`, `--shelf-border`, `--shelf-accent`, `--shelf-text`, `--shelf-muted`, `--shelf-radius`) and `window.slopShelf.copy(text)` / `window.slopShelf.openURL(url)`. Design to fit cleanly in **460px width** with transparent background, clean rounded Apple-style dark controls, and zero horizontal overflow!
        - Choose `"kind": "script"` (Python 3 or zsh script) when processing local files or running macOS commands. Include `"interpreter": "/usr/bin/env"`, `"interpreterArgs": ["python3"]`, `"accepts": ["files"]` (or `"urls"`, `"text"`), optional `"fileExtensions"`, `"fields"` (`type`: `"text" | "toggle" | "picker"`), and `"actionTitle"`. Read inputs from `SLOP_INPUT_JSON` and `SLOP_FIELD_<UPPER_ID>`. Print `SLOP_PROGRESS <0.0-1.0> <status>` for progress and `SLOP_RESULT_FILE <path>` to offer a Show in Finder button.

        ## Hard Rules
        - Set `"personal": true` in `tool.json`.
        - Never modify files outside `\(toolsDir)/`.
        - Make scripts executable (`chmod +x`) and verify `tool.json` is valid JSON before finishing.
        - Keep your final reply concise: state the tool name, folder path, and how to use it.

        \(conversationContext.isEmpty ? "" : "## Previous Conversation\n\(conversationContext)\n\n")## User Request
        \(userRequest)
        """
    }
}
