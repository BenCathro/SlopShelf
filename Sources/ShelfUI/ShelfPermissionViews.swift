import AppKit
import ShelfCore
import SwiftUI

// MARK: - Shared Status Color Styling --------------------------------------------

public extension ShelfPermissionStatus {
    var color: Color {
        switch self {
        case .granted: return .green
        case .notGranted: return .orange
        case .userRefused: return .red
        }
    }
}

// MARK: - Coordinated Settings UI State ------------------------------------------

public enum ShelfPermissionPulseTarget: Equatable, Sendable {
    case permissionBox(ShelfPermissionKind)
    case toolReason(ShelfPermissionKind, String)

    public var kind: ShelfPermissionKind {
        switch self {
        case .permissionBox(let k), .toolReason(let k, _): return k
        }
    }
}

/// Coordinates expand/collapse, Grant/Refuse prompts, Move-to-Applications state, live status sync,
/// and pulsing highlights between Tool Settings headers and the Global Slop Shelf `macOS Permissions` section.
@MainActor
public final class ShelfPermissionsUIState: ObservableObject {
    /// Shared instance so active Grant/Revoke flows survive the shelf closing while the user is in System Settings.
    public static let shared = ShelfPermissionsUIState()

    @Published public var isSectionExpanded = false
    @Published public var expandedKinds: Set<ShelfPermissionKind> = []
    @Published public var promptKind: ShelfPermissionKind? = nil
    @Published public var awaitingConfirmKind: ShelfPermissionKind? = nil
    @Published public var awaitingRevokeKind: ShelfPermissionKind? = nil
    @Published public var pulsingTarget: ShelfPermissionPulseTarget? = nil
    @Published public var statuses: [ShelfPermissionKind: ShelfPermissionStatus] = [:]
    @Published public var movingToApplications = false
    @Published public var moveError = ""
    @Published public var moveSuccessMessage: String? = nil
    @Published public var requestingFolders = false
    @Published public var foldersSummaryNote: String? = nil

    public var onHoldChange: ((Bool) -> Void)? = nil

    /// Grace window after activating a pulse so layout expansion under a stationary cursor never clears it prematurely.
    public var hoverClearGraceInterval: TimeInterval = 0.45
    private var pulseActivatedAt: Date = .distantPast

    /// Tracks what the last symbol click opened so clicking the same symbol again cleanly deactivates
    /// the highlight and collapses exactly what it expanded.
    private var lastSymbolExpansion: (target: ShelfPermissionPulseTarget, openedSection: Bool, openedKind: Bool)? = nil

    public init() {
        refresh()
    }

    public func status(for kind: ShelfPermissionKind) -> ShelfPermissionStatus {
        statuses[kind] ?? ShelfPermissions.status(for: kind)
    }

    public func refresh() {
        var next: [ShelfPermissionKind: ShelfPermissionStatus] = [:]
        for kind in ShelfPermissionKind.allCases {
            next[kind] = ShelfPermissions.status(for: kind)
        }
        if let prevFDA = statuses[.fullDiskAccess], let newFDA = next[.fullDiskAccess], prevFDA != newFDA {
            shelfLog("Full Disk Access status changed: \(prevFDA.label) -> \(newFDA.label)", category: "Permissions")
        }
        statuses = next
        if let waiting = awaitingConfirmKind, next[waiting] == .granted {
            awaitingConfirmKind = nil
            if promptKind == waiting { promptKind = nil }
        }
        if let revoking = awaitingRevokeKind, next[revoking] != .granted {
            awaitingRevokeKind = nil
            if promptKind == revoking { promptKind = nil }
        }
    }

    /// True while the user is mid-way through a Grant/Revoke round-trip to System Settings or viewing a post-move notice.
    public var hasPendingFlow: Bool {
        awaitingConfirmKind != nil
            || awaitingRevokeKind != nil
            || requestingFolders
            || movingToApplications
            || moveSuccessMessage != nil
    }

    /// Collapses back to the clean default state when leaving Settings unless a Grant/Revoke round-trip is active.
    public func collapseIfIdle() {
        guard !hasPendingFlow else { return }
        isSectionExpanded = false
        expandedKinds.removeAll()
        promptKind = nil
        pulsingTarget = nil
        lastSymbolExpansion = nil
    }

