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

public enum SlopperTab: Int, CaseIterable, Sendable {
    case build = 0
    case shipped = 1
}

@MainActor
public final class SlopperModel: ObservableObject {
    private let store = ShelfStore(toolID: "slopper")

    @Published public var selectedTab: SlopperTab = .build
    @Published public var hardware = SlopperEngine.hardwareProfile()

    // Desktop Agent Apps (Primary)
    @Published public var detectedDesktopApps: [DetectedDesktopAgent] = []
    @Published public var selectedDesktopAppID: String? {
        didSet { store.set(selectedDesktopAppID, for: "selectedDesktopApp") }
    }
    @Published public var showAgentPicker = false

    // CLI Backup Agents (Secondary)
    @Published public var useCLIBackup = false {
        didSet { store.set(useCLIBackup, for: "useCLIBackup") }
    }
    @Published public var detectedAgents: [DetectedCodingAgent] = []
    @Published public var connectedAgentID: String? {
        didSet { store.set(connectedAgentID, for: "connectedAgent") }
    }

    // Build Idea & Live Drafts ("Slop In Progress")
    @Published public var ideaText = ""
    @Published public var drafts: [SlopDraftItem] = []
    @Published public var testingInShelfDraftIDs: Set<String> = Set(DropInDevShelfRegistry.testingDraftIDs)
    @Published public var startedTestingDraftIDs: Set<String> = DropInDevTestChecklistRegistry.startedDraftIDs
    @Published public var testResultsByDraftID: [String: [String: DraftTestItemResult]] = DropInDevTestChecklistRegistry.allResultsMap()
    @Published public var generalNotesByDraftID: [String: String] = DropInDevTestChecklistRegistry.allGeneralNotesMap()
    @Published public var expandedDraftIDs: Set<String> = []

    // Guided Handoff & Edit / Fix Chat Composer
    @Published public var activeHandoff: HandoffSession? = nil
    @Published public var fixingDraft: SlopDraftItem? = nil
    @Published public var fixProblemText = ""
    @Published public var fixPrefillBanner = ""

    // Shipped Slop + GitHub Issues + Store PR Submission
    @Published public var shippedTools: [ShippedSlopItem] = []
    @Published public var issuesByToolID: [String: [ToolIssue]] = [:]
    @Published public var loadingIssues = false
    @Published public var submittingTarget: SubmissionTarget? = nil
    @Published public var authorName: String {
        didSet { store.set(authorName, for: "authorName") }
    }
    @Published public var submissionSummary = ""
    @Published public var isSubmittingPR = false
    @Published public var statusBanner = ""
    @Published public var errorText = ""

    // CLI Backup Chat State
    @Published public var messages: [SlopperMessage] = []
    @Published public var inputText = ""
    @Published public var isGenerating = false
    @Published public var liveLogLine = ""

    public struct SubmissionTarget: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let folderURL: URL
        public let check: ToolSubmissionCheck
        public let isStoreUpdate: Bool
        public let closesIssue: Int?
        public let draftIDToClean: String?
    }

    public init() {
        selectedDesktopAppID = store.string("selectedDesktopApp")
        connectedAgentID = store.string("connectedAgent")
        useCLIBackup = store.bool("useCLIBackup", default: false)
        authorName = store.string("authorName") ?? NSFullUserName()
    }

    public var selectedDesktopApp: DetectedDesktopAgent? {
        if let id = selectedDesktopAppID,
           let match = detectedDesktopApps.first(where: { $0.id == id }) {
            return match
        }
        return detectedDesktopApps.first
    }

    public var connectedAgent: DetectedCodingAgent? {
        guard let id = connectedAgentID else { return nil }
        return detectedAgents.first { $0.id == id }
    }

    public var totalOpenIssues: Int {
        issuesByToolID.values.reduce(0) { $0 + $1.count }
    }
}

@MainActor
public final class SlopperTool: ShelfTool {
    public let model = SlopperModel()
    private var runTask: Task<Void, Never>?
    /// Identifies the current CLI run, so a cancelled one that finishes late can't reset the next.
    private var currentRunID: UUID?
    private var draftsWatcher: ShelfDirectoryWatcher?
    private var toolsWatcher: ShelfDirectoryWatcher?
    private var issuesTask: Task<Void, Never>?
    private var lastIssuesFetchAt = Date.distantPast

