import RafuCore
import SwiftUI

/// What a terminal node's header draws at each width. One pure place for the
/// order in which parts give way as the header narrows: the percent text, then
/// the usage rings, then the agent profile badge (its text first, then its
/// mark), then the elapsed time. The title truncates last.
///
/// `cardWidth` is in board points; the widths of each rule are on screen
/// (board width times `scale`).
nonisolated struct CanvasHeaderMarkPlan: Equatable, Sendable {
    let rings: TerminalTitleRingsLayout
    let badge: CanvasAgentProfileBadge.Fit
    let showsElapsed: Bool

    /// Below this on-screen header width the agent pill drops its elapsed time.
    static let minimumElapsedWidth: Double = 260

    static func resolve(
        cardWidth: Double, scale: Double, showsReturnToBoard: Bool, ringsOn: Bool
    ) -> CanvasHeaderMarkPlan {
        CanvasHeaderMarkPlan(
            rings: TerminalTitleRingsLayout.resolve(
                headerWidth: cardWidth * scale, showsReturnToBoard: showsReturnToBoard,
                scale: scale, isOn: ringsOn),
            badge: CanvasAgentProfileBadge.fit(cardWidth: cardWidth, scale: scale),
            showsElapsed: cardWidth * scale >= minimumElapsedWidth)
    }
}

