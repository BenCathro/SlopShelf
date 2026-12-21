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
    var onToggleTestInShelf: (SlopDraftItem, Bool) -> Void
    var onOpenDevToolOnShelf: (SlopDraftItem) -> Void
    var onSetTestItemStatus: (SlopDraftItem, String, DraftTestItemStatus) -> Void
    var onSetTestItemNote: (SlopDraftItem, String, String) -> Void
    var onOpenFixDraft: (SlopDraftItem) -> Void
    var onCopyAndOpenFixAgent: () -> Void
    var onCloseFixDraft: () -> Void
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
    var onClearError: () -> Void
    var onCloudSetup: () -> Void
    var onLocalSetup: () -> Void

    @State private var expandedIssueToolID: String? = nil
    @State private var copiedPrompt = false
    @State private var copiedFixPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let target = model.submittingTarget {
                storeSubmissionSheet(target)
            } else if let fixing = model.fixingDraft {
                fixDraftChatView(fixing)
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
                ShelfErrorBanner(model.errorText, onDismiss: onClearError)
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
                    .frame(maxHeight: 300)
                }
            }
        }
    }

    private func draftCard(_ draft: SlopDraftItem) -> some View {
        let isTestingInShelf = model.testingInShelfDraftIDs.contains(draft.id)
        let checklist = draft.resolvedTestChecklist
        let results = model.testResultsByDraftID[draft.id] ?? [:]
        let hasGeneralNote = !(model.generalNotesByDraftID[draft.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let passedCount = checklist.filter { results[$0]?.status == .passed }.count
        let failedCount = checklist.filter { results[$0]?.status == .failed }.count
        let allPassed = !checklist.isEmpty && passedCount == checklist.count && failedCount == 0
        let isExpanded = draft.isReadyToTest && model.expandedDraftIDs.contains(draft.id)

        let badgeText: String = {
            if draft.isStoreUpdate { return "Store Update" }
            if draft.isReadyToTest && allPassed { return "Ready to Publish" }
            return draft.effectivePhase.label
        }()

        let phaseColor: Color = {
            switch draft.effectivePhase {
            case .planning: return .blue
            case .building: return ShelfTheme.slopprDevColor
            case .readyToTest: return .green
            case .needsFix: return .orange
            }
        }()

        let bodyLine: String = {
            guard draft.isReadyToTest else { return draft.status.step }
            if allPassed {
                return "All tests passed — ready for your shelf"
            }
            return "Test with the hammer & fix with the spanner"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            // Top tool bar (fixed, always visible)
            HStack(spacing: 9) {
                draftIcon(draft)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill((isTestingInShelf ? ShelfTheme.slopprDevColor : draft.displayAccent.color).opacity(0.22)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(draft.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(phaseColor)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Capsule().fill(phaseColor.opacity(0.18)))
                    }
                    Text(bodyLine)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if draft.isReadyToTest {
                        // Hammer button: mounts & launches test in shelf (toggles Sloppr purple test mode)
                        Button {
                            onToggleTestInShelf(draft, !isTestingInShelf)
                        } label: {
                            Image(systemName: "hammer.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(isTestingInShelf ? .white : ShelfTheme.slopprDevColor)
                                .frame(width: 28, height: 26)
                                .background(
                                    Capsule().fill(
                                        isTestingInShelf
                                            ? ShelfTheme.slopprDevColor
                                            : ShelfTheme.slopprDevColor.opacity(0.22)
                                    )
                                )
                                .overlay(
                                    Capsule().stroke(
                                        ShelfTheme.slopprDevColor.opacity(isTestingInShelf ? 0.95 : 0.45),
                                        lineWidth: 0.75
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(isTestingInShelf
                              ? "Testing in shelf — click to stop testing"
                              : "Test \(draft.displayName) live in your shelf")
                        .accessibilityLabel(isTestingInShelf ? "Stop testing \(draft.displayName)" : "Test \(draft.displayName) in shelf")

                        // Spanner / Edit-Fix button directly beside the hammer
                        Button {
                            onOpenFixDraft(draft)
                        } label: {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor((failedCount > 0 || hasGeneralNote) ? .white : .white.opacity(0.88))
                                .frame(width: 26, height: 26)
                                .background(
                                    Circle().fill(
                                        failedCount > 0
                                            ? Color.red.opacity(0.75)
                                            : (hasGeneralNote ? ShelfTheme.slopprDevColor.opacity(0.65) : Color.white.opacity(0.11))
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(failedCount > 0
                              ? "Fix \(failedCount) failed \(failedCount == 1 ? "test" : "tests") in chat"
                              : (hasGeneralNote ? "Send your general testing notes to fix/tweak in chat" : "Describe a problem or tweak and open your agent to fix"))
                        .accessibilityLabel("Fix \(draft.displayName)")
                    } else {
                        ShelfSymbolButton(symbol: "arrow.up.forward.app", tooltip: "Show handoff instructions & re-copy prompt") {
                            onReopenHandoff(draft)
                        }
                    }

                    ShelfSymbolButton(symbol: "trash", tooltip: "Discard draft") {
                        onDiscardDraft(draft)
                    }
                }
            }

            if draft.isReadyToTest {
                // Collapsible Testing Checklist box (collapsed by default; clicking bar expands/collapses items)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Testing Checklist")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(ShelfTheme.slopprDevColor)
                                Text("\(passedCount)/\(checklist.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.secondary)
                                if failedCount > 0 {
                                    Text("· \(failedCount) failed")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(Color(red: 1, green: 0.45, blue: 0.42))
                                }
                            }
                            Text("Complete all tests. Fix the issues. Put on your shelf when done.")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            if isExpanded {
                                model.expandedDraftIDs.remove(draft.id)
                            } else {
                                model.expandedDraftIDs.insert(draft.id)
                            }
                        }
                    }

                    if isExpanded {
                        Divider().opacity(0.18)

                        ForEach(checklist, id: \.self) { item in
                            let itemResult = results[item] ?? DraftTestItemResult()
                            let status = itemResult.status

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .top, spacing: 7) {
                                    Text(item)
                                        .font(.system(size: 11, weight: status == .passed ? .regular : .medium))
                                        .foregroundColor(
                                            status == .passed
                                                ? .secondary
                                                : (status == .failed ? Color(red: 1, green: 0.58, blue: 0.55) : .white.opacity(0.92))
                                        )
                                        .strikethrough(status == .passed, color: .secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    HStack(spacing: 4) {
                                        // Pass toggle button
                                        Button {
                                            onSetTestItemStatus(draft, item, .passed)
                                        } label: {
                                            Image(systemName: status == .passed ? "checkmark.circle.fill" : "checkmark.circle")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundColor(status == .passed ? .green : .secondary.opacity(0.7))
                                                .frame(width: 22, height: 22)
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(status == .passed ? "Passed (click to reset)" : "Mark test as passed")
                                        .accessibilityLabel("Pass: \(item)")

                                        // Fail toggle button
                                        Button {
                                            onSetTestItemStatus(draft, item, .failed)
                                        } label: {
                                            Image(systemName: status == .failed ? "xmark.circle.fill" : "xmark.circle")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundColor(status == .failed ? Color(red: 1, green: 0.36, blue: 0.34) : .secondary.opacity(0.7))
                                                .frame(width: 22, height: 22)
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .help(status == .failed ? "Failed (click to reset)" : "Mark test as failed")
                                        .accessibilityLabel("Fail: \(item)")
                                    }
                                }

                                if status == .failed {
                                    TextField(
                                        "",
                                        text: Binding(
                                            get: { model.testResultsByDraftID[draft.id]?[item]?.note ?? "" },
                                            set: { onSetTestItemNote(draft, item, $0) }
                                        ),
                                        prompt: Text("Explain failure then move on to next test.").foregroundColor(.gray.opacity(0.85))
                                    )
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.red.opacity(0.12))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(Color.red.opacity(0.32), lineWidth: 0.75)
                                    )
                                }
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        status == .failed
                                            ? Color.red.opacity(0.07)
                                            : Color.white.opacity(status == .passed ? 0.03 : 0.06)
                                    )
                            )
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ShelfTheme.slopprDevColor.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(ShelfTheme.slopprDevColor.opacity(0.24), lineWidth: 0.75)
                )

                // Publish prompt unlocks ONLY once every test item is marked Passed
                if allPassed {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(draft.isStoreUpdate
                                 ? "Ready to push update?"
                                 : "Publish to your Slop Shelf?")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                            Text("All tests passed — graduate out of testing.")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 4)
                        if draft.isStoreUpdate {
                            ShelfCapsuleButton("Push Update PR", symbol: "arrow.up.circle.fill", tint: .green) {
                                onBeginSubmitToStore(draft.folderURL, true, draft.status.issueNumber, draft.id)
                            }
                        } else {
                            ShelfCapsuleButton("Publish", symbol: "checkmark.circle.fill", tint: .green) {
                                onPublishDraft(draft)
                            }
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.green.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(Color.green.opacity(0.30), lineWidth: 0.75)
                    )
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
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isTestingInShelf ? ShelfTheme.slopprDevColor.opacity(0.38) : Color.clear, lineWidth: 0.9)
        )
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

    // MARK: Edit / Fix Chat Prompt Composer

    private func fixDraftChatView(_ draft: SlopDraftItem) -> some View {
        let agentName = model.selectedDesktopApp?.kind.displayName ?? "your agent"
        let buttonTitle: String = {
            if copiedFixPrompt {
                return model.selectedDesktopApp != nil ? "Copied · Opening \(agentName)…" : "Copied!"
            }
            return model.selectedDesktopApp != nil ? "Copy & Open \(agentName)" : "Copy Fix Prompt"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: onCloseFixDraft) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(ShelfTheme.slopprDevColor)
                    Text("Edit / Fix \(draft.displayName)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer()
            }

            Text("Describe the problem or tweak below if required. Hit the button, start a new chat in \(agentName) and paste in the prompt. Sloppr sets the local folder path and fix instructions automatically.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.fixPrefillBanner.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.system(size: 10.5))
                        .foregroundColor(ShelfTheme.slopprDevColor)
                    Text(model.fixPrefillBanner)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ShelfTheme.slopprDevColor.opacity(0.16)))
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.fixProblemText)
                    .font(.system(size: 11.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 112)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(ShelfTheme.slopprDevColor.opacity(0.32), lineWidth: 0.75)
                    )

                if model.fixProblemText.isEmpty {
                    Text("Describe the problem or tweak below if required…")
                        .font(.system(size: 11.5))
                        .foregroundColor(.gray.opacity(0.8))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                Spacer()
                ShelfCapsuleButton(
                    buttonTitle,
                    symbol: copiedFixPrompt ? "checkmark" : "arrow.up.forward.app",
                    tint: ShelfTheme.slopprDevColor
                ) {
                    onCopyAndOpenFixAgent()
                    copiedFixPrompt = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedFixPrompt = false }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: ShelfTheme.cardRadius, style: .continuous).fill(ShelfTheme.cardFill))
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
                ShelfErrorBanner(model.errorText, onDismiss: onClearError)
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
                ShelfErrorBanner(model.errorText, onDismiss: onClearError)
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
