import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

struct SlopperView: View {
    @ObservedObject var model: SlopperModel
    var onRescan: () -> Void
    var onConnect: (DetectedCodingAgent) -> Void
    var onSend: () -> Void
    var onCancel: () -> Void
    var onOpenTool: (String) -> Void
    var onCloudSetup: () -> Void
    var onLocalSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let agent = model.connectedAgent {
                chatWorkspace(agent)
            } else if !model.detectedAgents.isEmpty {
                connectDetectedAgentView
            } else {
                noAgentOnboardingView
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
    }

    // MARK: State 1 — No Local Coding Agent Detected (Guided Gemini Setup)

    private var noAgentOnboardingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SlopprIconView(size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect a local AI coding agent")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Sloppr needs an AI coding agent with local computer access (like Gemini CLI, Claude Code, Codex, or OpenCode) to code and install tools into My Slop.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().opacity(0.25)

            VStack(alignment: .leading, spacing: 6) {
                Text("Want Gemini to guide you through setting this up?")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("Cloud agents work on any Mac (including free tiers like Gemini CLI). Local setup depends on your Mac's hardware: \(model.hardware.shortSummary).")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    ShelfCapsuleButton("Cloud Setup (Free & Paid)", symbol: "cloud.fill", tint: .blue, action: onCloudSetup)
                    ShelfCapsuleButton("Free Local Setup", symbol: "desktopcomputer", tint: .purple, action: onLocalSetup)
                }
                .padding(.top, 2)
            }

            HStack {
                Text("Already installed one?")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                ShelfCapsuleButton("Re-scan", symbol: "arrow.clockwise", action: onRescan)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    // MARK: State 2 — Detected Installed Agents (Choose One to Connect)

    private var connectDetectedAgentView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local coding agents found")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Choose which AI agent Sloppr should use to vibe-code your personal tools.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(action: onRescan) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("Re-scan installed agents")
            }

            VStack(spacing: 6) {
                ForEach(model.detectedAgents) { agent in
                    HStack(spacing: 10) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.purple)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.purple.opacity(0.2)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(agent.kind.displayName).font(.system(size: 12.5, weight: .semibold))
                            Text(agent.kind.tagline).font(.system(size: 10.5)).foregroundColor(.secondary)
                        }
                        Spacer()
                        ShelfCapsuleButton("Connect", tint: .purple) {
                            onConnect(agent)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.cardFill))
                }
            }

            HStack(spacing: 8) {
                Text("Need another option?")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Spacer()
                Button("Cloud Guide", action: onCloudSetup)
                    .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundColor(.blue)
                Text("·").foregroundColor(.secondary)
                Button("Local Guide", action: onLocalSetup)
                    .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundColor(.purple)
            }
        }
    }

    // MARK: State 3 — Connected Vibe-Coding Chat Workspace

    private func chatWorkspace(_ agent: DetectedCodingAgent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("Connected to \(agent.kind.displayName)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("Installs to My Slop")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if model.messages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Describe a personal tool to build")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Slopper automatically sends your request with Slop Shelf's design tokens and drop-in tool spec, then loads the result into My Slop.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        suggestionChip("Pomodoro timer")
                        suggestionChip("Image to WebP")
                        suggestionChip("JSON formatter")
                    }
                    .padding(.top, 2)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.messages) { msg in
                            VStack(alignment: msg.role == .user ? .trailing : .leading, spacing: 6) {
                                Text(msg.text)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.white)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(msg.role == .user ? Color.purple.opacity(0.35) : ShelfTheme.cardFill)
                                    )
                                if let newID = msg.createdToolID {
                                    ShelfCapsuleButton("Open \(msg.createdToolName ?? newID)", symbol: "arrow.up.forward.app", tint: .green) {
                                        onOpenTool(newID)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: msg.role == .user ? .trailing : .leading)
                        }
                    }
                }
                .frame(maxHeight: 170)
            }

            if model.isGenerating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.liveLogLine.isEmpty ? "Vibe-coding tool…" : model.liveLogLine)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(action: onCancel) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(ShelfTheme.errorCoral)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel generation")
                }
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(ShelfTheme.rowFill))
            }

            if !model.errorText.isEmpty {
                ShelfErrorBanner(model.errorText)
            }

            // Composer bar
            HStack(spacing: 8) {
                TextField("", text: $model.inputText, prompt: Text("Ask Slopper to build a tool…").foregroundColor(.gray))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .shelfGlass(Capsule())
                    .onSubmit { onSend() }

                ShelfRoundButton(
                    symbol: model.isGenerating ? "stop.fill" : "arrow.up",
                    name: model.isGenerating ? "Stop" : "Build tool",
                    tint: model.isGenerating ? .red : .purple,
                    size: 32
                ) {
                    if model.isGenerating { onCancel() } else { onSend() }
                }
            }
        }
    }

    private func suggestionChip(_ text: String) -> some View {
        Button { model.inputText = "Build a \(text) tool for my shelf" } label: {
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.secondary)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Slopper Tool-Specific Settings -----------------------------------------

struct SlopperSettingsView: View {
    @ObservedObject var model: SlopperModel
    var onRescan: () -> Void
    var onDisconnect: () -> Void
    var onClearChat: () -> Void
    var onCloudSetup: () -> Void
    var onLocalSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let agent = model.connectedAgent {
                ShelfSettingsRow("Connected Agent", detail: agent.kind.displayName) {
                    ShelfSymbolButton(
                        symbol: "arrow.left.arrow.right",
                        tooltip: "Switch coding agent",
                        action: onDisconnect
                    )
                }
            }
            ShelfSettingsRow("Scan Local Coding Agents", detail: "\(model.detectedAgents.count) detected") {
                ShelfSymbolButton(
                    symbol: "arrow.clockwise",
                    tooltip: "Re-scan for installed AI coding agents",
                    action: onRescan
                )
            }
            ShelfSettingsRow("Cloud Setup Guide") {
                ShelfSymbolButton(
                    symbol: "cloud",
                    tooltip: "Open Gemini cloud setup guide",
                    action: onCloudSetup
                )
            }
            ShelfSettingsRow("Local Setup Guide") {
                ShelfSymbolButton(
                    symbol: "desktopcomputer",
                    tooltip: "Open Gemini local setup guide",
                    action: onLocalSetup
                )
            }
            if !model.messages.isEmpty {
                ShelfSettingsRow("Clear Chat History") {
                    ShelfSymbolButton(
                        symbol: "trash",
                        tooltip: "Clear Sloppr chat history",
                        action: onClearChat
                    )
                }
            }
        }
    }
}