    public init() {
        super.init(manifest: ShelfToolManifest(
            id: "slopper",
            name: "Sloppr",
            tagline: "Vibe-code personal tools with your desktop AI agent & ship to the Slop Store",
            details: "Describe a rough tool idea, hand off a structured planning brief to Antigravity, Claude Desktop, Cursor, or Codex (or a CLI backup), watch live progress in Slop In Progress, test before publishing to DIY Slop, iterate with automatic rollback snapshots, and submit tools via GitHub PRs.",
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
            onRescan: { [weak self] in self?.scanEnvironment() },
            onSelectDesktopApp: { [weak self] app in
                self?.model.selectedDesktopAppID = app.id
                self?.model.useCLIBackup = false
                self?.model.showAgentPicker = false
            },
            onConnectCLI: { [weak self] agent in
                self?.model.connectedAgentID = agent.id
                self?.model.useCLIBackup = true
                self?.model.showAgentPicker = false
            },
            onStartBuild: { [weak self] in self?.startDesktopBuild() },
            onCancelHandoff: { [weak self] session in self?.cancelHandoff(session) },
            onReopenHandoff: { [weak self] draft in self?.reopenHandoff(for: draft) },
            onToggleTestInShelf: { [weak self] draft, enabled in self?.toggleTestInShelf(draft, enabled: enabled) },
            onOpenDevToolOnShelf: { [weak self] draft in
                self?.host?.openTool(id: DropInTool.devToolID(forDraftID: draft.id), byHand: true)
            },
            onSetTestItemStatus: { [weak self] draft, item, status in
                self?.setTestItemStatus(draft: draft, item: item, status: status)
            },
            onSetTestItemNote: { [weak self] draft, item, note in
                self?.setTestItemNote(draft: draft, item: item, note: note)
            },
            onOpenFixDraft: { [weak self] draft in self?.openFixComposer(for: draft) },
            onCopyAndOpenFixAgent: { [weak self] in self?.copyAndOpenFixAgent() },
            onCloseFixDraft: { [weak self] in
                self?.model.fixingDraft = nil
                self?.model.fixProblemText = ""
                self?.model.fixPrefillBanner = ""
            },
            onPublishDraft: { [weak self] draft in self?.publishDraft(draft) },
            onDiscardDraft: { [weak self] draft in self?.discardDraft(draft) },
            onOpenShippedTool: { [weak self] id in self?.host?.openTool(id: id, byHand: true) },
            onEditTool: { [weak self] id, issue in self?.startEditSession(toolID: id, issue: issue) },
            onRestoreSnapshot: { [weak self] id, snap in self?.restoreSnapshot(toolID: id, snapshot: snap) },
            onBeginSubmitToStore: { [weak self] folder, isUpdate, closesIssue, draftID in
                self?.beginStoreSubmission(folderURL: folder, isStoreUpdate: isUpdate, closesIssue: closesIssue, draftIDToClean: draftID)
            },
            onConfirmSubmitToStore: { [weak self] in self?.confirmStoreSubmission() },
            onRefreshIssues: { [weak self] in self?.refreshOpenIssues(force: true) },
            onSendCLI: { [weak self] in self?.sendCLIPrompt() },
            onCancelCLI: { [weak self] in self?.cancelAllWork() },
            onClearError: { [weak self] in self?.clearError() },
            onCloudSetup: {
                if let url = SlopperEngine.cloudSetupGuideURL() { NSWorkspace.shared.open(url) }
            },
            onLocalSetup: { [weak self] in
                let hw = self?.model.hardware ?? SlopperEngine.hardwareProfile()
                if let url = SlopperEngine.localSetupGuideURL(hardware: hw) { NSWorkspace.shared.open(url) }
            }
        ))
    }

    public override func makeSettingsView() -> AnyView? {
        AnyView(SlopperSettingsView(
            model: model,
            onRescan: { [weak self] in self?.scanEnvironment() },
            onSwitchAgent: { [weak self] in
                self?.model.showAgentPicker = true
                self?.host?.openTool(id: "slopper", byHand: true)
            },
            onOpenDraftsFolder: { NSWorkspace.shared.open(ShelfPaths.draftTools) },
            onClearChat: { [weak self] in self?.model.messages = []; self?.clearError() },
            onCloudSetup: {
                if let url = SlopperEngine.cloudSetupGuideURL() { NSWorkspace.shared.open(url) }
            },
            onLocalSetup: { [weak self] in
                let hw = self?.model.hardware ?? SlopperEngine.hardwareProfile()
                if let url = SlopperEngine.localSetupGuideURL(hardware: hw) { NSWorkspace.shared.open(url) }
            }
        ))
    }