    public func consumePostMoveNoticeIfNeeded() {
        guard let notice = ShelfPermissions.consumePostMoveNotice() else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            moveSuccessMessage = notice.message
            isSectionExpanded = true
            if let kind = notice.reopenKind {
                _ = expandedKinds.insert(kind)
                promptKind = kind
            }
        }
    }

    public func toggleSection() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            isSectionExpanded.toggle()
            if !isSectionExpanded {
                promptKind = nil
                awaitingConfirmKind = nil
                pulsingTarget = nil
                lastSymbolExpansion = nil
            }
        }
    }

    public func toggleKind(_ kind: ShelfPermissionKind) {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            if expandedKinds.contains(kind) {
                expandedKinds.remove(kind)
                if pulsingTarget?.kind == kind { pulsingTarget = nil }
                if lastSymbolExpansion?.target.kind == kind { lastSymbolExpansion = nil }
            } else {
                _ = expandedKinds.insert(kind)
            }
        }
    }

    /// Clicking a permission symbol on the `macOS Permissions` header row:
    /// - First click expands the section + that permission box and pulses it until hovered.
    /// - Clicking the same symbol again deactivates any highlight and collapses what was expanded.
    public func toggleFocusPermissionBox(_ kind: ShelfPermissionKind) {
        toggleFocus(.permissionBox(kind))
    }

    /// Clicking a permission symbol in a Tool Settings header:
    /// - First click expands the section + that permission box and pulses that tool's reason row until hovered.
    /// - Clicking the same symbol again deactivates any highlight and collapses what was expanded.
    public func toggleFocusToolReason(kind: ShelfPermissionKind, toolID: String) {
        toggleFocus(.toolReason(kind, toolID))
    }

    private func toggleFocus(_ target: ShelfPermissionPulseTarget) {
        let kind = target.kind
        let isSameActiveTarget = pulsingTarget == target
            || (lastSymbolExpansion?.target == target && isSectionExpanded && expandedKinds.contains(kind))

        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            if isSameActiveTarget {
                pulsingTarget = nil
                let prev = lastSymbolExpansion
                lastSymbolExpansion = nil

                if prev?.openedKind ?? true {
                    expandedKinds.remove(kind)
                    if promptKind == kind {
                        promptKind = nil
                        awaitingConfirmKind = nil
                    }
                }
                if (prev?.openedSection ?? false) || expandedKinds.isEmpty {
                    isSectionExpanded = false
                    promptKind = nil
                    awaitingConfirmKind = nil
                }
            } else {
                let openedSection = !isSectionExpanded
                let openedKind = !expandedKinds.contains(kind)
                isSectionExpanded = true
                _ = expandedKinds.insert(kind)
                pulseActivatedAt = Date()
                pulsingTarget = target
                lastSymbolExpansion = (target, openedSection, openedKind)
            }
        }
    }

    public func clearPulseIfMatching(_ target: ShelfPermissionPulseTarget) {
        guard pulsingTarget == target else { return }
        guard Date().timeIntervalSince(pulseActivatedAt) >= hoverClearGraceInterval else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            pulsingTarget = nil
        }
    }

    public func togglePrompt(for kind: ShelfPermissionKind) {
        moveError = ""
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            if promptKind == kind {
                promptKind = nil
                awaitingConfirmKind = nil
                awaitingRevokeKind = nil
            } else {
                isSectionExpanded = true
                _ = expandedKinds.insert(kind)
                promptKind = kind
                awaitingConfirmKind = nil
                awaitingRevokeKind = nil
            }
        }
    }

    public func dismissPrompt() {
        moveError = ""
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
    }

    public func grant(_ kind: ShelfPermissionKind) {
        if status(for: kind) == .userRefused {
            ShelfPermissions.markNotGranted(kind)
        }
        if kind == .filesAndFolders {
            requestFilesAndFolders()
            return
        }
        if ShelfPermissions.requestDirectPromptIfAvailable(for: kind, completion: { [weak self] _ in
            guard let self else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                self.promptKind = nil
                self.awaitingConfirmKind = nil
                self.awaitingRevokeKind = nil
            }
            self.refresh()
        }) {
            return
        }
        ShelfPermissions.openSystemSettings(for: kind)
        withAnimation(.easeInOut(duration: 0.2)) {
            awaitingRevokeKind = nil
            awaitingConfirmKind = kind
        }
        refresh()
    }

    /// Triggers macOS's native Downloads / Desktop / Documents prompts (which also populates
    /// those toggles in System Settings → Privacy & Security → Files & Folders).
    public func requestFilesAndFolders() {
        guard !requestingFolders else { return }
        requestingFolders = true
        foldersSummaryNote = nil
        onHoldChange?(true)

        Task { [weak self] in
            let res = await ShelfPermissions.requestFilesAndFoldersAccess()
            guard let self else { return }
            self.requestingFolders = false
            self.onHoldChange?(false)

            if res.anyGranted {
                ShelfPermissions.markGranted(.filesAndFolders)
                let list = res.grantedFolders.joined(separator: ", ")
                self.foldersSummaryNote = res.deniedFolders.isEmpty
                    ? "Granted access to \(list)."
                    : "Granted access to \(list). Denied: \(res.deniedFolders.joined(separator: ", ")) (toggle in System Settings anytime)."
                withAnimation(.easeOut(duration: 0.18)) {
                    self.promptKind = nil
                    self.awaitingConfirmKind = nil
                    self.awaitingRevokeKind = nil
                }
                self.refresh()
            } else {
                // Previously denied in macOS (so macOS didn't re-prompt) or user clicked Don't Allow.
                // Toggles now exist in System Settings → Files & Folders — open it so they can enable them.
                ShelfPermissions.openSystemSettings(for: .filesAndFolders)
                self.foldersSummaryNote = "macOS denied folder access. Toggle Desktop, Documents, or Downloads on under \"\(ShelfConfig.appName)\" in System Settings."
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.awaitingConfirmKind = .filesAndFolders
                    self.awaitingRevokeKind = nil
                }
                self.refresh()
            }
        }
    }

    public func confirmGranted(_ kind: ShelfPermissionKind) {
        ShelfPermissions.markGranted(kind)
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
        refresh()
    }

    public func markNotYetGranted(_ kind: ShelfPermissionKind) {
        if status(for: kind) == .granted && !kind.supportsLiveProbe {
            ShelfPermissions.markNotGranted(kind)
        }
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
        refresh()
    }

    public func refuse(_ kind: ShelfPermissionKind) {
        if status(for: kind) == .granted {
            // macOS does not allow an app to programmatically revoke an already-granted permission.
            // Open System Settings to the exact pane so the user can toggle Slop Shelf off first.
            if kind.supportsLiveProbe {
                ShelfPermissions.markRefused(kind)
            }
            ShelfPermissions.openSystemSettings(for: kind)
            withAnimation(.easeInOut(duration: 0.2)) {
                awaitingConfirmKind = nil
                awaitingRevokeKind = kind
            }
            refresh()
            return
        }
        ShelfPermissions.markRefused(kind)
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
        refresh()
    }

    public func confirmRevoked(_ kind: ShelfPermissionKind) {
        ShelfPermissions.markRefused(kind)
        if kind == .filesAndFolders {
            foldersSummaryNote = nil
        }
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
        refresh()
    }

    public func cancelRevoke(_ kind: ShelfPermissionKind) {
        withAnimation(.easeOut(duration: 0.18)) {
            promptKind = nil
            awaitingConfirmKind = nil
            awaitingRevokeKind = nil
        }
        refresh()
    }

    public func moveAppToApplications(reopenKind: ShelfPermissionKind? = nil) {
        guard !movingToApplications else { return }
        movingToApplications = true
        moveError = ""
        Task { [weak self] in
            do {
                try await ShelfPermissions.moveToApplicationsAndRelaunch(reopenPermissions: true, reopenKind: reopenKind)
            } catch {
                self?.movingToApplications = false
                self?.moveError = error.localizedDescription
            }
        }
    }
}

