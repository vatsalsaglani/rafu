import RafuCore
import SwiftUI

/// The Ask column: the stored questions and answers (or the empty state
/// with suggestions), the question that waits, the streamed answer, and
/// the composer. Answer text is model data: it shows through
/// `MeetingAnswerMarkdown`, and only a verified citation is a link.
struct MeetingAskColumn: View {
    @Bindable var model: MeetingDetailModel
    /// True while a question run of this meeting goes on in another view.
    let isRunningElsewhere: Bool
    let onCite: (MeetingTurnID) -> Void

    private var isEmpty: Bool {
        model.conversation.isEmpty && model.pendingQuestion == nil
            && model.askState == .idle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isEmpty {
                MeetingAskEmptyState(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MeetingAskThread(model: model, onCite: onCite)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            MeetingAskComposer(model: model, isRunningElsewhere: isRunningElsewhere)
                .padding(RafuMetrics.space3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $model.pendingConsent) { action in
            RafuConfirmPopup(
                symbol: "paperplane",
                title: MeetingDetailPresentation.consentTitle(cli: action.cli),
                message: MeetingDetailPresentation.consentText(cli: action.cli),
                actions: [.init("Send") { model.confirmConsent() }]
            ) {
                model.declineConsent()
            }
        }
    }
}

/// The empty Ask column: a symbol, "Ask about this meeting", one line
/// about the answers, and three starter questions as rows.
struct MeetingAskEmptyState: View {
    let model: MeetingDetailModel

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(spacing: RafuMetrics.space3) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.rafu(22))
                .foregroundStyle(theme.palette.textMuted)
                .accessibilityHidden(true)
            VStack(spacing: RafuMetrics.space1) {
                Text("Ask about this meeting")
                    .font(.rafu(14, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Each answer points to the lines it comes from.")
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.canAsk {
                VStack(spacing: RafuMetrics.space2) {
                    ForEach(MeetingDetailPresentation.questionSuggestions) { suggestion in
                        MeetingAskStarterRow(suggestion: suggestion) {
                            model.requestAsk(suggestion.question)
                        }
                    }
                }
                .rafuFrame(maxWidth: 300)
                .padding(.top, RafuMetrics.space1)
            }
        }
        .padding(RafuMetrics.space5)
    }
}

/// One starter question: the title and an arrow. It sends the question.
private struct MeetingAskStarterRow: View {
    let suggestion: MeetingQuestionSuggestion
    let action: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: RafuMetrics.space2) {
                Text(suggestion.title)
                    .font(.rafu(12, weight: .medium))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: RafuMetrics.space2)
                Image(systemName: "arrow.up.right")
                    .font(.rafu(10, weight: .semibold))
                    .foregroundStyle(
                        isHovering ? theme.palette.accent : theme.palette.textMuted
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RafuMetrics.space3)
            .padding(.vertical, RafuMetrics.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                    .fill(isHovering ? theme.palette.hover : theme.palette.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                    .strokeBorder(
                        contrast == .increased
                            ? theme.palette.borderStrong : theme.palette.borderSubtle,
                        lineWidth: RafuMetrics.hairline)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(suggestion.question)
        .accessibilityHint("Sends this question")
    }
}

/// The thread: each stored line, the divider after the lines for an older
/// text, the question that waits, the answer that streams, and the error
/// or busy row. It follows the newest line unless the user scrolled up.
struct MeetingAskThread: View {
    let model: MeetingDetailModel
    let onCite: (MeetingTurnID) -> Void

    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var followsNewest = true

    private static let bottomID = "meeting-ask-bottom"

    private struct FollowKey: Equatable {
        var count: Int
        var pending: Bool
        var streamed: Int
        var state: MeetingAskState
    }

    var body: some View {
        let staleAfter = MeetingDetailPresentation.staleDividerAfter(
            model.conversation, currentRevision: model.textRevision)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RafuMetrics.space4) {
                    ForEach(model.conversation) { entry in
                        MeetingConversationEntryView(
                            entry: entry, model: model,
                            isStale: MeetingDetailPresentation.isStale(
                                entry, currentRevision: model.textRevision),
                            onCite: onCite)
                        if entry.id == staleAfter {
                            MeetingStaleDivider()
                        }
                    }
                    MeetingPendingRun(model: model)
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(RafuMetrics.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - 24
            } action: { _, atBottom in
                followsNewest = atBottom
            }
            .onChange(
                of: FollowKey(
                    count: model.conversation.count, pending: model.pendingQuestion != nil,
                    streamed: model.streamingText.count, state: model.askState)
            ) {
                guard followsNewest else { return }
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        }
    }
}

/// One stored question (a bubble) or answer (Markdown with chips).
private struct MeetingConversationEntryView: View {
    let entry: MeetingConversationEntry
    let model: MeetingDetailModel
    let isStale: Bool
    let onCite: (MeetingTurnID) -> Void

    var body: some View {
        switch entry.role {
        case .question:
            MeetingQuestionBubble(text: entry.text)
        case .answer:
            let verified = Set(entry.citations.map(\.turn))
            MeetingAnswerView(
                meta: MeetingDetailPresentation.agentMeta(cli: entry.cli, date: entry.date),
                markdown: MeetingDetailPresentation.answerMarkdown(
                    entry.text, verified: verified, refs: model.turnRefs, names: model.names),
                chips: MeetingDetailPresentation.citationChips(
                    in: entry.text, verified: verified, refs: model.turnRefs, names: model.names
                ),
                chipsActive: !isStale,
                model: model,
                onCite: onCite)
        }
    }
}

/// The question that was sent, the answering row or the streamed text,
/// and the error or busy row.
private struct MeetingPendingRun: View {
    let model: MeetingDetailModel

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let pending = model.pendingQuestion {
            MeetingQuestionBubble(text: pending.text)
            if model.askState.isRunning {
                if model.streamingText.isEmpty {
                    HStack(spacing: RafuMetrics.space2) {
                        MeetingAgentMark()
                        Text(MeetingDetailPresentation.runningText(cli: pending.cli))
                            .font(.rafu(12))
                            .foregroundStyle(theme.palette.textSecondary)
                        MeetingWorkingDots()
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    MeetingAnswerView(
                        meta: pending.cli.displayName,
                        markdown: MeetingDetailPresentation.streamingMarkdown(
                            model.streamingText),
                        chips: [], chipsActive: false, model: model, onCite: { _ in })
                }
            }
        }
        switch model.askState {
        case .failed(let message):
            MeetingAskErrorRow(message: message) { model.retryFailedQuestion() }
        case .busy:
            Label(MeetingAgentError.busy.message, systemImage: "hourglass")
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
        case .idle, .running:
            EmptyView()
        }
    }
}

/// A question: right, on the soft accent, at most 80 percent wide.
struct MeetingQuestionBubble: View {
    let text: String

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(text)
            .font(.rafu(13))
            .foregroundStyle(theme.palette.textPrimary)
            .textSelection(.enabled)
            .padding(.horizontal, RafuMetrics.space3)
            .padding(.vertical, RafuMetrics.space2)
            .background(
                theme.palette.accentSoft,
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 4,
                    topTrailingRadius: 12, style: .continuous)
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .containerRelativeFrame(.horizontal, alignment: .trailing) { length, _ in
                length * 0.8
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You: \(text)")
    }
}

/// The small round mark of the agent beside an answer.
struct MeetingAgentMark: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Image(systemName: "sparkles")
            .font(.rafu(9, weight: .semibold))
            .foregroundStyle(theme.palette.textSecondary)
            .rafuFrame(width: 18, height: 18)
            .background(Circle().fill(theme.palette.chipBackground))
            .accessibilityHidden(true)
    }
}

