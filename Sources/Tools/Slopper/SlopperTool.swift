import AppKit
import Foundation
import ShelfCore
import ShelfUI
import SwiftUI

public struct SlopperMessage: Identifiable, Equatable, Sendable {
    public enum Role: Sendable { case user, assistant, status }
    public let id = UUID()
    public let role: Role
    public let text: String
    public var createdToolID: String?
    public var createdToolName: String?
}

@MainActor
public final class SlopperModel: ObservableObject {
    private let store = ShelfStore(toolID: "slopper")

    @Published public var detectedAgents: [DetectedCodingAgent] = []
    @Published public var connectedAgentID: String? {
        didSet { store.set(connectedAgentID, for: "connectedAgent") }
    }
    @Published public var hardware = SlopperEngine.hardwareProfile()
    @Published public var messages: [SlopperMessage] = []
    @Published public var inputText = ""
    @Published public var isGenerating = false
    @Published public var liveLogLine = ""
    @Published public var errorText = ""

    public init() {
        connectedAgentID = store.string("connectedAgent")
    }

    public var connectedAgent: DetectedCodingAgent? {
        guard let id = connectedAgentID else { return nil }
        return detectedAgents.first { $0.id == id }
    }
}

@MainActor
public final class SlopperTool: ShelfTool {
    public let model = SlopperModel()
    private var runTask: Task<Void, Never>?

    public init() {
        super.init(manifest: ShelfToolManifest(
            id: "slopper",
            name: "Sloppr",
            tagline: "Vibe-code your own personal tools straight onto your shelf",
            details: "Chat to build personal tools using Slop Shelf's built-in guidelines and drop-in format. Auto-detects local AI coding agents (Claude Code, Gemini CLI, Codex CLI, OpenCode, Goose, Aider) or launches guided Cloud & Local setup prompts in Gemini.",
            symbol: "wand.and.stars",
            category: .automation,
            accent: .purple,
            preferredSize: .standard,
            inPicker: true,
            defaultEnabled: false,
            defaultPinned: true
        ))
    }

    public override func makeIconView(size: CGFloat) -> AnyView {
        AnyView(SlopprIconView(size: size))
    }

    public override func makeView() -> AnyView {
        AnyView(SlopperView(
            model: model,
            onRescan: { [weak self] in self?.scanAgents() },
            onConnect: { [weak self] agent in self?.model.connectedAgentID = agent.id },
            onSend: { [weak self] in self?.sendPrompt() },
            onCancel: { [weak self] in self?.cancelAllWork() },
            onOpenTool: { [weak self] toolID in
                self?.host?.openTool(id: toolID, byHand: true)
            },
            onCloudSetup: {
                if let url = SlopperEngine.cloudSetupGuideURL() {
                    NSWorkspace.shared.open(url)
                }
            },
            onLocalSetup: { [weak self] in
                let hw = self?.model.hardware ?? SlopperEngine.hardwareProfile()
                if let url = SlopperEngine.localSetupGuideURL(hardware: hw) {
                    NSWorkspace.shared.open(url)
                }
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(SlopperSettingsView(
            model: model,
            onRescan: { [weak self] in self?.scanAgents() },
            onDisconnect: { [weak self] in self?.model.connectedAgentID = nil },
            onClearChat: { [weak self] in self?.model.messages = []; self?.model.errorText = "" },
            onCloudSetup: {
                if let url = SlopperEngine.cloudSetupGuideURL() { NSWorkspace.shared.open(url) }
            },
            onLocalSetup: { [weak self] in
                let hw = self?.model.hardware ?? SlopperEngine.hardwareProfile()
                if let url = SlopperEngine.localSetupGuideURL(hardware: hw) { NSWorkspace.shared.open(url) }
            }
        ))
    }

    public override var keepsOpen: Bool { !model.inputText.isEmpty || model.isGenerating }
    public override var hasActiveWork: Bool { model.isGenerating }

    public override func opened(byHand: Bool) {
        scanAgents()
    }

    public override func cancelAllWork() {
        runTask?.cancel()
        runTask = nil
        model.isGenerating = false
        model.liveLogLine = ""
        badge = nil
    }

    private func scanAgents() {
        model.hardware = SlopperEngine.hardwareProfile()
        model.detectedAgents = SlopperEngine.detectInstalledAgents()
        // If previously saved agent was uninstalled, clear connection cleanly
        if let saved = model.connectedAgentID,
           !model.detectedAgents.contains(where: { $0.id == saved }) {
            model.connectedAgentID = nil
        }
    }

    private func sendPrompt() {
        let trimmed = model.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let agent = model.connectedAgent, !model.isGenerating else { return }

        model.errorText = ""
        model.messages.append(SlopperMessage(role: .user, text: trimmed))
        model.inputText = ""
        model.isGenerating = true
        model.liveLogLine = "Starting \(agent.kind.displayName)…"
        badge = .progress(nil)

        let existingIDs = Set(existingDropInToolIDs())
        let priorContext = model.messages.dropLast().suffix(4)
            .map { "\($0.role == .user ? "User" : "Assistant"): \($0.text)" }
            .joined(separator: "\n")
        let fullPrompt = SlopperEngine.buildVibeCodePrompt(userRequest: trimmed, conversationContext: priorContext)

        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                let output = try await ProcessRunner.run(
                    agent.executableURL,
                    agent.kind.buildArgs(prompt: fullPrompt),
                    workingDirectory: ShelfPaths.dropInTools,
                    logCategory: "Slopper",
                    onLine: { [weak self] line in
                        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        Task { @MainActor in
                            self?.model.liveLogLine = String(clean.prefix(90))
                        }
                    }
                )
                guard !Task.isCancelled else { return }

                // Reload drop-in tools so newly created personal tool appears immediately in My Slop!
                self.host?.reloadDropInTools()
                let afterIDs = Set(self.existingDropInToolIDs())
                let newID = afterIDs.subtracting(existingIDs).first
                let newName = newID.flatMap { self.readManifestName(id: $0) }

                let reply = output.trimmingCharacters(in: .whitespacesAndNewlines)
                let compactReply = reply.isEmpty
                    ? (newName != nil ? "Built and installed **\(newName!)** into My Slop!" : "Finished! Check My Slop in the Slop Store.")
                    : String(reply.suffix(500))

                self.model.messages.append(SlopperMessage(
                    role: .assistant,
                    text: compactReply,
                    createdToolID: newID,
                    createdToolName: newName
                ))
                self.model.isGenerating = false
                self.model.liveLogLine = ""
                self.badge = .done
                self.host?.notifyClosedShelf(
                    toolID: self.id,
                    badge: .done,
                    message: newName.map { "Built tool: \($0)" } ?? "Slopper finished building"
                )
            } catch is CancellationError {
                self.model.isGenerating = false
                self.model.liveLogLine = ""
                self.badge = nil
            } catch {
                self.model.isGenerating = false
                self.model.liveLogLine = ""
                self.model.errorText = "\(agent.kind.displayName) failed: \(error.localizedDescription)"
                self.badge = .failed
            }
        }
    }

    private func existingDropInToolIDs() -> [String] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: ShelfPaths.dropInTools, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("tool.json")),
                  let m = try? JSONDecoder().decode(DropInManifest.self, from: data) else { return nil }
            return m.id
        }
    }

    private func readManifestName(id: String) -> String? {
        let url = ShelfPaths.dropInTools.appendingPathComponent(id).appendingPathComponent("tool.json")
        guard let data = try? Data(contentsOf: url),
              let m = try? JSONDecoder().decode(DropInManifest.self, from: data) else { return nil }
        return m.name
    }
}
