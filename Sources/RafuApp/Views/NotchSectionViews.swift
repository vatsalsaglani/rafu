import AppKit
import SwiftUI

// The sections of the companion (`CompanionSectionHost`). Each reads only
// `NotchCompanionModel` and scrolls inside its host's fixed height; none
// starts a process, sends input, or transmits anything on its own.

// MARK: - Agents

/// The "Agents" tab: open windows, each with its open Ensembles and the
/// agents running in them (and agents in terminals outside any Ensemble),
/// then agents outside Rafu seen through hooks. Every Rafu row is a button
/// that takes the person there.
struct CompanionEnsemblesSectionView: View {
    let model: NotchCompanionModel
    var host: CompanionHost = .notchPanel
    @Environment(\.rafuTheme) private var theme

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        let content = CompanionAgentsContent.resolve(
            editorCount: model.visibleEditorRows.count,
            outsideCount: model.externalAgentRows.count,
            query: model.searchQuery, host: host)
        VStack(spacing: 0) {
            if model.isSearchFieldVisible {
                CompanionSearchFieldView(model: model)
            }
            switch content {
            case .empty(let text):
                VStack(spacing: RafuMetrics.space2) {
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(ink.muted)
                        .multilineTextAlignment(.center)
                    CompanionTrackingHintView(model: model, host: host)
                }
                .padding(.horizontal, RafuMetrics.space4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .list:
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: CompanionChromeMetrics.sectionSpacing) {
                        ForEach(model.visibleEditorRows) { row in
                            CompanionWindowGroupView(model: model, row: row)
                        }
                        TrackedAgentsNotchView(model: model)
                        CompanionTrackingHintView(model: model, host: host)
                    }
                    .padding(.horizontal, CompanionChromeMetrics.contentHorizontalPadding)
                    .padding(.bottom, RafuMetrics.space3)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The menu bar card's one-line hint while Activity tracking is off: agents
/// outside Rafu, their sub-agents, and refresh after a turn need it. Hidden
/// on the notch, and once any provider is connected.
struct CompanionTrackingHintView: View {
    let model: NotchCompanionModel
    let host: CompanionHost
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if host == .menuBar, AgentActivityStore.shared.connectedProviders.isEmpty {
            HStack(spacing: RafuMetrics.space2) {
                Text("Connect Activity tracking to see agents outside Rafu and their sub-agents.")
                    .font(.system(size: 10))
                    .foregroundStyle(NotchInk(theme: theme).muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect…") {
                    AgentsPaneRouter.showAgentsPane()
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Show the Agents pane to connect your agents")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One window: its row (focuses the window), then its Ensembles and loose
/// agents.
struct CompanionWindowGroupView: View {
    let model: NotchCompanionModel
    let row: CompanionEditorRow

    var body: some View {
        let agents = model.windowAgents(for: row.id)
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            CompanionEditorRowView(row: row) {
                model.focusEditor(row.id)
            }
            ForEach(agents.ensembles) { ensemble in
                CompanionEnsembleBlockView(model: model, windowID: row.id, ensemble: ensemble)
            }
            if !agents.looseAgents.isEmpty {
                CompanionLooseAgentsView(model: model, agents: agents.looseAgents)
            }
        }
    }
}

/// One open Ensemble: a header that opens it, then its agents.
struct CompanionEnsembleBlockView: View {
    let model: NotchCompanionModel
    let windowID: UUID
    let ensemble: NotchEnsembleRow
    @Environment(\.rafuTheme) private var theme

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                model.openEnsemble(windowID: windowID, boardID: ensemble.id)
            } label: {
                HStack(spacing: RafuMetrics.space2) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .accessibilityHidden(true)
                    Text(ensemble.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: RafuMetrics.space2)
                    Text(summaryText)
                        .font(.system(size: 10))
                        .foregroundStyle(ink.muted)
                        .lineLimit(1)
                }
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open this Ensemble")
            .accessibilityLabel("Ensemble \(ensemble.title), \(summaryText)")
            .accessibilityHint("Activates to open this Ensemble")
            if ensemble.agents.isEmpty {
                Text("No agents here yet")
                    .font(.system(size: 10))
                    .foregroundStyle(ink.muted)
                    .padding(.leading, RafuMetrics.space4)
            } else {
                ForEach(ensemble.agents) { agent in
                    CompanionAgentRowView(model: model, row: agent)
                }
            }
        }
        .padding(.leading, RafuMetrics.space2)
    }

    private var summaryText: String {
        let summary = ensemble.summary
        guard summary.live > 0 else { return "\(ensemble.cardCount) nodes" }
        var parts = ["\(summary.live) agent\(summary.live == 1 ? "" : "s")"]
        if summary.attention > 0 { parts.append("\(summary.attention) waiting") }
        return parts.joined(separator: " · ")
    }
}

/// Agents in terminals that are not part of any open Ensemble.
struct CompanionLooseAgentsView: View {
    let model: NotchCompanionModel
    let agents: [NotchAgentRow]
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Terminals")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(NotchInk(theme: theme).muted)
                .padding(.leading, RafuMetrics.space2)
            ForEach(agents) { agent in
                CompanionAgentRowView(model: model, row: agent)
            }
        }
        .padding(.leading, RafuMetrics.space2)
    }
}

/// One agent: its vendor icon, name, and state as a glyph plus a word, then
/// its sub-agents chip when it has any.
struct CompanionAgentRowView: View {
    let model: NotchCompanionModel
    let row: NotchAgentRow
    /// A muted second line: where to answer a "Needs you" row
    /// (`CompanionUpNextContent.needsYouHint`). Only Up next passes one.
    var hint: String?
    @Environment(\.rafuTheme) private var theme

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            rowButton
            CompanionSubagentsView(subagents: row.subagents)
        }
    }

    private var rowButton: some View {
        Button {
            model.focusAgent(row)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: RafuMetrics.space2) {
                    AgentIconView(cli: row.cli, size: 14)
                        .accessibilityHidden(true)
                    Text(row.shownTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: RafuMetrics.space2)
                    if row.fullAccess {
                        CompanionFullAccessBadge()
                    }
                    Image(systemName: row.phase.symbol)
                        .font(.system(size: 10))
                        .accessibilityHidden(true)
                    Text(row.phase.label)
                        .font(
                            .system(
                                size: 10, weight: row.phase.needsAttention ? .semibold : .regular))
                }
                .foregroundStyle(row.phase.needsAttention ? ink.accent : ink.secondary)
                if let hint {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(ink.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 14 + RafuMetrics.space2)
                }
            }
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.vertical, hint == nil ? 0 : 4)
            .frame(minHeight: 26)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                    .fill(Color.white.opacity(row.phase.needsAttention ? 0.1 : 0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show \(row.shownTitle) in its window")
        .accessibilityLabel(
            hint.map { row.accessibilityLabel + ". " + $0 } ?? row.accessibilityLabel
        )
        .accessibilityHint("Activates to show this agent")
    }
}