/// An answer: left, with no bubble; the agent's mark, name and time, the
/// Markdown, and the citation chips.
struct MeetingAnswerView: View {
    let meta: String
    let markdown: String
    let chips: [MeetingCitationChip]
    let chipsActive: Bool
    let model: MeetingDetailModel
    let onCite: (MeetingTurnID) -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                MeetingAgentMark()
                Text(meta)
                    .font(.rafu(11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
            }
            MeetingAnswerMarkdown(markdown: markdown, onCite: onCite)
            if !chips.isEmpty {
                MeetingCitationChips(
                    chips: chips, isActive: chipsActive, model: model, onCite: onCite)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The citation chips: a dot in the speaker's colour, the time and the
/// name, "02:13 Shilpa". A chip loads the page, scrolls the transcript and
/// marks the line. Its help tag is the first words of the line when the
/// line is loaded. Chips of an answer for an older text are inactive.
struct MeetingCitationChips: View {
    let chips: [MeetingCitationChip]
    let isActive: Bool
    let model: MeetingDetailModel
    let onCite: (MeetingTurnID) -> Void

    var body: some View {
        MeetingFlowLayout(spacing: RafuMetrics.space1) {
            ForEach(chips) { chip in
                MeetingCitationChipButton(
                    chip: chip, tone: model.badge(for: chip.speaker).tone, isActive: isActive,
                    quote: isActive ? model.citationQuote(of: chip.turn) : nil
                ) {
                    onCite(chip.turn)
                }
            }
        }
    }
}

/// One citation chip.
private struct MeetingCitationChipButton: View {
    let chip: MeetingCitationChip
    let tone: MeetingSpeakerTone
    let isActive: Bool
    let quote: String?
    let action: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                MeetingSpeakerDot(tone: tone)
                Text(chip.clock)
                    .monospacedDigit()
                    .foregroundStyle(theme.palette.textPrimary)
                Text(chip.name)
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
            }
            .font(.rafu(11, weight: .medium))
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(
                    isHovering && isActive ? theme.palette.hover : theme.palette.chipBackground)
            )
            .overlay(
                // The circular style: a stroked capsule of the default
                // (continuous) style draws a small mark at each end.
                Capsule(style: .circular).strokeBorder(
                    contrast == .increased
                        ? theme.palette.borderStrong : theme.palette.borderSubtle,
                    lineWidth: RafuMetrics.hairline)
            )
            .contentShape(Capsule())
            .opacity(isActive ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!isActive)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(chip.accessibilityLabel)
    }

