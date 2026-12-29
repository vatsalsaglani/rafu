import RafuCore
import SwiftUI

/// The replies of the agents, one above the other, on the message field of the
/// board. It is not in a view that reads the board, so a reply runs no card.
struct CanvasReplyStack: View {
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.canvasReplyGlass) private var standard
    @Environment(\.appearsActive) private var windowIsKey
    @Environment(\.rafuTypeScale) private var scale
    @RafuScaled(CanvasMessageField.reserve) private var fieldReserve

    let board: CanvasBoardState
    let store: CanvasReplyStore
    let mode: CanvasReplyMode
    /// The size of the board.
    let size: CGSize
    let showsField: Bool
    /// The live preview has sample replies, and reads no agent.
    var isSample = false

    /// Its own, so that no card reads it.
    @State private var motion = CanvasBoardMotion()

    private struct Row: Identifiable {
        enum Content {
            case folded(title: String)
            case pair(CanvasReplyPair)
            case digest(CanvasReplyDigest)
            case group(CanvasReplyGroup)
        }
        enum ID: Hashable {
            case folded, digest
            case group(CanvasReplyGroup.ID)
        }
        let id: ID
        let content: Content
    }

    /// From top to bottom.
    private func rows(_ replies: CanvasReplyBoard, _ plan: CanvasReplyLayout.Arrangement) -> [Row] {
        var rows: [Row] = []
        if plan.folds {
            rows.append(Row(id: .folded, content: .folded(title: Self.foldedTitle(plan))))
        }
        rows += plan.pairs.reversed().compactMap { id in
            replies.pairs[id].map { Row(id: .group(id), content: .pair($0)) }
        }
        rows += plan.shown.reversed().compactMap { id in
            replies[id].map { Row(id: .group(id), content: .group($0)) }
        }
        if let digest = replies.digest { rows.append(Row(id: .digest, content: .digest(digest))) }
        return rows
    }

    static func foldedTitle(_ plan: CanvasReplyLayout.Arrangement) -> String {
        guard plan.foldedPairs == 0 else {
            return "+ \(plan.foldedCount + plan.foldedPairs) more"
        }
        return "+ \(plan.foldedCount) more \(plan.foldedCount == 1 ? "agent" : "agents")"
    }

    private func plan(_ replies: CanvasReplyBoard) -> CanvasReplyLayout.Arrangement {
        // The digest has the replies, and not the questions and the problems.
        let groups = replies.groups.filter { $0.kind != .reply || replies.digest == nil }
        return CanvasReplyLayout.arrange(
            groups, pairs: replies.pairs.shown.map(\.id),
            waitingPairs: replies.pairs.foldedCount, open: replies.open ?? replies.pairs.open,
            boardHeight: size.height,
            fieldHeight: showsField ? fieldReserve : 56, scale: scale)
    }

    var body: some View {
        let replies = store.replies
        let plan = plan(replies)
        let rows = rows(replies, plan)
        let gap = CanvasReplyLayout.gap(mode)
        VStack(spacing: gap) {
            ForEach(rows) { row in
                view(row, replies, plan)
                    .transition(transition)
            }
        }
        .frame(width: width)
        .padding(.bottom, rows.isEmpty ? 0 : gap)
        .animation(
            store.isInstant
                ? nil
                : level.once(CanvasReplyMotion.shape(mode), reduced: CanvasReplyMotion.reduced),
            value: rows.map(\.id)
        )
        .chatStyled()
        .background {
            if !rows.isEmpty, blurs { CanvasBoardMotionWatch(board: board, motion: motion) }
        }
        .onChange(of: replies.showsAll && !plan.folds) { _, isEmpty in
            if isEmpty { store.perform(.showAll(false)) }
        }
        .onChange(of: mode, initial: true) { _, mode in
            if !isSample { store.setMode(mode) }
        }
        .onChange(of: windowIsKey, initial: true) { _, isKey in
            if !isSample { store.setWindowIsKey(isKey) }
        }
        .onAppear { if !isSample { store.start() } }
        .onDisappear { if !isSample { store.stop() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Replies")
    }

    private var level: RafuMotionLevel { motionLevel.limited(reduceMotion: reduceMotion) }

    /// Nothing looks at the movement of the board while each surface is solid.
    private var blurs: Bool {
        CanvasReplyGlass.resolve(
            .init(
                hasAppleGlass: CanvasReplySurface.hasAppleGlass,
                reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased,
                mode: mode), standard: standard) != .solid
    }

    private var transition: AnyTransition {
        guard level == .full else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)),
            removal: .opacity.combined(with: .scale(scale: 0.985)))
    }

    @ViewBuilder
    private func view(
        _ row: Row, _ replies: CanvasReplyBoard, _ plan: CanvasReplyLayout.Arrangement
    ) -> some View {
        switch row.content {
        case .folded(let title):
            CanvasReplyFolded(
                title: title, isQuiet: plan.foldedCount == 0, isOpen: replies.showsAll,
                rows: replies.showsAll ? folded(replies, plan) : [], agents: store.agents,
                limit: plan.listLimit, mode: mode, motion: motion, store: store)
        case .pair(let pair):
            CanvasReplyPairObject(
                pair: pair, agents: store.agents, isOpen: replies.pairs.open == pair.id,
                limit: CanvasReplyLayout.bodyLimit(boardHeight: size.height), mode: mode,
                motion: motion, store: store)
        case .digest(let digest):
            CanvasReplyDigestObject(
                digest: digest, agents: store.agents,
                limit: CanvasReplyLayout.bodyLimit(boardHeight: size.height), mode: mode,
                motion: motion, store: store)
        case .group(let group):
            let agent = store.agents[group.card]
            switch group.kind {
            case .reply:
                CanvasReplyObject(
                    group: group, agent: agent, isOpen: replies.open == group.id,
                    time: replies.readingTime.flatMap { $0.group == group.id ? $0 : nil },
                    limit: CanvasReplyLayout.bodyLimit(boardHeight: size.height), mode: mode,
                    motion: motion, store: store)
            case .question:
                CanvasReplyQuestion(
                    group: group, agent: agent, keys: replies.groups.compactMap(\.request?.key),
                    width: width, mode: mode, motion: motion, store: store)
            case .problem:
                CanvasReplyProblemObject(
                    group: group, agent: agent, mode: mode, motion: motion, store: store)
            case .pair: EmptyView()
            }
        }
    }

    private var width: CGFloat {
        CanvasReplyLayout.width(boardWidth: size.width, showsField: showsField, scale: scale)
    }

    /// The newest first.
    private func folded(_ replies: CanvasReplyBoard, _ plan: CanvasReplyLayout.Arrangement)
        -> [CanvasReplyDigest.Row]
    {
        let pairs = replies.pairs.all.reversed().compactMap { pair -> CanvasReplyDigest.Row? in
            guard !plan.pairs.contains(pair.id), let last = pair.messages.last else { return nil }
            return .init(
                id: pair.id, count: pair.count, line: last.line, time: last.time, ends: last.ends)
        }
        return pairs
            + replies.groups.reversed().compactMap { group in
                guard group.kind == .reply, !plan.shown.contains(group.id),
                    let last = group.items.last
                else { return nil }
                return .init(
                    id: group.id, count: group.items.count, line: last.line, time: last.time)
            }
    }
}