    public override var keepsOpen: Bool {
        !model.ideaText.isEmpty
            || !model.inputText.isEmpty
            || model.isGenerating
            || model.activeHandoff != nil
            || model.fixingDraft != nil
            || model.submittingTarget != nil
    }

    public override var hasActiveWork: Bool { model.isGenerating }

    public override func didEnable() {
        startWatchers()
        refreshDraftsAndShipped()
    }

    public override func didDisable() {
        stopWatchers()
        cancelAllWork()
    }

    public override func opened(byHand: Bool) {
        if !model.isGenerating && (badge == .done || badge == .ready || badge == .failed) {
            badge = nil
        }
        scanEnvironment()
        startWatchers()
        refreshDraftsAndShipped()
        refreshOpenIssues(force: false)
    }

    public override func cancelAllWork() {
        runTask?.cancel()
        runTask = nil
        currentRunID = nil
        model.isGenerating = false
        model.liveLogLine = ""
        badge = nil
        menuBarTitle = nil
    }

    public func clearError() {
        model.errorText = ""
        if badge == .failed { badge = nil }
    }

    public func disconnectAgent() {
        cancelAllWork()
        model.connectedAgentID = nil
        model.useCLIBackup = false
        model.errorText = ""
    }

    // MARK: External Entry Point (DIY Slop Card / Tool Settings → Edit in Sloppr)

    public func beginEditFromExternal(toolID: String) {
        scanEnvironment()
        refreshDraftsAndShipped()
        model.selectedTab = .shipped
        startEditSession(toolID: toolID, issue: nil)
    }

    public func openDraftFromExternal(draftID: String, showHandoff: Bool) {
        scanEnvironment()
        refreshDraftsAndShipped()
        model.selectedTab = .build
        model.submittingTarget = nil
        model.activeHandoff = nil
        model.fixingDraft = nil
        if showHandoff, let draft = model.drafts.first(where: { $0.id == draftID }) {
            if draft.isReadyToTest {
                openFixComposer(for: draft)
            } else {
                reopenHandoff(for: draft)
            }
        } else {
            model.expandedDraftIDs.insert(draftID)
        }
    }

    public func syncTestingInShelfState() {
        model.testingInShelfDraftIDs = Set(DropInDevShelfRegistry.testingDraftIDs)
        model.startedTestingDraftIDs = DropInDevTestChecklistRegistry.startedDraftIDs
        model.testResultsByDraftID = DropInDevTestChecklistRegistry.allResultsMap()
        model.generalNotesByDraftID = DropInDevTestChecklistRegistry.allGeneralNotesMap()
    }

    // MARK: Watchers & Environment Scanning

    private func startWatchers() {
        if draftsWatcher == nil {
            draftsWatcher = ShelfDirectoryWatcher(rootURL: ShelfPaths.draftTools) { [weak self] in
                self?.handleDraftsChanged()
            }
            draftsWatcher?.start()
        }
        if toolsWatcher == nil {
            toolsWatcher = ShelfDirectoryWatcher(rootURL: ShelfPaths.dropInTools) { [weak self] in
                self?.refreshShippedTools()
                self?.host?.reloadDropInTools()
            }
            toolsWatcher?.start()
        }
    }

    private func stopWatchers() {
        draftsWatcher?.stop()
        draftsWatcher = nil
        toolsWatcher?.stop()
        toolsWatcher = nil
    }

