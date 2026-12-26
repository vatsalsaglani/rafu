import SwiftUI

/// Typed renderer requests. TG-30 maps these requests to the frozen group
/// command contract; this view never gains workspace or process ownership.
nonisolated enum TerminalGroupViewAction: Equatable, Sendable {
    case focus(TerminalPaneID)
    case setDividerFraction(TerminalGroupSplitID, Double)
    case rename(TerminalPaneID, String?)
    case close(TerminalPaneID)
    case restart(TerminalPaneID)
    case start(TerminalPaneID)
    case startAll(TerminalGroupID)
}

/// The immutable textual presentation for a terminal pane. Keeping it pure
/// makes unavailable and stopped layouts safe to render with no controller.
nonisolated enum TerminalPanePresentation {
    static func name(for pane: TerminalPaneSnapshot) -> String {
        pane.explicitUserName?.rawValue
            ?? pane.reportedTitle?.rawValue
            ?? "Terminal Pane"
    }

    /// The name shown in the pane header: the user's name, then a title the
    /// shell reported (unless it is only a path), then an automatic
    /// "command — folder" name from the working directory.
    static func displayName(for pane: TerminalPaneSnapshot, workingDirectory: String?) -> String {
        if let explicit = pane.explicitUserName?.rawValue { return explicit }
        if let title = pane.reportedTitle?.rawValue,
            !WorkspaceTerminalController.isPathLikeTitle(title)
        {
            return title
        }
        let folder = TerminalNaming.folderName(
            path: workingDirectory ?? folderLabel(for: pane), workspaceRoot: nil)
        return TerminalNaming.automaticName(
            command: providerIdentity(for: pane.runtimeKind), folder: folder)
    }

    static func providerIdentity(for kind: TerminalPaneRuntimeKind) -> String {
        switch kind {
        case .ordinaryShell: "Shell"
        case .directAgentTerminal(let provider): provider.displayName
        case .unavailableAgentTerminal: "Agent Terminal"
        case .unavailableEnsemble: "Ensemble"
        }
    }

    static func statusLabel(
        for pane: TerminalPaneSnapshot,
        controllerStatus: TerminalSessionStatus?
    ) -> String {
        if controllerStatus == .bell { return "Attention" }
        return switch pane.status {
        case .idle: "Idle"
        case .live: "Running"
        case .exited: "Exited"
        case .stopped: "Stopped"
        case .unavailable: "Unavailable"
        }
    }

    static func unavailableMessage(for kind: TerminalPaneRuntimeKind) -> String? {
        switch kind {
        case .unavailableAgentTerminal:
            "Agent Terminal profiles are not saved in this version."
        case .unavailableEnsemble:
            "Ensemble terminal profiles are not saved in this version."
        case .ordinaryShell, .directAgentTerminal:
            nil
        }
    }

    /// The folder a start uses: the last working folder, else the starting
    /// folder.
    static func folderLabel(for pane: TerminalPaneSnapshot) -> String? {
        pane.launchProfile?.preferredStartFolder.rawValue
    }

    /// The stopped-pane text when the saved folder is gone and a start uses
    /// the workspace folder (ADR 0023, 2026-11-15 amendment).
    static let workspaceFolderFallbackDescription =
        "Start this pane when you are ready. Its saved folder is gone, so it starts in the workspace folder."

    /// The stopped-pane text, naming the folder Start Shell uses.
    static func stoppedDescription(
        for pane: TerminalPaneSnapshot, startsInWorkspaceFolder: Bool = false
    ) -> String {
        if startsInWorkspaceFolder, pane.launchProfile != nil {
            return workspaceFolderFallbackDescription
        }
        guard let folder = folderLabel(for: pane) else {
            return "Start this pane when you are ready."
        }
        let place =
            folder == "." ? "the workspace folder" : CanvasCardPresentation.folderName(folder)
        return "Start this pane when you are ready. It starts in \(place)."
    }

    /// The stopped-pane "Start All N Panes" title, or `nil` when fewer than
    /// two panes can start (Start Shell is enough then). It counts the panes
    /// Start All targets (`TerminalGroupSnapshot.restartablePanes`).
    static func startAllTitle(for snapshot: TerminalGroupSnapshot) -> String? {
        let count = snapshot.restartablePanes.count
        return count >= 2 ? "Start All \(count) Panes" : nil
    }

    /// The VoiceOver label for the same button, naming the group.
    static func startAllAccessibilityLabel(for snapshot: TerminalGroupSnapshot) -> String? {
        let count = snapshot.restartablePanes.count
        return count >= 2 ? "Start all \(count) panes in \(snapshot.name.rawValue)" : nil
    }

    static func themeColor(
        for pane: TerminalPaneSnapshot,
        controllerColor: TerminalPaneThemeColor?
    ) -> TerminalPaneThemeColor? {
        controllerColor ?? pane.themeColor
    }
}

