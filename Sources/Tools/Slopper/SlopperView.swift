import AppKit
import ShelfCore
import ShelfUI
import SwiftUI

struct SlopperView: View {
    @ObservedObject var model: SlopperModel
    var onRescan: () -> Void
    var onSelectDesktopApp: (DetectedDesktopAgent) -> Void
    var onConnectCLI: (DetectedCodingAgent) -> Void
    var onStartBuild: () -> Void
    var onCancelHandoff: (HandoffSession) -> Void
    var onReopenHandoff: (SlopDraftItem) -> Void
    var onTestDraft: (SlopDraftItem) -> Void
    var onToggleTestInShelf: (SlopDraftItem, Bool) -> Void
    var onOpenDevToolOnShelf: (SlopDraftItem) -> Void
    var onReloadPreview: () -> Void
    var onClosePreview: () -> Void
    var onPublishDraft: (SlopDraftItem) -> Void
    var onDiscardDraft: (SlopDraftItem) -> Void
    var onOpenShippedTool: (String) -> Void
    var onEditTool: (String, ToolIssue?) -> Void
    var onRestoreSnapshot: (String, ToolSnapshot) -> Void
    var onBeginSubmitToStore: (URL, Bool, Int?, String?) -> Void
    var onConfirmSubmitToStore: () -> Void
    var onRefreshIssues: () -> Void
    var onSendCLI: () -> Void
    var onCancelCLI: () -> Void
    var onCloudSetup: () -> Void
    var onLocalSetup: () -> Void