    private func handleDraftsChanged() {
        let prevReady = Set(model.drafts.filter(\.isReadyToTest).map(\.id))
        let prevTesting = DropInDevShelfRegistry.testingDraftIDs
        model.drafts = SlopperEngine.loadAllDrafts()
        let folderIDs = existingDraftFolderIDs()
        let activeTesting = DropInDevShelfRegistry.prune(existingDraftFolderIDs: folderIDs)
        DropInDevTestChecklistRegistry.prune(existingDraftFolderIDs: folderIDs)
        model.testingInShelfDraftIDs = Set(activeTesting)
        model.startedTestingDraftIDs = DropInDevTestChecklistRegistry.startedDraftIDs
        model.testResultsByDraftID = DropInDevTestChecklistRegistry.allResultsMap()
        model.generalNotesByDraftID = DropInDevTestChecklistRegistry.allGeneralNotesMap()
        model.expandedDraftIDs.formIntersection(folderIDs)
        if let fixing = model.fixingDraft, !folderIDs.contains(fixing.id) {
            model.fixingDraft = nil
            model.fixProblemText = ""
        }
        updateDraftBadge()

        // Live hot-reload if any draft is currently mounted via hammer test (or just pruned)
        if !activeTesting.isEmpty || activeTesting != prevTesting {
            host?.reloadDropInTools()
        }

        // One-shot notification if a draft just transitioned into Ready to Test while Sloppr isn't open.
        // Clears automatically as soon as the user opens Sloppr to check it.
        var newlyReady = false
        for d in model.drafts where d.isReadyToTest && !prevReady.contains(d.id) {
            newlyReady = true
            host?.notifyClosedShelf(toolID: id, badge: .ready, message: "\(d.displayName) ready to test")
        }
        if newlyReady && host?.isToolVisible(id) != true && !model.isGenerating {
            badge = .ready
        }
    }

    private func existingDraftFolderIDs() -> Set<String> {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: ShelfPaths.draftTools,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return Set(entries.compactMap { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? url.lastPathComponent : nil
        })
    }

    private func updateDraftBadge() {
        guard !model.isGenerating else { return }
        // Never keep a permanent badge or menu bar title just because a draft folder exists on disk.
        // One-shot `.ready` / `.done` / `.failed` notifications stay until the user opens Sloppr.
        if badge != .ready && badge != .done && badge != .failed {
            badge = nil
        }
        menuBarTitle = nil
    }

    private func scanEnvironment() {
        model.hardware = SlopperEngine.hardwareProfile()
        model.detectedDesktopApps = SlopperEngine.detectDesktopAgents()
        model.detectedAgents = SlopperEngine.detectInstalledAgents()

        if let savedDesktop = model.selectedDesktopAppID,
           !model.detectedDesktopApps.contains(where: { $0.id == savedDesktop }) {
            model.selectedDesktopAppID = model.detectedDesktopApps.first?.id
        } else if model.selectedDesktopAppID == nil, let first = model.detectedDesktopApps.first {
            model.selectedDesktopAppID = first.id
        }

        if let savedCLI = model.connectedAgentID,
           !model.detectedAgents.contains(where: { $0.id == savedCLI }) {
            model.connectedAgentID = model.detectedAgents.first?.id
        }
    }

    private func refreshDraftsAndShipped() {
        model.drafts = SlopperEngine.loadAllDrafts()
        let folderIDs = existingDraftFolderIDs()
        let activeTesting = DropInDevShelfRegistry.prune(existingDraftFolderIDs: folderIDs)
        DropInDevTestChecklistRegistry.prune(existingDraftFolderIDs: folderIDs)
        model.testingInShelfDraftIDs = Set(activeTesting)
        model.startedTestingDraftIDs = DropInDevTestChecklistRegistry.startedDraftIDs
        model.testResultsByDraftID = DropInDevTestChecklistRegistry.allResultsMap()
        model.generalNotesByDraftID = DropInDevTestChecklistRegistry.allGeneralNotesMap()
        model.expandedDraftIDs.formIntersection(folderIDs)
        refreshShippedTools()
        updateDraftBadge()
    }

    private func refreshShippedTools() {
        let fm = FileManager.default
        let storeIDs = host?.storeToolIDs ?? []
        let authored = Set(DropInToolCreatorRegistry.authoredIDs)

        guard let entries = try? fm.contentsOfDirectory(
            at: ShelfPaths.dropInTools,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            model.shippedTools = []
            return
        }

        var items: [ShippedSlopItem] = []
        let decoder = JSONDecoder()
        for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let manifestURL = dir.appendingPathComponent("tool.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(DropInManifest.self, from: data) else { continue }

            let isStore = storeIDs.contains(manifest.id)
            let isPersonal = !isStore && (manifest.personal ?? true)
            // Show all personal tools PLUS any Store-graduated tools this user created/authored
            guard isPersonal || authored.contains(manifest.id) else { continue }
            if isPersonal && !authored.contains(manifest.id) {
                DropInToolCreatorRegistry.recordAuthored(manifest.id)
            }

            let snaps = DropInToolHistory.listSnapshots(toolID: manifest.id)
            let hasIcon = fm.fileExists(atPath: dir.appendingPathComponent("icon.svg").path)
            items.append(ShippedSlopItem(
                id: manifest.id,
                manifest: manifest,
                folderURL: dir,
                isInSlopStore: isStore,
                snapshots: snaps,
                hasCustomIcon: hasIcon
            ))
        }
        model.shippedTools = items
    }