/// "Full access" on an agent row: a shield and the words, never colour
/// alone. The row's own label carries it for VoiceOver.
private struct CompanionFullAccessBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: CanvasFullAccessBadge.full.symbol)
                .font(.system(size: 9))
            Text(CanvasFullAccessBadge.full.text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(Color.white.opacity(0.12)))
        .help(CanvasFullAccessBadge.full.help)
        .accessibilityHidden(true)
    }
}

// MARK: - Up next

/// Cider's To-do, repurposed: the attention queue. Cards for sessions with a
/// pending feed entry (with inline reply), then compact rows for any other
/// agent that needs you or has a reply ready, most urgent first. On the
/// surface in use (`CompanionHost.outsideNotices`) the rows include agents
/// outside Rafu, as information only. Opening a Rafu row clears it.
struct CompanionUpNextSectionView: View {
    let model: NotchCompanionModel
    var host: CompanionHost = .notchPanel
    @Environment(\.rafuTheme) private var theme

    @State private var feedback: String?
    @State private var clickGuard = ApprovalClickGuard()

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        let rows = model.upNextRows(for: host)
        let approvals = rows.filter {
            $0.windowID != nil && AgentRequestStore.shared.current(for: $0.id) != nil
        }
        let ids = Set(approvals.map(\.id))
        let approvalKeys = approvals.compactMap {
            AgentRequestStore.shared.current(for: $0.id)?.key
        }
        let waiting = CompanionUpNextContent.waitingRows(
            rows.filter { !ids.contains($0.id) },
            feedSessionIDs: Set(model.feedItems.map(\.sessionID)))
        if model.feedItems.isEmpty && waiting.isEmpty && approvals.isEmpty && feedback == nil {
            VStack(spacing: RafuMetrics.space2) {
                RafuMascotView(
                    state: RafuMascotState.resolve(agents: []), engaged: true, size: 44,
                    claimBounce: { _ in false })
                Text("Nothing is waiting for you")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink.primary)
                Text("An agent that finishes or asks a question shows up here.")
                    .font(.system(size: 11))
                    .foregroundStyle(ink.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, RafuMetrics.space4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: CompanionChromeMetrics.sectionSpacing) {
                    if let feedback {
                        Text(feedback)
                        Button("Dismiss") { self.feedback = nil }
                    }
                    ForEach(approvals) { row in
                        if let request = AgentRequestStore.shared.current(for: row.id) {
                            CompanionRequestView(
                                row: row, request: request, openTerminal: { model.focusAgent(row) },
                                report: { feedback = $0 }, allowsClick: { clickGuard.allowsClick }
                            )
                            .id(request.key)
                            .padding(.horizontal, CompanionChromeMetrics.contentHorizontalPadding)
                            .onContinuousHover { phase in
                                if case .active = phase, host != .menuBar {
                                    model.noteApprovalInteraction()
                                }
                            }
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    if host != .menuBar { model.noteApprovalInteraction() }
                                })
                        }
                    }
                    if host != .islandCard {
                        CompanionAttentionFeedView(model: model, excluding: ids)
                    }
                    if host != .islandCard && !waiting.isEmpty {
                        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                            ForEach(waiting) { row in
                                if row.windowID == nil {
                                    TrackedAgentNotchRow(row: row, among: waiting)
                                } else {
                                    CompanionAgentRowView(
                                        model: model, row: row,
                                        hint: CompanionUpNextContent.needsYouHint(
                                            phase: row.phase, cli: row.cli, hasWindow: true,
                                            claudeAnswersEnabled: AgentActivityStore.shared
                                                .claudeAnswersEnabled,
                                            request: AgentRequestStore.shared.current(
                                                for: row.id),
                                            notificationMessage: row.notificationMessage))
                                }
                            }
                        }
                        .padding(.horizontal, CompanionChromeMetrics.contentHorizontalPadding)
                    }
                }
                .padding(.bottom, RafuMetrics.space3)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollIndicators(.automatic)
            .onChange(of: approvalKeys, initial: true) { _, keys in
                clickGuard.noteRows(keys)
            }
            .onChange(of: model.hoverState == .pinned && !approvals.isEmpty, initial: true) {
                _, visible in
                if host != .menuBar { model.setApprovalRowsVisible(visible) }
            }
            .onDisappear {
                if host != .menuBar { model.setApprovalRowsVisible(false) }
            }
        }
    }
}