    @State private var expandedIssueToolID: String? = nil
    @State private var copiedPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let target = model.submittingTarget {
                storeSubmissionSheet(target)
            } else if let previewTool = model.previewTool,
                      let draft = model.drafts.first(where: { $0.id == model.previewingDraftID }) {
                draftPreviewWorkspace(draft: draft, tool: previewTool)
            } else if let handoff = model.activeHandoff {
                handoffGuidedOverlay(handoff)
            } else if model.showAgentPicker || (model.selectedDesktopApp == nil && !model.useCLIBackup) {
                agentChooserView
            } else if model.useCLIBackup, let cliAgent = model.connectedAgent {
                cliBackupWorkspace(cliAgent)
            } else {
                mainStudioView
            }
        }
        .padding(ShelfTheme.bodyInsets)
        .frame(width: ShelfSizeClass.standard.width)
    }

    // MARK: Main Studio (Build / Shipped Slop)

    private var mainStudioView: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top bar: 2-tab switcher + Active Desktop App pill
            HStack(spacing: 6) {
                tabPill(
                    title: model.drafts.isEmpty ? "Start Slopping" : "Start Slopping (\(model.drafts.count))",
                    tab: .build
                )
                tabPill(
                    title: model.shippedTools.isEmpty ? "Shipped Slop" : "Shipped Slop (\(model.shippedTools.count))",
                    badgeCount: model.totalOpenIssues,
                    tab: .shipped
                )
                Spacer()
                if let app = model.selectedDesktopApp {
                    Button { model.showAgentPicker = true } label: {
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(app.kind.displayName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.9))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                    .help("Switch agent app or use CLI backup")
                }
            }

            if !model.statusBanner.isEmpty {
                ShelfBanner(model.statusBanner, style: .success) { model.statusBanner = "" }
            }
            if !model.errorText.isEmpty {
                ShelfErrorBanner(model.errorText, onDismiss: { model.errorText = "" })
            }

            switch model.selectedTab {
            case .build:
                buildTabContent
            case .shipped:
                shippedTabContent
            }
        }
    }

    private func tabPill(title: String, badgeCount: Int = 0, tab: SlopperTab) -> some View {
        let active = model.selectedTab == tab
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { model.selectedTab = tab }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(Capsule().fill(Color.orange))
                }
            }
            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
            .foregroundColor(active ? .white : .secondary)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(active ? 0.16 : 0.05)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Tab 1 — Build (Rough Idea Composer + Slop In Progress)

    private var buildTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Ask for a tool")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Keep it short and rough - \(model.selectedDesktopApp?.kind.displayName ?? "your agent") will grill you to flesh out the details and check the same tool doesn't already exist in the Slop Store.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    TextField("", text: $model.ideaText, prompt: Text("e.g. Quick image resizer, Pomodoro timer…").foregroundColor(.gray))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .shelfGlass(Capsule())
                        .onSubmit { onStartBuild() }

                    ShelfRoundButton(
                        symbol: "arrow.up.right",
                        name: "Start build in \(model.selectedDesktopApp?.kind.displayName ?? "agent")",
                        tint: .purple,
                        size: 32,
                        action: onStartBuild
                    )
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))

            // Slop In Progress section
            if !model.drafts.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("Slop In Progress")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("Staged until you publish")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.8))
                    }

                    ScrollView(.vertical) {
                        VStack(spacing: 7) {
                            ForEach(model.drafts) { draft in
                                draftCard(draft)
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }
        }
    }

    private func draftCard(_ draft: SlopDraftItem) -> some View {
        let phaseColor: Color = {
            switch draft.effectivePhase {
            case .planning: return .blue
            case .building: return .purple
            case .readyToTest: return .green
            case .needsFix: return .orange
            }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                draftIcon(draft)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(draft.displayAccent.color.opacity(0.20)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(draft.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(draft.isStoreUpdate ? "Store Update" : draft.effectivePhase.label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(phaseColor)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Capsule().fill(phaseColor.opacity(0.18)))
                    }
                    Text(draft.status.step)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)

                ShelfSymbolButton(symbol: "arrow.up.forward.app", tooltip: "Show handoff instructions & re-copy prompt") {
                    onReopenHandoff(draft)
                }
                ShelfSymbolButton(symbol: "trash", tooltip: "Discard draft") {
                    onDiscardDraft(draft)
                }
            }

            if draft.isReadyToTest {
                let isTestingInShelf = model.testingInShelfDraftIDs.contains(draft.id)
                HStack(spacing: 8) {
                    Image(systemName: "hammer.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(isTestingInShelf ? .orange : .secondary)
                    Text("Test in shelf")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.white)
                    if isTestingInShelf {
                        ShelfDevBadge(compact: true)
                    }
                    Spacer()
                    Toggle("Test in shelf", isOn: Binding(
                        get: { model.testingInShelfDraftIDs.contains(draft.id) },
                        set: { onToggleTestInShelf(draft, $0) }
                    ))
                    .toggleStyle(ShelfSwitchStyle())
                    .labelsHidden()
                    .help("Place this in-development tool at the end of your shelf so you can test it live")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isTestingInShelf ? Color.orange.opacity(0.12) : Color.white.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(isTestingInShelf ? Color.orange.opacity(0.32) : Color.clear, lineWidth: 0.75)
                )

                HStack(spacing: 6) {
                    if isTestingInShelf {
                        ShelfCapsuleButton("Open on Shelf", symbol: "arrow.right.circle.fill", tint: .orange) {
                            onOpenDevToolOnShelf(draft)
                        }
                    } else {
                        ShelfCapsuleButton("Preview", symbol: "play.fill", tint: .blue) {
                            onTestDraft(draft)
                        }
                    }
                    if draft.isStoreUpdate {
                        ShelfCapsuleButton("Push Update PR", symbol: "arrow.up.circle.fill", tint: .green) {
                            onBeginSubmitToStore(draft.folderURL, true, draft.status.issueNumber, draft.id)
                        }
                    } else {
                        ShelfCapsuleButton("Publish to My Slop", symbol: "checkmark.circle.fill", tint: .green) {
                            onPublishDraft(draft)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Text("Waiting for tool.json & entrypoint…")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Open Folder") {
                        NSWorkspace.shared.open(draft.folderURL)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
    }

    // MARK: Tab 2 — Shipped Slop (Personal + Store-Graduated Creator Tools)

    private var shippedTabContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tools you built - fix, iterate and submit for inclusion in the Slop Store.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Spacer()
                if model.shippedTools.contains(where: \.isInSlopStore) {
                    Button(action: onRefreshIssues) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Check GitHub for new user issues on your Store tools")
                }
            }

            if model.shippedTools.isEmpty {
                VStack(spacing: 6) {
                    Text("No shipped tools yet")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Once you test a draft and publish it to My Slop, it will appear here for future edits, rollbacks, and Slop Store submission.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(model.shippedTools) { item in
                            shippedCard(item)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
    }

    private func shippedCard(_ item: ShippedSlopItem) -> some View {
        let issues = model.issuesByToolID[item.id] ?? []
        let issuesExpanded = expandedIssueToolID == item.id

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                shippedIcon(item)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill((item.manifest.accent?.color ?? .purple).opacity(0.20)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.manifest.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text("v\(item.manifest.version)")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(.secondary)
                        if item.isInSlopStore {
                            Text("Slop Store")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.blue)
                                .padding(.horizontal, 5)
                                .frame(height: 15)
                                .background(Capsule().fill(Color.blue.opacity(0.18)))
                        }
                    }
                    Text(item.manifest.tagline)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)

                ShelfCapsuleButton("Open") {
                    onOpenShippedTool(item.id)
                }
            }

            HStack(spacing: 6) {
                ShelfCapsuleButton(item.isInSlopStore ? "Update / Fix" : "Edit / Fix", symbol: "wrench.and.screwdriver", tint: .purple) {
                    onEditTool(item.id, nil)
                }

                if !item.isInSlopStore {
                    ShelfCapsuleButton("Submit to Store", symbol: "paperplane.fill", tint: .blue) {
                        onBeginSubmitToStore(item.folderURL, false, nil, nil)
                    }
                }

                if !issues.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            expandedIssueToolID = issuesExpanded ? nil : item.id
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.bubble.fill")
                            Text("\(issues.count) \(issues.count == 1 ? "issue" : "issues")")
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.orange.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    .help("View open user bug reports / feature requests")
                }

                Spacer(minLength: 0)

                if !item.snapshots.isEmpty {
                    Menu {
                        ForEach(item.snapshots) { snap in
                            Button("Restore \(snap.displayDate) (v\(snap.version))") {
                                onRestoreSnapshot(item.id, snap)
                            }
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.orange)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.orange.opacity(0.18)))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Restore a previous build snapshot")
                }
            }

            if issuesExpanded && !issues.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Divider().opacity(0.22)
                    ForEach(issues) { issue in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("#\(issue.number) \(issue.title)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(2)
                                if !issue.body.isEmpty {
                                    Text(issue.body)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 4)
                            ShelfCapsuleButton("Fix", symbol: "hammer", tint: .orange) {
                                onEditTool(item.id, issue)
                            }
                        }
                        .padding(7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ShelfTheme.cardFill))
    }

    // MARK: Guided Handoff Pop-Up (New Build & Edit / Fix Sessions)

    private func handoffGuidedOverlay(_ session: HandoffSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start new chat and paste in prompt to begin")
                        .font(.system(size: 13.5, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(handoffSubtitle(session))
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button("Done") { model.activeHandoff = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
            }

            if case .editPersonal(let snap) = session.kind, let snap {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10.5))
                        .foregroundColor(.green)
                    Text("Rollback snapshot saved (\(snap.displayDate)) in case anything breaks.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 8) {
                if case .editPersonal = session.kind {
                    // Never delete an existing published tool on cancel
                } else {
                    ShelfCapsuleButton("Cancel", symbol: "trash", tint: .red) {
                        onCancelHandoff(session)
                    }
                    .help("Cancel this build, delete the draft folder, and remove the Slop In Progress card")
                    Spacer(minLength: 4)
                }

                ShelfCapsuleButton(copiedPrompt ? "Copied" : "Copy Prompt", symbol: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.prompt, forType: .string)
                    copiedPrompt = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedPrompt = false }
                }
                Spacer(minLength: 4)
                ShelfCapsuleButton("Open \(session.agent.kind.displayName)", symbol: "arrow.up.forward.app", tint: .blue) {
                    SlopperEngine.launchDesktopAgent(session.agent, folderURL: session.folderURL, prompt: session.prompt)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    private func handoffSubtitle(_ session: HandoffSession) -> String {
        switch session.kind {
        case .newDraft: return "Prompt copied · tracking live in Slop In Progress"
        case .editPersonal: return "Editing “\(session.title)” in place · snapshot saved"
        case .updateStore(let issue):
            if let issue { return "Store update fork for Issue #\(issue.number)" }
            return "Store update fork · live Store version stays untouched"
        }
    }

    // MARK: Inline Draft Test Preview

    private func draftPreviewWorkspace(draft: SlopDraftItem, tool: DropInTool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onClosePreview) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()
                Text("Testing: \(draft.displayName)")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer()

                ShelfSymbolButton(symbol: "arrow.clockwise", tooltip: "Reload draft preview", action: onReloadPreview)
            }

            tool.makeView()
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                let isTesting = model.testingInShelfDraftIDs.contains(draft.id)
                Image(systemName: "hammer.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(isTesting ? .orange : .secondary)
                Text("Test in shelf")
                    .font(.system(size: 11.5, weight: .medium))
                if isTesting {
                    ShelfDevBadge(compact: true)
                }
                Spacer()
                Toggle("Test in shelf", isOn: Binding(
                    get: { model.testingInShelfDraftIDs.contains(draft.id) },
                    set: { onToggleTestInShelf(draft, $0) }
                ))
                .toggleStyle(ShelfSwitchStyle())
                .labelsHidden()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))

            HStack(spacing: 8) {
                ShelfCapsuleButton("Back to Agent", symbol: "arrow.up.forward.app") {
                    onReopenHandoff(draft)
                }
                Spacer()
                if draft.isStoreUpdate {
                    ShelfCapsuleButton("Push Update PR", symbol: "arrow.up.circle.fill", tint: .green) {
                        onBeginSubmitToStore(draft.folderURL, true, draft.status.issueNumber, draft.id)
                    }
                } else {
                    ShelfCapsuleButton("Publish to My Slop", symbol: "checkmark.circle.fill", tint: .green) {
                        onPublishDraft(draft)
                    }
                }
            }
        }
    }

    // MARK: Slop Store GitHub PR Submission Sheet

    private func storeSubmissionSheet(_ target: SlopperModel.SubmissionTarget) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.isStoreUpdate ? "Push Update to Slop Store" : "Submit to Slop Store")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Opens a GitHub Pull Request on BenCathro/SlopShelf for review.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Cancel") { model.submittingTarget = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.secondary)
            }

            if let m = target.check.manifest {
                HStack(spacing: 8) {
                    Image(systemName: m.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.blue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(m.name) v\(m.version)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("\(target.check.fileCount) files · \(max(1, target.check.totalBytes / 1024)) KB")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
            }

            ForEach(target.check.errors, id: \.self) { err in
                ShelfErrorBanner(err)
            }
            ForEach(target.check.warnings, id: \.self) { warn in
                ShelfBanner(warn, style: .warning)
            }

            if !model.errorText.isEmpty {
                ShelfErrorBanner(model.errorText, onDismiss: { model.errorText = "" })
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField("", text: $model.authorName, prompt: Text("Your name or handle").foregroundColor(.gray))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).frame(height: 28)
                    .shelfGlass(Capsule())

                TextField("", text: $model.submissionSummary, prompt: Text(target.isStoreUpdate ? "What changed in this update?" : "Short note for review (optional)").foregroundColor(.gray))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).frame(height: 28)
                    .shelfGlass(Capsule())
            }

            HStack {
                Spacer()
                ShelfCapsuleButton(
                    model.isSubmittingPR ? "Submitting PR…" : "Submit Pull Request",
                    symbol: "paperplane.fill",
                    tint: .blue
                ) {
                    guard target.check.canSubmit && !model.isSubmittingPR else { return }
                    onConfirmSubmitToStore()
                }
                .opacity(target.check.canSubmit ? 1 : 0.45)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
    }

    // MARK: Agent App Chooser + Setup Guides + CLI Backup

    private var agentChooserView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SlopprIconView(size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.detectedDesktopApps.isEmpty ? "Install an agent desktop app" : "Choose your agent app")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Sloppr hands off planning & building to an agent app with local file access.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if model.selectedDesktopApp != nil && model.showAgentPicker {
                    Button("Done") { model.showAgentPicker = false }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                } else {
                    ShelfSymbolButton(symbol: "arrow.clockwise", tooltip: "Re-scan installed agent apps", action: onRescan)
                }
            }

            if !model.detectedDesktopApps.isEmpty {
                VStack(spacing: 6) {
                    ForEach(model.detectedDesktopApps) { app in
                        let active = !model.useCLIBackup && model.selectedDesktopApp?.id == app.id
                        HStack(spacing: 10) {
                            Image(systemName: app.kind.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.purple)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.purple.opacity(0.2)))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.kind.displayName).font(.system(size: 12.5, weight: .semibold))
                                Text(app.kind.tagline).font(.system(size: 10.5)).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            ShelfCapsuleButton(active ? "Selected" : "Use", tint: active ? .green : .purple) {
                                onSelectDesktopApp(app)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.cardFill))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No desktop agent app found yet")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Install Antigravity, Claude Desktop, Cursor, or Codex — or set up a free local Qwen4-35B-A3B agent via Splash/oMLX (\(model.hardware.shortSummary)).")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ShelfTheme.cardFill))
            }

            // Setup Guides (Cloud Agent Apps & Free Local Qwen4 + Splash/oMLX)
            HStack(spacing: 8) {
                ShelfCapsuleButton("Cloud Agent Setup", symbol: "cloud.fill", tint: .blue, action: onCloudSetup)
                ShelfCapsuleButton("Local Qwen4 Setup", symbol: "desktopcomputer", tint: .purple, action: onLocalSetup)
            }

            // Secondary CLI Backup Section
            if !model.detectedAgents.isEmpty {
                Divider().opacity(0.22)
                VStack(alignment: .leading, spacing: 5) {
                    Text("CLI Backup (advanced / headless)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.detectedAgents) { cli in
                                Button {
                                    onConnectCLI(cli)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "terminal")
                                            .font(.system(size: 9.5))
                                        Text(cli.kind.displayName)
                                            .font(.system(size: 10.5, weight: .medium))
                                    }
                                    .foregroundColor(.white.opacity(0.85))
                                    .padding(.horizontal, 9).frame(height: 24)
                                    .background(Capsule().fill(Color.white.opacity(0.08)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Secondary CLI Backup Workspace

    private func cliBackupWorkspace(_ agent: DetectedCodingAgent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("CLI Backup: \(agent.kind.displayName)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button("Switch to Desktop App") {
                    model.useCLIBackup = false
                    model.showAgentPicker = model.selectedDesktopApp == nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.purple)
            }

            if model.messages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Direct CLI tool builder")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Runs \(agent.kind.displayName) headlessly inside Tools/ with your login shell environment.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
                .padding(10)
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
                                        onOpenShippedTool(newID)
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
                    Text(model.liveLogLine.isEmpty ? "Building tool…" : model.liveLogLine)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(action: onCancelCLI) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(ShelfTheme.errorCoral)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel generation")
                }
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(ShelfTheme.rowFill))
            }

            if !model.errorText.isEmpty {
                ShelfErrorBanner(model.errorText, onDismiss: { model.errorText = "" })
            }

            HStack(spacing: 8) {
                TextField("", text: $model.inputText, prompt: Text("Ask \(agent.kind.displayName) to build a tool…").foregroundColor(.gray))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .shelfGlass(Capsule())
                    .onSubmit { onSendCLI() }

                ShelfRoundButton(
                    symbol: model.isGenerating ? "stop.fill" : "arrow.up",
                    name: model.isGenerating ? "Stop" : "Build tool",
                    tint: model.isGenerating ? .red : .purple,
                    size: 32
                ) {
                    if model.isGenerating { onCancelCLI() } else { onSendCLI() }
                }
            }
        }
    }

    // MARK: Small Helpers

    @ViewBuilder
    private func draftIcon(_ draft: SlopDraftItem) -> some View {
        if let url = draft.customIconURL, let img = NSImage(contentsOf: url) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
        } else {
            Image(systemName: draft.displaySymbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(draft.displayAccent.color)
        }
    }

    @ViewBuilder
    private func shippedIcon(_ item: ShippedSlopItem) -> some View {
        if let url = item.customIconURL, let img = NSImage(contentsOf: url) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(width: 16, height: 16)
        } else {
            Image(systemName: item.manifest.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(item.manifest.accent?.color ?? .purple)
        }
    }
}