    // MARK: Desktop-First Build & Handoff

    private func startDesktopBuild() {
        let idea = model.ideaText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty else { return }
        guard let app = model.selectedDesktopApp else {
            model.errorText = "No desktop agent app detected. Install Antigravity, Claude Desktop, Cursor, or Codex — or switch to CLI Backup."
            return
        }

        model.errorText = ""
        model.statusBanner = ""
        do {
            let catalog = host?.catalogSummaries ?? []
            let draft = try SlopperEngine.createDraft(roughIdea: idea, catalog: catalog, agentName: app.kind.displayName)
            model.ideaText = ""
            model.drafts = SlopperEngine.loadAllDrafts()
            draftsWatcher?.start()

            let prompt = SlopperEngine.handoffPrompt(
                folderURL: draft.folderURL,
                roughIdea: idea,
                isEdit: false,
                isStoreUpdate: false
            )
            SlopperEngine.launchDesktopAgent(app, folderURL: draft.folderURL, prompt: prompt)
            model.activeHandoff = HandoffSession(
                title: draft.displayName,
                folderURL: draft.folderURL,
                prompt: prompt,
                agent: app,
                kind: .newDraft
            )
        } catch {
            model.errorText = "Couldn't create draft: \(error.localizedDescription)"
        }
    }

    private func cancelHandoff(_ session: HandoffSession) {
        switch session.kind {
        case .newDraft, .updateStore:
            let discard = host?.confirmModalKeepingShelfOpen(
                title: "Discard “\(session.title)”?",
                message: "This moves the draft, including anything your agent has built so far, to the Bin. Choose Keep Draft to close this and carry on later.",
                confirmTitle: "Discard Draft",
                cancelTitle: "Keep Draft"
            ) ?? false
            if discard {
                guard binDraft(id: session.folderURL.lastPathComponent, folder: session.folderURL) else { return }
            }
            model.activeHandoff = nil
        case .editPersonal:
            model.activeHandoff = nil
        }
    }

    /// Moves a draft to the Bin and forgets its testing state. On failure the draft is left alone and an error is shown.
    @discardableResult
    private func binDraft(id draftID: String, folder: URL) -> Bool {
        if FileManager.default.fileExists(atPath: folder.path) {
            do {
                try DropInToolFiles.moveToBin(folder)
            } catch {
                model.errorText = "Couldn't move the draft to the Bin, so it was kept: \(error.localizedDescription)"
                return false
            }
        }
        let wasTesting = DropInDevShelfRegistry.isTesting(draftID)
        DropInDevShelfRegistry.setTesting(draftID, enabled: false)
        DropInDevTestChecklistRegistry.clear(draftID: draftID)
        if model.fixingDraft?.id == draftID {
            model.fixingDraft = nil
            model.fixProblemText = ""
        }
        if wasTesting { host?.reloadDropInTools() }
        refreshDraftsAndShipped()
        return true
    }

    private func reopenHandoff(for draft: SlopDraftItem) {
        guard let app = model.selectedDesktopApp else {
            model.errorText = "Select or install a desktop agent app first."
            return
        }
        let issue: ToolIssue? = draft.status.issueNumber.flatMap { num in
            model.issuesByToolID[draft.id]?.first(where: { $0.number == num })
        }
        SlopperEngine.refreshBrief(for: draft, catalog: host?.catalogSummaries ?? [], issue: issue)
        let prompt = SlopperEngine.handoffPrompt(
            folderURL: draft.folderURL,
            roughIdea: draft.status.tagline ?? draft.displayName,
            isEdit: draft.isStoreUpdate,
            isStoreUpdate: draft.isStoreUpdate,
            issue: issue
        )
        SlopperEngine.launchDesktopAgent(app, folderURL: draft.folderURL, prompt: prompt)
        model.activeHandoff = HandoffSession(
            title: draft.displayName,
            folderURL: draft.folderURL,
            prompt: prompt,
            agent: app,
            kind: draft.isStoreUpdate ? .updateStore(issue: issue) : .newDraft
        )
    }

    // MARK: Guided Shelf Testing, Edit / Fix Composer, Publish & Discard