// MARK: - Lists of agents

/// The oldest slips in one slip. A click shows them in a list in the same place,
/// and Escape folds them again.
private struct CanvasReplyFolded: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    /// Only messages between agents are folded.
    let isQuiet: Bool
    let isOpen: Bool
    let rows: [CanvasReplyDigest.Row]
    let agents: [CanvasCardID: CanvasReplyAgent]
    let limit: CGFloat
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: nil, edge: isQuiet ? .pair : .agent, mode: mode)
        let radius = CanvasReplyLayout.radius(mode, isOpen: isOpen)
        VStack(spacing: 0) {
            Button {
                store.perform(.showAll(!isOpen))
            } label: {
                HStack(spacing: 5) {
                    Text(title).font(.rafu(11))
                    Image(systemName: isOpen ? "chevron.down" : "chevron.up")
                        .font(.rafu(8, weight: .bold))
                }
                .foregroundStyle(tint.smallText.color)
                .frame(maxWidth: .infinity)
                .rafuFrame(
                    minHeight: isQuiet
                        ? CanvasReplyLayout.pairRowHeight : CanvasReplyLayout.rowHeight
                )
                .contentShape(.rect)
            }
            .buttonStyle(CanvasReplyRowStyle(radius: radius))
            .help(isOpen ? "Fold them again (Esc)" : "Show them")
            .accessibilityLabel(title)
            .accessibilityHint(isOpen ? "Folds the list" : "Shows a list")
            if isOpen {
                CanvasReplyRows(rows: rows, agents: agents, limit: limit, mode: mode, store: store)
            }
        }
        .background {
            CanvasReplySurface(
                tint: tint, edge: isQuiet ? .pair : .agent, mode: mode, radius: radius,
                motion: motion)
        }
        .contentShape(.rect(cornerRadius: radius))
        .accessibilityElement(children: .contain)
    }
}