/// Snapshot-driven recursive Terminal Group renderer. It receives existing
/// controllers from its owner and only sends typed user intent back out.
struct TerminalGroupView: View {
    let snapshot: TerminalGroupSnapshot
    let controllerForPane: @MainActor (TerminalPaneID) -> WorkspaceTerminalController?
    let action: (TerminalGroupViewAction) -> Void
    let theme: RafuTheme
    var requestFocusToken: UInt64 = 0
    /// Stopped panes whose start falls back to the workspace folder.
    var workspaceFolderFallbackPaneIDs: Set<TerminalPaneID> = []

    init(
        snapshot: TerminalGroupSnapshot,
        controllerForPane: @escaping @MainActor (TerminalPaneID) -> WorkspaceTerminalController?,
        action: @escaping (TerminalGroupViewAction) -> Void,
        theme: RafuTheme,
        requestFocusToken: UInt64 = 0,
        workspaceFolderFallbackPaneIDs: Set<TerminalPaneID> = []
    ) {
        self.snapshot = snapshot
        self.controllerForPane = controllerForPane
        self.action = action
        self.theme = theme
        self.requestFocusToken = requestFocusToken
        self.workspaceFolderFallbackPaneIDs = workspaceFolderFallbackPaneIDs
    }

    var body: some View {
        rendered(snapshot.root)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Terminal Group \(snapshot.name.rawValue)")
            // Frosted: each pane's header and terminal paint themselves.
            .rafuDeckFill(theme.palette.editorBackground, .underlay)
    }

    private func rendered(_ node: TerminalGroupNode) -> AnyView {
        switch node {
        case .pane(let paneID):
            if let pane = snapshot.panes.first(where: { $0.id == paneID }) {
                AnyView(
                    TerminalGroupPaneView(
                        pane: pane,
                        controller: controllerForPane(paneID),
                        isFocused: snapshot.focusedPaneID == paneID,
                        requestFocusToken: requestFocusToken,
                        startsInWorkspaceFolder: workspaceFolderFallbackPaneIDs.contains(paneID),
                        groupID: snapshot.id,
                        startAllTitle: TerminalPanePresentation.startAllTitle(for: snapshot),
                        startAllAccessibilityLabel:
                            TerminalPanePresentation.startAllAccessibilityLabel(for: snapshot),
                        action: action,
                        theme: theme
                    )
                    .id(paneID)
                )
            } else {
                AnyView(
                    ContentUnavailableView("Terminal Pane Unavailable", systemImage: "terminal")
                        .id(paneID)
                )
            }
        case .split(let id, let axis, let fraction, let first, let second):
            AnyView(
                TerminalGroupSplitView(
                    id: id,
                    axis: axis,
                    fraction: fraction,
                    onUserDividerChange: { splitID, updatedFraction in
                        action(.setDividerFraction(splitID, updatedFraction))
                    },
                    first: { rendered(first) },
                    second: { rendered(second) }
                )
                .id(id)
                .accessibilityLabel(
                    axis == .columns ? "Terminal panes side by side" : "Terminal panes stacked")
            )
        }
    }
}

private struct TerminalGroupPaneView: View {
    let pane: TerminalPaneSnapshot
    let controller: WorkspaceTerminalController?
    let isFocused: Bool
    let requestFocusToken: UInt64
    let startsInWorkspaceFolder: Bool
    let groupID: TerminalGroupID
    /// "Start All N Panes", or `nil` when fewer than two panes can start.
    let startAllTitle: String?
    let startAllAccessibilityLabel: String?
    let action: (TerminalGroupViewAction) -> Void
    let theme: RafuTheme