    private func toggleTestInShelf(_ draft: SlopDraftItem, enabled: Bool) {
        if enabled && !draft.isReadyToTest {
            model.errorText = "Waiting for valid tool.json and entrypoint before testing in shelf."
            return
        }
        model.errorText = ""
        if enabled {
            DropInDevTestChecklistRegistry.markStartedTesting(draft.id)
        }
        host?.setDraftTestingInShelf(draftID: draft.id, enabled: enabled)
        syncTestingInShelfState()
        if enabled {
            host?.openTool(id: DropInTool.devToolID(forDraftID: draft.id), byHand: true)
        }
    }

    private func setTestItemStatus(draft: SlopDraftItem, item: String, status: DraftTestItemStatus) {
        DropInDevTestChecklistRegistry.markStartedTesting(draft.id)
        let current = model.testResultsByDraftID[draft.id]?[item]?.status ?? .untested
        let next: DraftTestItemStatus = (current == status) ? .untested : status
        let updated = DropInDevTestChecklistRegistry.setStatus(next, for: item, draftID: draft.id)
        model.startedTestingDraftIDs = DropInDevTestChecklistRegistry.startedDraftIDs
        model.testResultsByDraftID[draft.id] = updated
    }

    private func setTestItemNote(draft: SlopDraftItem, item: String, note: String) {
        let updated = DropInDevTestChecklistRegistry.setNote(note, for: item, draftID: draft.id)
        model.testResultsByDraftID[draft.id] = updated
    }

    private func openFixComposer(for draft: SlopDraftItem) {
        model.errorText = ""
        model.activeHandoff = nil
        model.submittingTarget = nil
        model.fixingDraft = draft
        let results = DropInDevTestChecklistRegistry.results(forDraftID: draft.id)
        let notes = DropInDevTestChecklistRegistry.generalNote(forDraftID: draft.id)
        model.testResultsByDraftID[draft.id] = results
        model.generalNotesByDraftID[draft.id] = notes

        let hasFailures = draft.resolvedTestChecklist.contains { results[$0]?.status == .failed }
        let hasNotes = !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        model.fixProblemText = SlopperEngine.failedTestsSummary(
            checklist: draft.resolvedTestChecklist,
            results: results,
            generalNotes: notes
        )
        if hasFailures && hasNotes {
            model.fixPrefillBanner = "Failed tests & general notes added below — add any other input if needed."
        } else if hasFailures {
            model.fixPrefillBanner = "Failed tests added below — add any other input if needed."
        } else if hasNotes {
            model.fixPrefillBanner = "General notes added below — add any other input if needed."
        } else {
            model.fixPrefillBanner = ""
        }
    }

    private func copyAndOpenFixAgent() {
        guard let draft = model.fixingDraft else { return }
        let issue: ToolIssue? = draft.status.issueNumber.flatMap { num in
            model.issuesByToolID[draft.id]?.first(where: { $0.number == num })
        }
        SlopperEngine.refreshBrief(for: draft, catalog: host?.catalogSummaries ?? [], issue: issue)
        let prompt = SlopperEngine.fixPrompt(
            folderURL: draft.folderURL,
            toolName: draft.displayName,
            problemDescription: model.fixProblemText,
            isStoreUpdate: draft.isStoreUpdate
        )
        if let app = model.selectedDesktopApp {
            SlopperEngine.launchDesktopAgent(app, folderURL: draft.folderURL, prompt: prompt)
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
        }
    }

    private func publishDraft(_ draft: SlopDraftItem) {
        model.errorText = ""
        let replaced = SlopperEngine.toolReplaced(byPublishing: draft)
        if let replaced {
            let confirmed = host?.confirmModalKeepingShelfOpen(
                title: "Replace “\(replaced.name)”?",
                message: "“\(replaced.name)” is already on your shelf and has the same ID (“\(replaced.id)”) as this draft. Its current build will be saved as a snapshot and moved to the Bin. To keep both, change \"id\" in the draft's tool.json.",
                confirmTitle: "Replace",
                cancelTitle: "Cancel"
            ) ?? false
            guard confirmed else { return }
        }
        do {
            let manifest = try SlopperEngine.publishDraft(draft, replacingExisting: replaced != nil)
            DropInDevShelfRegistry.setTesting(draft.id, enabled: false)
            DropInDevTestChecklistRegistry.clear(draftID: draft.id)
            if model.fixingDraft?.id == draft.id {
                model.fixingDraft = nil
                model.fixProblemText = ""
            }
            host?.reloadDropInTools()
            refreshDraftsAndShipped()
            model.statusBanner = "Published “\(manifest.name)” to My Slop Shelf!"
        } catch {
            model.errorText = error.localizedDescription
        }
    }