/// What came while the user was away: one object, and a row for each agent.
private struct CanvasReplyDigestObject: View {
    @Environment(\.rafuTheme) private var theme
    let digest: CanvasReplyDigest
    let agents: [CanvasCardID: CanvasReplyAgent]
    let limit: CGFloat
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: nil, mode: mode)
        let radius = CanvasReplyLayout.radius(mode, isOpen: true)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "tray").font(.rafu(12)).foregroundStyle(tint.smallText.color)
                Text("\(digest.count) replies").font(.rafu(12, weight: .semibold))
                    .foregroundStyle(tint.text.color)
                Spacer(minLength: 0)
                Text("while you were away").font(.rafu(11))
                    .foregroundStyle(tint.smallText.color)
                    .lineLimit(1)
                RafuIconButton(
                    "Mark all as read", icon: "checkmark", tooltip: "Mark all as read",
                    shortcut: "Esc", size: 22, iconSize: 11
                ) { store.perform(.markAllRead) }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .rafuFrame(minHeight: CanvasReplyLayout.rowHeight)
            CanvasReplyRows(
                rows: digest.rows, agents: agents, limit: limit, mode: mode, store: store)
        }
        .background { CanvasReplySurface(tint: tint, mode: mode, radius: radius, motion: motion) }
        .contentShape(.rect(cornerRadius: radius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(digest.count) replies while you were away")
    }
}

/// One row for each agent. A click opens the sheet of that agent.
private struct CanvasReplyRows: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(CanvasReplyLayout.listRowHeight) private var rowHeight
    let rows: [CanvasReplyDigest.Row]
    let agents: [CanvasCardID: CanvasReplyAgent]
    let limit: CGFloat
    let mode: CanvasReplyMode
    let store: CanvasReplyStore

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    let agent = agents[row.ends?.from ?? row.id.card]
                    let name = row.ends?.title(agents) ?? agent?.shownName ?? "Agent"
                    let noun = row.ends == nil ? "replies" : "messages"
                    let tint = CanvasReplyTint.of(theme, agent: agent?.cli, mode: mode)
                    Button {
                        store.perform(.open(row.id))
                    } label: {
                        HStack(spacing: 7) {
                            if let agent {
                                AgentIconView(cli: agent.cli, size: 14, tint: tint.agent.color)
                            }
                            if let ends = row.ends {
                                Image(systemName: "arrow.right")
                                    .font(.rafu(9, weight: .semibold))
                                    .foregroundStyle(tint.smallText.color)
                                if let cli = agents[ends.to]?.cli {
                                    AgentIconView(
                                        cli: cli, size: 14,
                                        tint: CanvasReplyTint.of(theme, agent: cli, mode: mode)
                                            .agent.color)
                                }
                            }
                            Text(name).font(
                                .rafu(12, weight: row.ends == nil ? .semibold : .medium)
                            )
                            .foregroundStyle(tint.text.color)
                            .lineLimit(1)
                            .layoutPriority(1)
                            if row.count > 1 {
                                CanvasReplyCount(count: row.count, color: tint.agent.color)
                            }
                            Text(row.line).font(.rafu(12))
                                .foregroundStyle(tint.smallText.color)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.time).font(.rafu(11)).monospacedDigit()
                                .foregroundStyle(tint.smallText.color)
                                .fixedSize()
                        }
                        .padding(.horizontal, 6)
                        .frame(minHeight: rowHeight)
                        .contentShape(.rect)
                    }
                    .buttonStyle(CanvasReplyRowStyle(radius: 7, showsHover: true))
                    .accessibilityLabel(
                        row.count > 1
                            ? "\(name), \(row.count) \(noun)" : name
                    )
                    .accessibilityValue("\(row.line), \(row.time)")
                    .accessibilityHint(row.ends == nil ? "Shows the reply" : "Shows the messages")
                }
            }
            .padding(EdgeInsets(top: 2, leading: 12, bottom: 10, trailing: 12))
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat(rows.count) * rowHeight + 12, limit))
    }
}