// MARK: - Now Playing

/// What is playing, ported from Cider's Now Playing tab (see
/// `NotchNowPlaying`): system media through the bundled adapter, or Music
/// and Spotify as the fallback. On the fallback, until the person connects,
/// Rafu sends no Apple events; the track still appears when a player
/// announces it.
struct CompanionNowPlayingSectionView: View {
    let model: NotchCompanionModel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    private var player: NotchNowPlaying { model.nowPlaying }
    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        VStack(spacing: RafuMetrics.space3) {
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .frame(width: 64, height: 64)
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 26))
                        .foregroundStyle(ink.accent)
                        .accessibilityHidden(true)
                }
            VStack(spacing: 3) {
                Text(player.hasTrack ? player.title : "Your music, right here")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ink.primary)
                    .lineLimit(2)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(ink.muted)
                    .lineLimit(3)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            controls
            waveform
            Spacer(minLength: 0)
        }
        .padding(.horizontal, RafuMetrics.space4)
    }

    private var detail: String {
        if player.hasTrack {
            return [player.artist, player.source].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if player.isSystemMedia { return "Play something in any app on this Mac." }
        if player.needsPermission {
            return
                "Allow Rafu to control Music and Spotify in System Settings ▸ Privacy & Security ▸ Automation."
        }
        if player.unavailable { return "Couldn’t read playback. Try again." }
        if !player.isConnected {
            return
                "Rafu can show what Music or Spotify is playing. macOS asks before Rafu may talk to them."
        }
        return "Play something in Music or Spotify."
    }

    @ViewBuilder
    private var controls: some View {
        if player.hasTrack {
            HStack(spacing: RafuMetrics.space5) {
                transport("Previous track", symbol: "backward.fill") { player.previous() }
                transport(
                    player.playing ? "Pause" : "Play",
                    symbol: player.playing ? "pause.fill" : "play.fill"
                ) { player.togglePlayback() }
                transport("Next track", symbol: "forward.fill") { player.next() }
            }
        } else if player.isSystemMedia {
            transport("Check now playing", symbol: "arrow.clockwise") { player.refresh() }
        } else if player.needsPermission {
            Button("Open Automation Settings") { Self.openAutomationSettings() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Open System Settings to allow Rafu to control Music and Spotify")
        } else if !player.isConnected {
            Button("Connect Music and Spotify") { player.connect() }
                .buttonStyle(RafuProminentButtonStyle(compact: true))
                .help("Let Rafu ask Music and Spotify what is playing")
        } else {
            transport("Check now playing", symbol: "arrow.clockwise") { player.refresh() }
                .disabled(player.refreshing)
        }
    }

    private func transport(_ label: String, symbol: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(ink.primary)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// A calm wave while music plays; still under Reduce Motion, while the
    /// panel is hidden or the screen is locked, and flat when paused.
    private var waveform: some View {
        let moving = player.playing && !reduceMotion && motionAllowed
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) {
            context in
            Canvas { drawing, size in
                let time = moving ? context.date.timeIntervalSinceReferenceDate : 0
                for layer in 0..<3 {
                    var path = Path()
                    let width = Double(size.width)
                    let middle = Double(size.height) / 2
                    for x in stride(from: 0.0, through: width, by: 2) {
                        let envelope: Double = sin(x / width * .pi)
                        let swing: Double = player.playing ? 9.0 : 2.0
                        let phase: Double = x / 18 + time * 3 + Double(layer)
                        let y: Double = middle + sin(phase) * envelope * swing
                        if x == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    drawing.stroke(
                        path, with: .color(ink.accent.opacity(0.8 - Double(layer) * 0.2)),
                        lineWidth: 1.5)
                }
            }
        }
        .frame(height: 24)
        .accessibilityHidden(true)
    }

    private static func openAutomationSettings() {
        guard
            let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
            )
        else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Usage

/// Cider's Usage tab: one compact card per provider — brand icon, name,
/// "Just updated" or a spinner, up to three rings with reset countdowns, and
/// one pace line. Token-only providers keep a compact text line. Read-only
/// and refreshed on a TTL; the model owns the reads. "Connect for exact
/// usage…" opens Settings ▸ Usage, where the Connect flow and its
/// explanation live.
struct CompanionUsageSectionView: View {
    let model: NotchCompanionModel
    /// The island card has no tab row, so only there does this header carry
    /// a close button. The menu bar card closes from its tab row.
    var host: CompanionHost = .notchPanel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.openSettings) private var openSettings

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        let providers = model.usageSectionProviders
        VStack(spacing: 0) {
            HStack {
                Text("Agent usage")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                Spacer()
                Button {
                    model.refreshUsage(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(ink.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isUsageRefreshing)
                .help("Refresh usage")
                .accessibilityLabel("Refresh usage")
                // The island card has no tab row and no pin, so the close
                // control lives here; a tap on the capsule also closes it.
                if host == .islandCard {
                    Button {
                        model.escapePressed()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close")
                    .accessibilityLabel("Close usage panel")
                }
            }
            .padding(.horizontal, CompanionChromeMetrics.contentHorizontalPadding)
            if providers.isEmpty {
                Text("No usage data yet. Turn providers on in Settings ▸ Usage.")
                    .font(.system(size: 11))
                    .foregroundStyle(ink.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, RafuMetrics.space4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: CompanionChromeMetrics.sectionSpacing) {
                        ForEach(providers, id: \.self) { providerID in
                            CompanionUsageProviderGroup(
                                model: model, providerID: providerID,
                                openUsageSettings: { openUsageSettings() })
                        }
                    }
                    .padding(.horizontal, CompanionChromeMetrics.contentHorizontalPadding)
                    .padding(.bottom, RafuMetrics.space3)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { model.refreshUsage() }
    }

    /// The notch panel never takes the app's activation, so activate first;
    /// then open Settings on the Usage pane.
    private func openUsageSettings() {
        SettingsPaneRouter.shared.request(.usage)
        NSApp.activate()
        openSettings()
    }
}

/// One provider in the notch, and for Claude Code or Codex each agent
/// profile account after it. The default card says "Default" only when the
/// agent has a profile card. More than three accounts of one agent fold:
/// the rest open from "N more accounts".
struct CompanionUsageProviderGroup: View {
    let model: NotchCompanionModel
    let providerID: UsageProviderID
    let openUsageSettings: @MainActor () -> Void
    @State private var showsAllAccounts = false

    /// The default card and this many profile cards show before the fold.
    static let unfoldedProfileCards = 2

    var body: some View {
        let accounts = model.usageAccountCards(
            for: providerID, showsNames: model.usageShowsProfileNames)
        let folded = accounts.count > Self.unfoldedProfileCards + 1
        let shown =
            folded && !showsAllAccounts
            ? Array(accounts.prefix(Self.unfoldedProfileCards)) : accounts
        VStack(spacing: CompanionChromeMetrics.sectionSpacing) {
            CompanionUsageCardView(
                model: model, providerID: providerID,
                account: accounts.isEmpty ? nil : .defaultAccount,
                openUsageSettings: openUsageSettings)
            ForEach(shown) { account in
                CompanionUsageAccountCardView(model: model, account: account)
            }
            if folded {
                CompanionUsageFoldButton(
                    hiddenCount: accounts.count - Self.unfoldedProfileCards,
                    isExpanded: $showsAllAccounts)
            }
        }
    }
}

/// "2 more accounts" / "Show fewer accounts". Not a gesture: a button with
/// a keyboard path and a label.
private struct CompanionUsageFoldButton: View {
    let hiddenCount: Int
    @Binding var isExpanded: Bool
    @Environment(\.rafuTheme) private var theme

    private var ink: NotchInk { NotchInk(theme: theme) }

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
                Text(
                    isExpanded
                        ? "Show fewer accounts"
                        : "\(hiddenCount) more account\(hiddenCount == 1 ? "" : "s")"
                )
                .font(.system(size: 10.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink.secondary)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One agent profile account in the notch: the compact card with the
/// profile's icon and name at its head. Read only: no Connect (exact
/// percent for a profile is a later package).
private struct CompanionUsageAccountCardView: View {
    let model: NotchCompanionModel
    let account: UsageAccountCardModel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let providerID = account.account.provider
        UsageProviderCardView(
            card: account.card, providerID: providerID,
            displayName: UsageProviderRegistry.descriptor(for: providerID)?.displayName
                ?? providerID.rawValue,
            authPattern: .localZeroConfig, mode: model.usageDisplayMode,
            isRefreshing: model.isUsageRefreshing, compact: true,
            ink: .notch(
                theme: theme, palette: model.usageRingPalette,
                increasedContrast: contrast == .increased),
            connect: nil,
            account: UsageCardAccountHead(label: account.label, icon: account.icon))
    }
}

/// One provider in the notch: the compact `UsageProviderCardView`.
struct CompanionUsageCardView: View {
    let model: NotchCompanionModel
    let providerID: UsageProviderID
    let account: UsageCardAccountHead?
    let openUsageSettings: @MainActor () -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    init(
        model: NotchCompanionModel, providerID: UsageProviderID,
        account: UsageCardAccountHead? = nil,
        openUsageSettings: @escaping @MainActor () -> Void
    ) {
        self.model = model
        self.providerID = providerID
        self.account = account
        self.openUsageSettings = openUsageSettings
    }

    var body: some View {
        let descriptor = UsageProviderRegistry.descriptor(for: providerID)
        UsageProviderCardView(
            card: model.usageCard(for: providerID), providerID: providerID,
            displayName: descriptor?.displayName ?? providerID.rawValue,
            authPattern: descriptor?.authPattern ?? .unavailable,
            mode: model.usageDisplayMode, isRefreshing: model.isUsageRefreshing,
            compact: true,
            ink: .notch(
                theme: theme, palette: model.usageRingPalette,
                increasedContrast: contrast == .increased),
            connect: openUsageSettings, account: account)
    }
}