    private func discardDraft(_ draft: SlopDraftItem) {
        let confirmed = host?.confirmModal(
            title: "Discard “\(draft.displayName)”?",
            message: "This moves the draft folder to the Bin.",
            confirmTitle: "Discard Draft",
            cancelTitle: "Keep"
        ) ?? true
        guard confirmed else { return }
        binDraft(id: draft.id, folder: draft.folderURL)
    }

    // MARK: Edit / Bug-Fix & Rollback Snapshots

    private func startEditSession(toolID: String, issue: ToolIssue?) {
        guard let app = model.selectedDesktopApp else {
            model.errorText = "No desktop agent app detected. Install Antigravity, Claude Desktop, Cursor, or Codex."
            return
        }
        guard let sourceFolder = DropInToolFiles.installedFolder(id: toolID) else {
            model.errorText = "Couldn't locate installed folder for '\(toolID)'."
            return
        }

        let isStoreTool = (host?.storeToolIDs ?? []).contains(toolID)
        if isStoreTool, existingDraftFolderIDs().contains(toolID) {
            let startOver = host?.confirmModalKeepingShelfOpen(
                title: "Start this update again?",
                message: "You already have a draft update for this tool. Starting again moves that draft to the Bin.",
                confirmTitle: "Start Again",
                cancelTitle: "Keep Draft"
            ) ?? false
            guard startOver else { return }
        }
        model.errorText = ""
        model.statusBanner = ""

        do {
            let catalog = host?.catalogSummaries ?? []
            let res = try SlopperEngine.prepareEditSession(
                toolID: toolID,
                sourceFolder: sourceFolder,
                isStoreTool: isStoreTool,
                catalog: catalog,
                agentName: app.kind.displayName,
                issue: issue
            )
            refreshDraftsAndShipped()
            draftsWatcher?.start()

            let prompt = SlopperEngine.handoffPrompt(
                folderURL: res.targetFolder,
                roughIdea: "",
                isEdit: true,
                isStoreUpdate: isStoreTool,
                issue: issue
            )
            SlopperEngine.launchDesktopAgent(app, folderURL: res.targetFolder, prompt: prompt)

            let title = model.shippedTools.first(where: { $0.id == toolID })?.manifest.name ?? toolID
            if isStoreTool {
                model.selectedTab = .build
            }
            model.activeHandoff = HandoffSession(
                title: title,
                folderURL: res.targetFolder,
                prompt: prompt,
                agent: app,
                kind: isStoreTool ? .updateStore(issue: issue) : .editPersonal(snapshot: res.snapshot)
            )
        } catch {
            model.errorText = "Couldn't start edit session: \(error.localizedDescription)"
        }
    }

    private func restoreSnapshot(toolID: String, snapshot: ToolSnapshot) {
        let confirmed = host?.confirmModal(
            title: "Restore previous build?",
            message: "Replace “\(toolID)” with the snapshot from \(snapshot.displayDate) (v\(snapshot.version))? Your current build is saved first, so you can switch back.",
            confirmTitle: "Restore Build",
            cancelTitle: "Cancel"
        ) ?? true
        guard confirmed else { return }

        guard let dst = DropInToolFiles.installedFolder(id: toolID) else {
            model.errorText = "Couldn't locate installed folder for '\(toolID)'."
            return
        }
        do {
            try DropInToolHistory.restore(snapshot: snapshot, to: dst)
            host?.reloadDropInTools()
            refreshShippedTools()
            model.statusBanner = "Restored \(toolID) to build from \(snapshot.displayDate)."
        } catch {
            model.errorText = "Restore failed: \(error.localizedDescription)"
        }
    }

    // MARK: GitHub User Issues & Slop Store PR Submission

    private func refreshOpenIssues(force: Bool) {
        let storeTools = model.shippedTools.filter(\.isInSlopStore)
        guard !storeTools.isEmpty else { return }
        if !force && Date().timeIntervalSince(lastIssuesFetchAt) < 120 { return }

        issuesTask?.cancel()
        model.loadingIssues = true
        issuesTask = Task { [weak self] in
            guard let self else { return }
            defer { self.model.loadingIssues = false }
            var updated: [String: [ToolIssue]] = [:]
            for item in storeTools {
                guard !Task.isCancelled else { return }
                if let list = try? await DropInToolStoreService.fetchOpenIssues(toolID: item.id), !list.isEmpty {
                    updated[item.id] = list
                }
            }
            guard !Task.isCancelled else { return }
            self.model.issuesByToolID = updated
            self.lastIssuesFetchAt = Date()
        }
    }