// MARK: - Colored Symbol Button + Rich Colored Hover Tooltip ---------------------

/// Compact permission SF Symbol colored by status (Green = Granted, Orange = Not Granted, Red = User Refused).
/// Hovering shows a crisp non-focus-stealing tooltip with the permission name and status written in colored text.
public struct ShelfPermissionSymbolButton: View {
    public enum TooltipPlacement { case above, below }

    public let kind: ShelfPermissionKind
    public let status: ShelfPermissionStatus
    public var size: CGFloat
    public var tooltipPlacement: TooltipPlacement
    public let action: () -> Void

    @State private var hovered = false

    public init(
        kind: ShelfPermissionKind,
        status: ShelfPermissionStatus,
        size: CGFloat = 12,
        tooltipPlacement: TooltipPlacement = .above,
        action: @escaping () -> Void
    ) {
        self.kind = kind
        self.status = status
        self.size = size
        self.tooltipPlacement = tooltipPlacement
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: kind.symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(status.color)
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(status.color.opacity(hovered ? 0.22 : 0.11))
                )
                .contentShape(Circle())
        }
        .buttonStyle(ShelfPressStyle())
        .onHover { isOver in
            withAnimation(.easeOut(duration: 0.12)) {
                hovered = isOver
            }
        }
        .overlay(alignment: tooltipPlacement == .above ? .bottom : .top) {
            if hovered {
                HStack(spacing: 5) {
                    Text(kind.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text("·")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                    Text(status.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(status.color)
                }
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.97))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(status.color.opacity(0.45), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.5), radius: 6, x: 0, y: 2)
                .offset(y: tooltipPlacement == .above ? -24 : 24)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .zIndex(hovered ? 200 : 0)
        .accessibilityLabel("\(kind.title): \(status.label)")
    }
}