/// The usage marks in an Ensemble terminal node's header: one ring for this
/// terminal's share of its account's 5-hour tokens, and two rings for the
/// account (5-hour outside, weekly inside). A leaf view: it reads the usage
/// values itself, so a new number draws only this view and not the header.
///
/// It draws nothing when no Claude Code or Codex agent runs in the node, and
/// no ring for an account with no percent. It owns the usage popover, which
/// "Show Usage" in the node menu and the Ensemble menu opens too, also when
/// the rings are off or the header is too narrow for them.
struct CanvasHeaderUsageMark: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(TerminalTitleRingsPreference.key) private var ringsOn = true
    let card: CanvasCard
    let session: WorkspaceSession
    let board: CanvasBoardState
    let showsReturnToBoard: Bool

    private var store: TerminalTitleUsageStore { .shared }

    var body: some View {
        if let account = resolvedAccount() {
            let companion = NotchCompanionModel.shared
            let plan = CanvasHeaderMarkPlan.resolve(
                cardWidth: card.rect.width, scale: board.viewport.scale,
                showsReturnToBoard: showsReturnToBoard, ringsOn: ringsOn)
            let value = TerminalTitleUsageValue.make(
                accountName: account.name, snapshot: account.card?.snapshot,
                share: store.shares[card.id])
            let isDrawn = plan.rings != .hidden && !value.isEmpty
            let isPresented = store.presentedCard == card.id
            let wantsShare = plan.rings != .hidden || isPresented
            let trigger = Trigger(
                request: wantsShare ? account.request : nil,
                revision: AgentActivityStore.shared.replyRevision,
                usageStamp: companion.usageStamp)
            mark(value: value, plan: plan, isDrawn: isDrawn, companion: companion)
                .popover(
                    isPresented: Binding(
                        get: { isPresented },
                        set: { shown in if !shown { store.dismiss(card.id) } }),
                    arrowEdge: .bottom
                ) {
                    CanvasHeaderUsagePopover(
                        kind: account.kind, head: account.head, card: account.card,
                        shareLine: store.shares[card.id].map {
                            TerminalTitleUsageValue.shareLine(
                                share: $0, accountName: account.name)
                        }
                    )
                    .rafuTypeScope()
                }
                .task(id: trigger) {
                    store.request(trigger.request, card: card.id)
                }
                .onChange(of: isDrawn, initial: true) { _, drawn in
                    store.setDrawn(drawn, card: card.id)
                }
                .onAppear { store.setAnchored(true, card: card.id) }
                .onDisappear {
                    store.setDrawn(false, card: card.id)
                    store.setAnchored(false, card: card.id)
                    store.forget(card: card.id)
                }
        }
    }

    @ViewBuilder
    private func mark(
        value: TerminalTitleUsageRingsValue, plan: CanvasHeaderMarkPlan, isDrawn: Bool,
        companion: NotchCompanionModel
    ) -> some View {
        if isDrawn {
            TerminalTitleUsageRings(
                value: value, layout: plan.rings,
                ink: .settings(
                    theme: theme, palette: companion.usageRingPalette,
                    increasedContrast: contrast == .increased)
            ) {
                if store.presentedCard == card.id {
                    store.dismiss(card.id)
                } else {
                    store.show(card.id)
                }
            }
        } else {
            // The place the popover hangs from while no ring draws.
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    /// Asks for a share again after a turn ended, after a usage refresh, or
    /// when the terminal's session or account changed.
    private struct Trigger: Hashable {
        let request: TerminalTitleUsageStore.Request?
        let revision: Int
        let usageStamp: Double
    }

    private struct ResolvedAccount {
        let kind: AgentProfileKind
        /// The profile name, "Default" for the default account of an agent
        /// that has profiles, or `nil`.
        let name: String?
        let head: UsageCardAccountHead?
        let card: UsageProviderCardModel?
        let request: TerminalTitleUsageStore.Request?
    }

    /// The account the node's agent uses, or `nil` when no Claude Code or
    /// Codex agent runs in the node, or the node names a removed profile.
    private func resolvedAccount() -> ResolvedAccount? {
        let profiles = CanvasAgentProfiles.current
        guard case .terminal(let groupID) = card.content,
            let kind = profiles.runningKind(of: card, in: session)
        else { return nil }
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        let companion = NotchCompanionModel.shared
        let root: URL?
        let name: String?
        let head: UsageCardAccountHead?
        let model: UsageProviderCardModel?
        switch profiles.account(at: place, kind: kind) {
        case .missing:
            return nil
        case .default:
            root = TerminalShareReader.defaultRoot(for: kind)
            model = companion.usageCard(for: kind.usageProvider)
            let hasProfiles = !profiles.profiles(of: kind).isEmpty
            name = hasProfiles ? UsageAccountLabels.defaultLabel : nil
            head = hasProfiles ? .defaultAccount : nil
        case .profile(let id):
            let profile = profiles.profile(id: id)
            root = profile.flatMap {
                TerminalShareReader.root(forProfileFolder: $0.configDirectory)
            }
            model = companion.usageAccountCard(
                for: UsageAccountID(provider: kind.usageProvider, profileID: id))
            name = profile?.name
            head = profile.map { UsageCardAccountHead(label: $0.name, icon: $0.icon ?? .fallback) }
        }
        let request = sessionID(kind: kind, groupID: groupID).flatMap { id in
            root.map { TerminalTitleUsageStore.Request(kind: kind, root: $0, sessionID: id) }
        }
        return ResolvedAccount(
            kind: kind, name: name, head: head, card: model, request: request)
    }

    /// The agent's session id in this terminal, read only. Codex: the thread
    /// id the bridge captured, else the hook session. Claude Code: the hook
    /// session, which needs Activity tracking. `nil` gives no terminal ring.
    private func sessionID(kind: AgentProfileKind, groupID: TerminalGroupID) -> String? {
        guard let pane = session.terminal.terminalGroup(groupID)?.panes.first else { return nil }
        if kind == .codex, let controllerID = pane.sessionID,
            let thread = CanvasLiveBridge.shared.codexThreadID(controllerID: controllerID)
        {
            return thread
        }
        guard let controller = session.terminal.terminalController(for: pane.id),
            let tracked = AgentActivityStore.shared.trackedSession(for: controller),
            tracked.provider.rawValue == kind.rawValue
        else { return nil }
        return tracked.sessionID
    }
}

/// The popover of the usage mark: the account's usage card and the share
/// line. Buttons only, no text field, so no key reaches a board shortcut.
private struct CanvasHeaderUsagePopover: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.openSettings) private var openSettings
    let kind: AgentProfileKind
    let head: UsageCardAccountHead?
    let card: UsageProviderCardModel?
    let shareLine: String?

    var body: some View {
        let companion = NotchCompanionModel.shared
        let provider = kind.usageProvider
        VStack(alignment: .leading, spacing: 10) {
            UsageProviderCardView(
                card: card, providerID: provider,
                displayName: UsageProviderRegistry.descriptor(for: provider)?.displayName
                    ?? kind.displayName,
                authPattern: .localZeroConfig, mode: companion.usageDisplayMode,
                isRefreshing: companion.isUsageRefreshing, compact: true,
                ink: .settings(
                    theme: theme, palette: companion.usageRingPalette,
                    increasedContrast: contrast == .increased),
                connect: nil, account: head)
            if let shareLine {
                Text(shareLine)
                    .font(.rafu(.callout))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("All accounts…") {
                companion.revealUsage {
                    SettingsPaneRouter.shared.request(.usage)
                    openSettings()
                }
            }
        }
        .padding(12)
        .rafuFrame(width: 300, alignment: .leading)
    }
}

/// "Show Usage" in the node menu and in Ensemble: opens the usage popover of
/// a terminal node. It stays when the rings are off. Off while the node shows
/// no usage mark place (no Claude Code or Codex agent runs in it, or its
/// header is not on screen).
struct CanvasShowUsageButton: View {
    let card: CanvasCardID
    var systemImage: String?

    var body: some View {
        let store = TerminalTitleUsageStore.shared
        Group {
            if let systemImage {
                Button("Show Usage", systemImage: systemImage) { store.show(card) }
            } else {
                Button("Show Usage") { store.show(card) }
            }
        }
        .disabled(!store.canShow(card))
    }
}