    private var help: String {
        guard isActive else { return "This line is from an older text." }
        return quote ?? chip.accessibilityLabel
    }
}

/// "The text was made again. Earlier answers point to the old text."
private struct MeetingStaleDivider: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
            Text(MeetingDetailPresentation.staleDividerText)
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The error under a question, with "Try Again".
private struct MeetingAskErrorRow: View {
    let message: String
    let onRetry: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.palette.warning)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(theme.palette.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Try Again", action: onRetry)
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Put the question back in the field")
        }
        .font(.rafu(12))
        .accessibilityElement(children: .contain)
    }
}

/// The composer card: the question field (1 to 6 lines), the agent menu
/// and the round Send or Stop button. Return sends; Shift-Return makes a
/// new line; Escape stops a run.
struct MeetingAskComposer: View {
    @Bindable var model: MeetingDetailModel
    let isRunningElsewhere: Bool

    @Environment(\.rafuTheme) private var theme
    @FocusState private var fieldFocused: Bool

    private var isRunning: Bool { model.askState.isRunning || isRunningElsewhere }
    private var canSend: Bool {
        model.canAsk && !isRunning
            && !MeetingDetailPresentation.cleanedQuestion(model.draft).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if model.hasRunner, model.hasNoReadyAgent {
                Text(MeetingDetailPresentation.noAgentText)
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Ask about this meeting", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.rafu(13))
                .lineLimit(1...6)
                .focused($fieldFocused)
                .disabled(!model.canAsk)
                .onSubmit(send)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    model.draft += "\n"
                    return .handled
                }
                .onChange(of: model.draft) { _, newValue in
                    if newValue.count > MeetingDetailPresentation.maximumQuestionLength {
                        model.draft = String(
                            newValue.prefix(MeetingDetailPresentation.maximumQuestionLength))
                    }
                }
                .accessibilityLabel("Question")
            HStack(spacing: RafuMetrics.space2) {
                if model.hasRunner {
                    MeetingAgentMenu(model: model)
                }
                Spacer(minLength: 0)
                sendOrStop
            }
        }
        .padding(RafuMetrics.space2)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.fieldBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .strokeBorder(
                    fieldFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                    lineWidth: RafuMetrics.hairline)
        )
        .opacity(model.canAsk || isRunning ? 1 : 0.6)
        .onChange(of: model.askFocusRequest) { fieldFocused = true }
    }

    @ViewBuilder
    private var sendOrStop: some View {
        if isRunning {
            MeetingRoundButton(symbol: "stop.fill", isEnabled: true) { stop() }
                .keyboardShortcut(.cancelAction)
                .help("Stop the answer (Escape)")
                .accessibilityLabel("Stop")
        } else {
            MeetingRoundButton(symbol: "arrow.up", isEnabled: canSend) { send() }
                .disabled(!canSend)
                .help("Send the question to \(model.agent.displayName) (Return)")
                .accessibilityLabel("Send")
        }
    }

    private func send() {
        guard canSend else { return }
        model.requestAsk(model.draft)
    }

    private func stop() {
        if model.askState.isRunning {
            model.cancelAsk()
        } else {
            Task { await model.stopOtherRun() }
        }
    }
}

/// A 24 pt round button with one symbol.
private struct MeetingRoundButton: View {
    let symbol: String
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.rafu(11, weight: .bold))
                .foregroundStyle(isEnabled ? theme.palette.onAccent : theme.palette.textMuted)
                .rafuFrame(width: 24, height: 24)
                .background(
                    Circle().fill(isEnabled ? theme.palette.accent : theme.palette.chipBackground)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// The small agent menu, "Claude Code ▾": each agent that passed the
/// probe, and each other agent inactive with its reason.
struct MeetingAgentMenu: View {
    @Bindable var model: MeetingDetailModel

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Menu {
            ForEach(MeetingAgentCLI.allCases, id: \.self) { cli in
                let result = model.probeResults[cli]
                Button {
                    model.agent = cli
                } label: {
                    if cli == model.agent {
                        Label(
                            MeetingDetailPresentation.agentMenuTitle(cli: cli, result: result),
                            systemImage: "checkmark")
                    } else {
                        Text(MeetingDetailPresentation.agentMenuTitle(cli: cli, result: result))
                    }
                }
                .disabled(result.map { !$0.isReady } ?? false)
            }
        } label: {
            HStack(spacing: 3) {
                Text(model.agent.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.rafu(8, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.rafu(11))
            .foregroundStyle(theme.palette.textSecondary)
            .rafuFrame(maxWidth: 130, alignment: .leading)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("The agent that answers. It uses your own login.")
        .accessibilityLabel("Agent: \(model.agent.displayName)")
    }
}