// MARK: - Timeline-Driven Pulsing Highlight Modifier -----------------------------

/// Uses `TimelineView` so pulsing works identically whether the view was just inserted from a collapsed
/// state or was already visible — never overridden by outer `withAnimation` transactions, and pauses at 0% CPU when inactive.
private struct PermissionPulseHighlight: ViewModifier {
    let active: Bool
    let tint: Color
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if active {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
                let phase = reduceMotion
                    ? 0.65
                    : (0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 5.0))
                content
                    .background(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint.opacity(0.07 + 0.16 * phase))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(tint.opacity(0.35 + 0.65 * phase), lineWidth: 1.5)
                    )
            }
        } else {
            content
        }
    }
}

private extension View {
    func permissionPulseHighlight(active: Bool, tint: Color, cornerRadius: CGFloat = 9) -> some View {
        modifier(PermissionPulseHighlight(active: active, tint: tint, cornerRadius: cornerRadius))
    }
}

// MARK: - Compact Collapsible `macOS Permissions` Settings Section ---------------

/// Collapsed-by-default permissions section for Global Slop Shelf Settings.
/// - Clicking anywhere on the header bar (outside the inline symbols) expands or collapses it.
/// - Expanding/collapsing unfolds smoothly in place directly out of/into the header bar.
/// - Clicking a symbol toggles expanding & pulsing that permission box; hovering clears the pulse.
public struct ShelfPermissionsSettingsSection: View {
    public let tools: [ShelfTool]
    @ObservedObject public var uiState: ShelfPermissionsUIState

    public init(tools: [ShelfTool], uiState: ShelfPermissionsUIState) {
        self.tools = tools
        self.uiState = uiState
    }

    private struct ToolUsage: Identifiable {
        let tool: ShelfTool
        let requirement: ShelfPermissionRequirement
        var id: String { tool.id }
    }

    private struct GroupedPermission: Identifiable {
        let kind: ShelfPermissionKind
        let usages: [ToolUsage]
        var id: ShelfPermissionKind { kind }
    }

    private var grouped: [GroupedPermission] {
        var map: [ShelfPermissionKind: [ToolUsage]] = [:]
        for tool in tools {
            for req in tool.permissionRequirements {
                map[req.kind, default: []].append(ToolUsage(tool: tool, requirement: req))
            }
        }
        return ShelfPermissionKind.allCases.compactMap { kind in
            guard let usages = map[kind], !usages.isEmpty else { return nil }
            return GroupedPermission(kind: kind, usages: usages)
        }
    }