    private func beginStoreSubmission(folderURL: URL, isStoreUpdate: Bool, closesIssue: Int?, draftIDToClean: String?) {
        let check = DropInToolStoreService.preflightCheck(folderURL: folderURL)
        let name = check.manifest?.name ?? folderURL.lastPathComponent
        model.submissionSummary = closesIssue.map { "Fixes #\($0)" } ?? ""
        model.errorText = ""
        model.submittingTarget = SlopperModel.SubmissionTarget(
            id: check.manifest?.id ?? folderURL.lastPathComponent,
            name: name,
            folderURL: folderURL,
            check: check,
            isStoreUpdate: isStoreUpdate,
            closesIssue: closesIssue,
            draftIDToClean: draftIDToClean
        )
    }

    private func confirmStoreSubmission() {
        guard let target = model.submittingTarget, !model.isSubmittingPR else { return }
        model.isSubmittingPR = true
        model.errorText = ""

        Task { [weak self] in
            guard let self else { return }
            defer { self.model.isSubmittingPR = false }
            do {
                let res = try await DropInToolStoreService.submitToolPR(
                    folderURL: target.folderURL,
                    authorName: self.model.authorName,
                    summary: self.model.submissionSummary,
                    closesIssue: target.closesIssue
                )
                if let draftID = target.draftIDToClean {
                    self.binDraft(id: draftID, folder: ShelfPaths.draftTools.appendingPathComponent(draftID))
                }
                self.model.submittingTarget = nil
                let prLabel = res.prNumber.map { "PR #\($0)" } ?? "Pull Request"
                self.model.statusBanner = "Submitted “\(target.name)” to Slop Store (\(prLabel)) for review!"
                if let url = res.prURL {
                    NSWorkspace.shared.open(url)
                }
            } catch {
                self.model.errorText = "Submission failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: CLI Backup Runner (Secondary Mode)

    private func sendCLIPrompt() {
        let trimmed = model.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let agent = model.connectedAgent, !model.isGenerating else { return }

        model.errorText = ""
        model.messages.append(SlopperMessage(role: .user, text: trimmed))
        model.inputText = ""
        model.isGenerating = true
        model.liveLogLine = "Starting \(agent.kind.displayName)…"
        badge = .progress(nil)

        let runID = UUID()
        currentRunID = runID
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
                    inheritLoginEnv: true,
                    workingDirectory: ShelfPaths.dropInTools,
                    logCategory: "Slopper",
                    onLine: { [weak self] line in
                        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        Task { @MainActor in
                            guard self?.currentRunID == runID else { return }
                            self?.model.liveLogLine = String(clean.prefix(90))
                        }
                    }
                )
                guard !Task.isCancelled else { return }

                self.host?.reloadDropInTools()
                let afterIDs = Set(self.existingDropInToolIDs())
                let newID = afterIDs.subtracting(existingIDs).first
                if let newID { DropInToolCreatorRegistry.recordAuthored(newID) }
                let newName = newID.flatMap { self.readManifestName(id: $0) }
                self.refreshShippedTools()

                let reply = output.trimmingCharacters(in: .whitespacesAndNewlines)
                let compactReply = reply.isEmpty
                    ? (newName != nil ? "Built and installed **\(newName!)** into DIY Slop!" : "Finished! Check DIY Slop in the Slop Store.")
                    : String(reply.suffix(500))

                self.model.messages.append(SlopperMessage(
                    role: .assistant,
                    text: compactReply,
                    createdToolID: newID,
                    createdToolName: newName
                ))
                self.model.isGenerating = false
                self.model.liveLogLine = ""
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .done
                self.host?.notifyClosedShelf(
                    toolID: self.id,
                    badge: .done,
                    message: newName.map { "Built tool: \($0)" } ?? "Sloppr finished building"
                )
            } catch is CancellationError {
                // cancelAllWork() has already reset the state.
            } catch {
                guard self.currentRunID == runID else { return }
                self.model.isGenerating = false
                self.model.liveLogLine = ""
                self.model.errorText = "\(agent.kind.displayName) failed: \(error.localizedDescription)"
                self.badge = self.host?.isToolVisible(self.id) == true ? nil : .failed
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