// MARK: - The way back

/// The button in the message field that shows the last reply, with the count of
/// the replies that the user did not see.
struct CanvasReplyTray: View {
    let store: CanvasReplyStore

    var body: some View {
        let count = store.replies.unseenCount
        RafuIconButton(
            "Replies", icon: "tray",
            tooltip: count == 0
                ? "Show the last reply"
                : "\(count) \(count == 1 ? "reply" : "replies") not seen. Show",
            shortcut: "⌃⌘U", size: 26, iconSize: 13
        ) { store.perform(.recall) }
        .overlay(alignment: .topTrailing) { CanvasReplyCountBadge(store: store) }
        .accessibilityValue(count == 0 ? "" : "\(count) not seen")
    }
}

/// The count on the tray, and on the small button of a hidden field.
struct CanvasReplyCountBadge: View {
    @Environment(\.rafuTheme) private var theme
    let store: CanvasReplyStore

    var body: some View {
        let count = store.replies.unseenCount
        if count > 0 {
            Text("\(count)").font(.rafu(9, weight: .bold)).monospacedDigit()
                .foregroundStyle(theme.palette.onAccent)
                .padding(.horizontal, 3)
                .rafuFrame(minWidth: 13)
                .rafuFrame(height: 13)
                .background(Capsule().fill(theme.palette.accent))
                .fixedSize()
                .offset(x: 3, y: -3)
                .allowsHitTesting(false)
                .accessibilityLabel("\(count) \(count == 1 ? "reply" : "replies") not seen")
        }
    }
}

/// Ensemble ▸ Replies: each action on a reply, for the keyboard. There is no item
/// for the answer to a question.
struct CanvasReplyMenu: View {
    let board: CanvasBoardState

    private var isAvailable: Bool {
        CanvasCardAppearance(AppearanceSettings.shared).replyMode(
            wasHidden: CanvasMessageFieldStates.shared.state(for: board).wasHidden) != nil
    }

    private var store: CanvasReplyStore? { CanvasReplyStores.shared.existing(for: board) }

    var body: some View {
        Menu("Replies") {
            Button("Show Last Reply") { store?.perform(.recall) }
                .keyboardShortcut(CanvasNavigationShortcuts.showLastReply)
            Button("Next Reply") { store?.perform(.next) }
                .keyboardShortcut(CanvasNavigationShortcuts.nextReply)
            Button("Previous Reply") { store?.perform(.previous) }
                .keyboardShortcut(CanvasNavigationShortcuts.previousReply)
            Divider()
            Button("Reply to This Agent") { store?.performFront { .reply($0) } }
                .keyboardShortcut(CanvasNavigationShortcuts.answerReply)
            Button("Show the Card") { store?.performFront { .showCard($0) } }
                .keyboardShortcut(CanvasNavigationShortcuts.showCardOfReply)
            Button("Open in Chat") { store?.performFront { .openChat($0) } }
                .keyboardShortcut(CanvasNavigationShortcuts.openReplyInChat)
            Button("Keep on the Board") { store?.performFront { .pin($0) } }
                .keyboardShortcut(CanvasNavigationShortcuts.keepReply)
        }
        .disabled(!isAvailable)
    }
}