    public var body: some View {
        let items = grouped
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                // Full-width clickable header bar: click anywhere outside the symbols to expand or collapse.
                HStack(spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        Text("macOS Permissions")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                    }

                    // Inline colored symbols on the exact same line as "macOS Permissions"
                    HStack(spacing: 4) {
                        ForEach(items) { item in
                            ShelfPermissionSymbolButton(
                                kind: item.kind,
                                status: uiState.status(for: item.kind),
                                size: 11,
                                tooltipPlacement: .above
                            ) {
                                uiState.toggleFocusPermissionBox(item.kind)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .rotationEffect(.degrees(uiState.isSectionExpanded ? 180 : 0))
                        .frame(width: 22, height: 22)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture {
                    uiState.toggleSection()
                }
                .zIndex(20)

                if uiState.isSectionExpanded {
                    VStack(alignment: .leading, spacing: 7) {
                        if let moveMsg = uiState.moveSuccessMessage {
                            ShelfBanner(
                                moveMsg,
                                style: .success,
                                dismissLabel: "Dismiss move confirmation",
                                onDismiss: { uiState.moveSuccessMessage = nil }
                            )
                        }
                        ForEach(items) { item in
                            permissionBox(item)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 9)
                    .clipped()
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ShelfTheme.cardFill)
            )
            .onAppear {
                uiState.refresh()
                uiState.consumePostMoveNoticeIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                uiState.refresh()
            }
        }
    }

    private func permissionBox(_ item: GroupedPermission) -> some View {
        let status = uiState.status(for: item.kind)
        let isExpanded = uiState.expandedKinds.contains(item.kind)
        let isPromptOpen = uiState.promptKind == item.kind
        let isPulsingBox = uiState.pulsingTarget == .permissionBox(item.kind)

        return VStack(alignment: .leading, spacing: 0) {
            // Full-width clickable header bar: click anywhere outside `Change` to expand or collapse.
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: item.kind.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(status.color)
                        .frame(width: 15)
                    Text(item.kind.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text(status.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(status.color)
                }

                Spacer(minLength: 4)

                ShelfCapsuleButton("Change") {
                    uiState.togglePrompt(for: item.kind)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .frame(width: 20, height: 22)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .onTapGesture {
                uiState.toggleKind(item.kind)
            }

            // Inline Grant / Refuse prompt triggered by "Change"
            if isPromptOpen {
                changePromptCard(for: item.kind)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 7)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }

            // Per-tool reason list (Required for + Without it), unfolding cleanly in place from this box
            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    // Only show the child-permission note when Files & Folders is granted via Full Disk Access
                    if item.kind == .filesAndFolders && uiState.status(for: .fullDiskAccess) == .granted {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 10))
                                .foregroundColor(.green)
                                .padding(.top, 1.5)
                            Text("Files & Folders is a child permission of Full Disk Access — it is granted automatically while Full Disk Access is enabled.")
                                .font(.system(size: 10))
                                .foregroundColor(.green.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.green.opacity(0.10))
                        )
                    } else if item.kind == .filesAndFolders, let note = uiState.foldersSummaryNote {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "folder.badge.person.crop")
                                .font(.system(size: 10))
                                .foregroundColor(status.color)
                                .padding(.top, 1.5)
                            Text(note)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.05))
                        )
                    }

                    ForEach(item.usages) { usage in
                        let rowTarget = ShelfPermissionPulseTarget.toolReason(item.kind, usage.tool.id)
                        let isRowPulsing = uiState.pulsingTarget == rowTarget

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                usage.tool.makeIconView(size: 11)
                                Text(usage.tool.manifest.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white)
                            }

                            (Text("Required for: ")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                             + Text(usage.requirement.reason)
                                .font(.system(size: 10.5))
                                .foregroundColor(.white.opacity(0.82)))
                            .fixedSize(horizontal: false, vertical: true)

                            if !usage.requirement.withoutPermission.isEmpty {
                                (Text("Without it: ")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.secondary)
                                 + Text(usage.requirement.withoutPermission)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary))
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.20))
                        )
                        .permissionPulseHighlight(active: isRowPulsing, tint: status.color, cornerRadius: 8)
                        .onHover { hovering in
                            if hovering { uiState.clearPulseIfMatching(rowTarget) }
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 8)
                .clipped()
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .permissionPulseHighlight(active: isPulsingBox, tint: status.color, cornerRadius: 9)
        .onHover { hovering in
            if hovering { uiState.clearPulseIfMatching(.permissionBox(item.kind)) }
        }
    }

    private func changePromptCard(for kind: ShelfPermissionKind) -> some View {
        let waiting = uiState.awaitingConfirmKind == kind
        let revoking = uiState.awaitingRevokeKind == kind
        let coveredByFDA = kind == .filesAndFolders && uiState.status(for: .fullDiskAccess) == .granted
        let needsMoveToApps = (kind == .appManagement || kind == .fullDiskAccess) && !ShelfPermissions.isInstalledInApplications
        return VStack(alignment: .leading, spacing: 7) {
            Text(kind.generalExplanation)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)

            if coveredByFDA {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.green)
                        .padding(.top, 1.5)
                    Text("Files & Folders is currently granted automatically through Full Disk Access. To revoke or manage it separately, change Full Disk Access first.")
                        .font(.system(size: 10))
                        .foregroundColor(.green.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    ShelfCapsuleButton("Manage Full Disk Access", symbol: "lock.shield") {
                        uiState.togglePrompt(for: .fullDiskAccess)
                    }
                    Spacer()
                    Button("Close") { uiState.dismissPrompt() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.secondary)
                }
            } else {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(ShelfTheme.highlightBlue)
                        .padding(.top, 1.5)
                    Text(kind.enableGuidance())
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if needsMoveToApps {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(ShelfConfig.appName) is currently running from \(ShelfLogger.redact(ShelfPermissions.currentAppURL.deletingLastPathComponent().path)), not /Applications, so macOS may not list it in System Settings.")
                            .font(.system(size: 10))
                            .foregroundColor(.orange.opacity(0.95))
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Moving to /Applications keeps all your tools, settings, Login Item, and granted permissions intact and relaunches automatically.")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 7) {
                            if uiState.movingToApplications {
                                ProgressView().controlSize(.mini)
                                Text("Moving to /Applications…")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                            } else {
                                ShelfCapsuleButton("Move to Applications", symbol: "arrow.right.square", tint: .orange) {
                                    uiState.moveAppToApplications(reopenKind: kind)
                                }
                                Button("Show App") {
                                    ShelfPermissions.revealCurrentAppInFinder()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(ShelfTheme.highlightBlue)
                            }
                        }

                        if !uiState.moveError.isEmpty {
                            Text(uiState.moveError)
                                .font(.system(size: 10))
                                .foregroundColor(ShelfTheme.errorCoral)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.orange.opacity(0.26), lineWidth: 0.75)
                    )
                }

                if kind == .filesAndFolders && uiState.requestingFolders {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Waiting for macOS folder permission prompts…")
                            .font(.system(size: 10))
                            .foregroundColor(ShelfTheme.highlightBlue)
                    }
                } else if revoking {
                    if kind.supportsLiveProbe {
                        HStack(spacing: 6) {
                            Text("macOS still has Full Disk Access turned on for \"\(ShelfConfig.appName)\". Toggle it off in System Settings (opened for you), then click Check Now (or quit & reopen if macOS asks).")
                                .font(.system(size: 10))
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            ShelfCapsuleButton("Check Now") {
                                uiState.refresh()
                            }
                            Button("Close") { uiState.dismissPrompt() }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text("Did you turn off \"\(ShelfConfig.appName)\" in System Settings?")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            ShelfCapsuleButton("Yes, Revoked", tint: Color.red.opacity(0.75)) {
                                uiState.confirmRevoked(kind)
                            }
                            ShelfCapsuleButton("Keep Granted") {
                                uiState.cancelRevoke(kind)
                            }
                        }
                    }
                } else if waiting {
                    if kind.supportsLiveProbe {
                        HStack(spacing: 6) {
                            Text("Turn on \"\(ShelfConfig.appName)\" in System Settings — status updates automatically.")
                                .font(.system(size: 10))
                                .foregroundColor(ShelfTheme.highlightBlue)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            ShelfCapsuleButton("Check Now") {
                                uiState.refresh()
                            }
                            Button("Close") { uiState.dismissPrompt() }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Text(
                                kind == .filesAndFolders
                                    ? "Enabled Desktop, Documents, or Downloads in System Settings?"
                                    : "Did you turn on \"\(ShelfConfig.appName)\" in System Settings?"
                            )
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if kind == .filesAndFolders {
                                ShelfCapsuleButton("Re-check") {
                                    uiState.requestFilesAndFolders()
                                }
                            } else {
                                ShelfCapsuleButton("Yes, Granted", tint: .green) {
                                    uiState.confirmGranted(kind)
                                }
                            }
                            ShelfCapsuleButton("Not Yet") {
                                uiState.markNotYetGranted(kind)
                            }
                        }
                    }
                } else {
                    let currentStatus = uiState.status(for: kind)
                    HStack(spacing: 6) {
                        if currentStatus != .granted {
                            ShelfCapsuleButton("Grant", symbol: "checkmark.shield", tint: .blue) {
                                uiState.grant(kind)
                            }
                        }
                        if currentStatus == .granted {
                            ShelfCapsuleButton("Revoke", symbol: "xmark.shield", tint: Color.red.opacity(0.75)) {
                                uiState.refuse(kind)
                            }
                        } else if currentStatus == .notGranted {
                            ShelfCapsuleButton("Refuse", symbol: "xmark.shield", tint: Color.red.opacity(0.75)) {
                                uiState.refuse(kind)
                            }
                        }
                        Spacer()
                        Button("Cancel") { uiState.dismissPrompt() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.28))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(ShelfTheme.borderStroke, lineWidth: 0.75)
        )
    }
}