// MARK: - Sloppr Tool-Specific Settings ------------------------------------------

struct SlopperSettingsView: View {
    @ObservedObject var model: SlopperModel
    var onRescan: () -> Void
    var onSwitchAgent: () -> Void
    var onOpenDraftsFolder: () -> Void
    var onClearChat: () -> Void
    var onCloudSetup: () -> Void
    var onLocalSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let activeName = model.useCLIBackup
                ? (model.connectedAgent?.kind.displayName ?? "CLI")
                : (model.selectedDesktopApp?.kind.displayName ?? "None selected")

            ShelfSettingsRow("Preferred Agent", detail: activeName) {
                ShelfSymbolButton(
                    symbol: "arrow.left.arrow.right",
                    tooltip: "Switch desktop agent app or CLI backup",
                    action: onSwitchAgent
                )
            }
            ShelfSettingsRow("Scan Agent Apps & CLIs", detail: "\(model.detectedDesktopApps.count) apps · \(model.detectedAgents.count) CLIs") {
                ShelfSymbolButton(
                    symbol: "arrow.clockwise",
                    tooltip: "Re-scan installed agent apps and CLI tools",
                    action: onRescan
                )
            }
            ShelfSettingsRow("Open Drafts Folder") {
                ShelfSymbolButton(
                    symbol: "folder",
                    tooltip: "Reveal Slop In Progress Drafts folder in Finder",
                    action: onOpenDraftsFolder
                )
            }
            ShelfSettingsRow("Cloud Agent Setup Guide") {
                ShelfSymbolButton(
                    symbol: "cloud",
                    tooltip: "Compare desktop agent apps with local file access",
                    action: onCloudSetup
                )
            }
            ShelfSettingsRow("Local Qwen4 + Splash Guide") {
                ShelfSymbolButton(
                    symbol: "desktopcomputer",
                    tooltip: "Guided Qwen4-35B-A3B + Splash/oMLX setup for your Mac",
                    action: onLocalSetup
                )
            }
            if !model.messages.isEmpty {
                ShelfSettingsRow("Clear CLI Chat History") {
                    ShelfSymbolButton(
                        symbol: "trash",
                        tooltip: "Clear Sloppr CLI chat history",
                        action: onClearChat
                    )
                }
            }
        }
    }
}