    @State private var isEditingName = false
    @State private var nameDraft = ""
    @FocusState private var nameFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if let controller {
                AgentConnectNoticeStrip(terminalID: controller.id)
            }
            terminalContent
        }
        .rafuDeckFill(theme.palette.editorBackground, .underlay)
        .overlay {
            if isFocused {
                Rectangle()
                    .strokeBorder(
                        theme.palette.info,
                        style: StrokeStyle(
                            lineWidth: 1.5,
                            lineCap: .round,
                            dash: [2, 4]
                        )
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                Rectangle()
                    .strokeBorder(theme.palette.borderSubtle, lineWidth: RafuMetrics.hairline)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(displayName), \(statusLabel), \(folderAccessibilityLabel)"
        )
        .accessibilityValue(isFocused ? "Focused pane" : "Pane")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(paneTint)
                .frame(width: 3, height: 18)
                .accessibilityHidden(true)
            nameControl
            Text(
                "\(TerminalPanePresentation.providerIdentity(for: pane.runtimeKind)) · \(statusLabel)"
            )
            .font(.rafu(.caption))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(1)
            .help(metadataHelp)
            Spacer(minLength: 4)
            Button {
                beginNameEdit()
            } label: {
                Image(systemName: "pencil")
                    .rafuFrame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Rename terminal pane")
            .accessibilityLabel("Rename \(displayName)")
            if pane.status == .exited, pane.runtimeKind == .ordinaryShell {
                Button {
                    action(.restart(pane.id))
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rafuFrame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Restart terminal pane")
                .accessibilityLabel("Restart \(displayName)")
            }
            if pane.status == .stopped, pane.startAvailability == .available {
                Button {
                    action(.start(pane.id))
                } label: {
                    Image(systemName: "play.fill")
                        .rafuFrame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("Start terminal pane")
                .accessibilityLabel("Start \(displayName)")
            }
            Button {
                action(.close(pane.id))
            } label: {
                Image(systemName: "xmark")
                    .rafuFrame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("Close terminal pane")
            .accessibilityLabel("Close \(displayName)")
        }
        .padding(.horizontal, 8)
        .rafuFrame(minHeight: 28)
        .background(paneTint.opacity(0.14))
        // Solid has the pane's opaque base under the tint; Frosted does not.
        .rafuDeckFill(theme.palette.editorBackground, .frostedBase)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.palette.borderSubtle)
                .frame(height: RafuMetrics.hairline)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var nameControl: some View {
        if isEditingName {
            TextField("Terminal Pane", text: $nameDraft)
                .textFieldStyle(.plain)
                .font(.rafu(.callout).weight(.medium))
                .lineLimit(1)
                .focused($nameFieldFocused)
                .onSubmit(commitNameEdit)
                .onExitCommand(perform: cancelNameEdit)
                .onAppear { nameFieldFocused = true }
                .accessibilityLabel("Terminal pane name")
        } else {
            Text(displayName)
                .font(.rafu(.callout).weight(.medium))
                .lineLimit(1)
                .help(metadataHelp)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var displayName: String {
        TerminalPanePresentation.displayName(
            for: pane,
            workingDirectory: controller?.currentDirectoryPath ?? controller?.startingDirectory)
    }

    private var paneTint: Color {
        switch TerminalPanePresentation.themeColor(
            for: pane, controllerColor: controller?.terminalPaneThemeColor)
        {
        case .accent: theme.palette.accent
        case .info: theme.palette.info
        case .success: theme.palette.success
        case .warning: theme.palette.warning
        case .error: theme.palette.error
        case .muted, .none: theme.palette.textMuted
        }
    }

    private var metadataHelp: String {
        var values = [statusLabel]
        if let folder = TerminalPanePresentation.folderLabel(for: pane) {
            values.append("Folder \(folder)")
        } else {
            values.append("No saved starting folder")
        }
        if isFocused { values.append("Focused pane") }
        return values.joined(separator: ", ")
    }

    private func beginNameEdit() {
        nameDraft = pane.explicitUserName?.rawValue ?? ""
        isEditingName = true
    }

    private func commitNameEdit() {
        action(.rename(pane.id, nameDraft))
        isEditingName = false
        nameFieldFocused = false
    }

    private func cancelNameEdit() {
        isEditingName = false
        nameFieldFocused = false
    }

    @ViewBuilder
    private var terminalContent: some View {
        if let controller {
            TerminalHostView(
                controller: controller,
                theme: theme,
                paneID: pane.id,
                isFocusedPane: isFocused,
                requestFocusToken: requestFocusToken,
                onDidBecomeFirstResponder: { paneID in
                    action(.focus(paneID))
                }
            )
        } else if let message = TerminalPanePresentation.unavailableMessage(for: pane.runtimeKind) {
            ContentUnavailableView(
                "Terminal Pane Unavailable", systemImage: "terminal", description: Text(message)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rafuDeckFill(theme.palette.editorBackground, .frostedBase)
        } else if pane.status == .stopped {
            ContentUnavailableView {
                Label("Terminal Pane Stopped", systemImage: "stop.circle")
            } description: {
                Text(
                    TerminalPanePresentation.stoppedDescription(
                        for: pane, startsInWorkspaceFolder: startsInWorkspaceFolder))
            } actions: {
                if pane.startAvailability == .available {
                    HStack(spacing: RafuMetrics.space2) {
                        Button("Start Shell") {
                            action(.start(pane.id))
                        }
                        .buttonStyle(RafuProminentButtonStyle())
                        .help("Start terminal pane")
                        .accessibilityLabel("Start \(displayName)")
                        if let startAllTitle {
                            Button(startAllTitle) {
                                action(.startAll(groupID))
                            }
                            .buttonStyle(RafuSecondaryButtonStyle())
                            .help(
                                "Starts every stopped or exited shell pane in this group. No command runs."
                            )
                            .accessibilityLabel(startAllAccessibilityLabel ?? startAllTitle)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rafuDeckFill(theme.palette.editorBackground, .frostedBase)
        } else {
            ContentUnavailableView(
                "Terminal Pane Unavailable",
                systemImage: "terminal",
                description: Text("The terminal controller is unavailable.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rafuDeckFill(theme.palette.editorBackground, .frostedBase)
        }
    }

    private var statusLabel: String {
        TerminalPanePresentation.statusLabel(for: pane, controllerStatus: controller?.status)
    }

    private var folderAccessibilityLabel: String {
        if let folderLabel = TerminalPanePresentation.folderLabel(for: pane) {
            return "Folder \(folderLabel)"
        }
        return "No saved starting folder"
    }
}