// MARK: - Reusable In-Tool Permission Callout ------------------------------------

/// Standardized in-tool permission prompt shown when a tool hits a macOS permission wall during use.
/// Always explains *why* it's needed, reminds the user to enable **Slop Shelf**, and offers Grant & Refuse.
public struct ShelfPermissionCallout: View {
    public let kind: ShelfPermissionKind
    public let toolName: String
    public let why: String
    public var optional: Bool
    public var style: ShelfBannerStyle
    public var retryTitle: String?
    public var onRetry: (() -> Void)?
    public var onDismiss: (() -> Void)?

    public init(
        kind: ShelfPermissionKind,
        toolName: String,
        why: String,
        optional: Bool = false,
        style: ShelfBannerStyle = .warning,
        retryTitle: String? = nil,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.toolName = toolName
        self.why = why
        self.optional = optional
        self.style = style
        self.retryTitle = retryTitle
        self.onRetry = onRetry
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.accentColor)

                Text("\(kind.title) \(optional ? "Recommended" : "Required")")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white)

                Spacer(minLength: 4)

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(ShelfPressStyle())
                    .help("Dismiss permission notice")
                    .accessibilityLabel("Dismiss permission notice")
                }
            }

            Text(why)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(ShelfTheme.highlightBlue)
                    .padding(.top, 1.5)
                Text(kind.enableGuidance(forTool: toolName))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.black.opacity(0.24))
            )

            HStack(spacing: 6) {
                ShelfCapsuleButton("Grant", symbol: "checkmark.shield", tint: .blue) {
                    if ShelfPermissions.status(for: kind) == .userRefused {
                        ShelfPermissions.markNotGranted(kind)
                    }
                    ShelfPermissions.openSystemSettings(for: kind)
                }

                ShelfCapsuleButton("Refuse", symbol: "xmark.shield", tint: Color.red.opacity(0.75)) {
                    ShelfPermissions.markRefused(kind)
                    onDismiss?()
                }

                Spacer(minLength: 4)

                if let retryTitle, let onRetry {
                    ShelfCapsuleButton(retryTitle, symbol: "arrow.clockwise", action: onRetry)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(style.backgroundFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(style.borderStroke, lineWidth: 0.75)
        )
    }
}
