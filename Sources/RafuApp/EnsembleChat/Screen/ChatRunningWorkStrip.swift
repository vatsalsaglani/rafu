import RafuCore
import SwiftUI

/// What the open agent runs, directly above the message field: a row for each
/// item, or one thin line. The view is there only while an item shows.
struct ChatRunningWorkStrip: View {
    let work: ChatRunningWork
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    let isOneLine: Bool

    var body: some View {
        if isOneLine {
            ChatRunningWorkLine(work: work, agent: agent, model: model)
        } else {
            ChatRunningWorkCard(work: work, agent: agent, model: model)
        }
    }
}

extension View {
    /// Gives the list of `card` the new events, and lets an item go at its time.
    /// - Parameter events: Nil while the conversation is not there: the list then
    ///   keeps what it knows.
    func chatRunningWork(
        events: [ChatEvent]?, card: CanvasCardID, model: ChatScreenModel
    ) -> some View {
        modifier(ChatRunningWorkUpdates(events: events, card: card, model: model))
    }
}

private struct ChatRunningWorkUpdates: ViewModifier {
    private struct Input: Equatable {
        let card: CanvasCardID
        let events: [ChatEvent]?
    }

    let events: [ChatEvent]?
    let card: CanvasCardID
    let model: ChatScreenModel

    func body(content: Content) -> some View {
        content
            .onChange(of: Input(card: card, events: events), initial: true) { _, input in
                guard let events = input.events else { return }
                model.updateRunningWork(events, of: input.card, now: Date())
            }
            .onChange(of: model.openRows) { model.noteOpenRows(of: card, now: Date()) }
            .task(id: model.runningWork[card]?.nextLeave) {
                guard let leave = model.runningWork[card]?.nextLeave else { return }
                try? await Task.sleep(for: .seconds(max(leave.timeIntervalSinceNow, 0) + 0.02))
                guard !Task.isCancelled, let events else { return }
                model.updateRunningWork(events, of: card, now: Date())
            }
    }
}

/// The rows, and a line above them when there is more than one.
private struct ChatRunningWorkCard: View {
    let work: ChatRunningWork
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    private var isListHidden: Bool { model.isWorkListHidden && work.items.count > 1 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if work.items.count > 1 { head }
            if !isListHidden {
                ChatRunningWorkRows(
                    work: work, items: work.shown, agent: agent, model: model)
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(theme.palette.elevatedBackground)
                .overlay { if !style.isFlat { shape.fill(light) } }
                .shadow(
                    color: .black.opacity(style.isFlat ? 0 : theme.isDark ? 0.15 : 0.05),
                    radius: 6, y: 4)
        }
        .overlay {
            shape.strokeBorder(theme.palette.borderSubtle, lineWidth: style.lineWidth)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(work.spoken)
    }

    private var light: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: theme.palette.textPrimary.opacity(0.05), location: 0),
                .init(color: .clear, location: 0.7),
            ], startPoint: .top, endPoint: .bottom)
    }

    private var head: some View {
        let title = isListHidden ? "Show the list" : "Show one line only"
        return HStack(spacing: 6) {
            Text(work.summary)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .monospacedDigit()
                .fixedSize()
            if isListHidden { Text(work.kinds).lineLimit(1) }
            Spacer(minLength: 0)
            Button(title, systemImage: isListHidden ? "chevron.right" : "chevron.down") {
                model.isWorkListHidden.toggle()
            }
            .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 9))
            .help(title)
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
    }
}

/// The rows as one stop for the keyboard. Up and Down mark a row, Return shows
/// it in the conversation, and Escape goes back to the message field.
private struct ChatRunningWorkRows: View {
    let work: ChatRunningWork
    let items: ArraySlice<ChatRunningWork.Item>
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    /// Takes the keyboard when it shows.
    var takesFocus = false
    var chosen: () -> Void = {}
    var leave: (() -> Void)?

    @FocusState private var isFocused: Bool
    @State private var marked: ChatEvent.ID?
    @Environment(\.rafuTheme) private var theme

    private var markedItem: ChatRunningWork.Item? {
        items.first { $0.id == marked } ?? items.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                ChatRunningWorkRow(
                    item: item,
                    lastStep: model.conversations[agent.id]?.subagentActivity(item.key)?.lastStep,
                    isMarked: isFocused && item.id == markedItem?.id
                ) { show(item) }
                .transition(.opacity)
            }
            if work.items.count > items.count {
                Text("and \(work.items.count - items.count) more in the conversation")
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(EdgeInsets(top: 2, leading: 8, bottom: 3, trailing: 8))
            }
        }
        .chatMotion(ChatRunningWorkMotion.rise, on: items.map(\.id))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.return) {
            guard let markedItem else { return .ignored }
            show(markedItem)
            return .handled
        }
        .onKeyPress(.escape) {
            back()
            return .handled
        }
        .onChange(of: model.workFocusRequest, initial: true) {
            guard model.answerWorkFocusRequest() else { return }
            marked = nil
            isFocused = true
        }
        .onAppear { if takesFocus { isFocused = true } }
        // The last row left while it had the keyboard.
        .onDisappear { if isFocused, !takesFocus { back() } }
    }

    private func show(_ item: ChatRunningWork.Item) {
        model.show(item, on: agent.id, now: Date())
        chosen()
    }

    private func back() {
        if let leave { leave() } else { model.focusRequest += 1 }
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard let index = items.firstIndex(where: { $0.id == markedItem?.id }) else {
            return .ignored
        }
        let next = index + offset
        if items.indices.contains(next) {
            marked = items[next].id
        } else if offset > 0 {
            back()
        }
        return .handled
    }
}

enum ChatRunningWorkMotion {
    static let rise = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.26)
}

private struct ChatRunningWorkRow: View {
    let item: ChatRunningWork.Item
    let lastStep: ChatStep?
    let isMarked: Bool
    let show: () -> Void

    var body: some View {
        if item.state == .working, let start = item.start {
            // Only the time moves by itself, and only while the strip shows.
            TimelineView(.periodic(from: start, by: 1)) { context in
                button(seconds: max(0, context.date.timeIntervalSince(start)))
            }
        } else {
            button(seconds: nil)
        }
    }

    private func button(seconds: Double?) -> some View {
        Button(action: show) {
            ChatRunningWorkLabel(item: item, lastStep: lastStep, seconds: seconds)
        }
        .buttonStyle(ChatRunningWorkButtonStyle(isMarked: isMarked))
        .help("Show it in the conversation")
        .accessibilityLabel(
            ChatSubagentText.spoken(item.subagent, seconds: seconds, lastStep: lastStep)
        )
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}

private struct ChatRunningWorkLabel: View {
    let item: ChatRunningWork.Item
    let lastStep: ChatStep?
    let seconds: Double?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        let detail = item.detail(lastStep: lastStep)
        HStack(spacing: 7) {
            ChatRunningWorkMark(state: item.state, beat: detail)
            Image(systemName: "person.2")
                .font(.rafu(10))
                .foregroundStyle(style.subagentDot)
                .rafuFrame(width: 14)
            Text(item.title)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            ZStack(alignment: .leading) {
                Text(detail)
                    .font(.rafu(11.5, design: .monospaced))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .id(detail)
                    // A new step comes in, and the old one goes at once.
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 5)), removal: .identity))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
            .chatMotion(.easeOut(duration: 0.22), on: detail)
            Text(item.figure(seconds: seconds))
                .font(.rafu(11.5, weight: item.state == .working ? .regular : .semibold))
                .foregroundStyle(figureColor)
                .monospacedDigit()
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(.rafu(8.5, weight: .semibold))
                .foregroundStyle(theme.palette.textMuted)
        }
        .font(.rafu(12.5))
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .rafuFrame(height: 26)
        .contentShape(.rect)
    }

    private var figureColor: Color {
        switch item.state {
        case .working, .stopped: theme.palette.textSecondary
        case .done: style.goodText
        case .failed: style.badText
        }
    }
}

/// The state. The dotted ring beats one time for a new step.
private struct ChatRunningWorkMark: View {
    let state: ChatSubagent.State
    let beat: String
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    var body: some View {
        let isOn = ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
        Image(systemName: state.symbol)
            .font(.rafu(12.5, weight: .medium))
            .foregroundStyle(state.mark(in: style))
            .rafuFrame(width: 14)
            .keyframeAnimator(initialValue: 1.0, trigger: isOn ? beat : "") { mark, scale in
                mark.scaleEffect(scale)
            } keyframes: { _ in
                CubicKeyframe(1.22, duration: 0.2)
                CubicKeyframe(1, duration: 0.4)
            }
            .accessibilityHidden(true)
    }
}

private struct ChatRunningWorkButtonStyle: ButtonStyle {
    let isMarked: Bool

    func makeBody(configuration: Configuration) -> some View {
        Surface(isMarked: isMarked, isPressed: configuration.isPressed) { configuration.label }
    }

    private struct Surface<Label: View>: View {
        let isMarked: Bool
        let isPressed: Bool
        @ViewBuilder let label: Label
        @State private var isHovered = false
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            label
                .background(
                    shape.fill(theme.palette.hover)
                        .opacity(isMarked || isHovered || isPressed ? 1 : 0)
                )
                .overlay {
                    if isMarked {
                        shape.strokeBorder(theme.palette.focusRing, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: One line

/// A part of a thin line for each item, and the number. A press opens the list.
private struct ChatRunningWorkLine: View {
    let work: ChatRunningWork
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    @State private var isListShown = false
    @State private var isHovered = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        Button {
            isListShown = true
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(work.items) { item in
                        Capsule().fill(item.state.mark(in: style))
                            .rafuFrame(height: 3)
                    }
                }
                .frame(maxWidth: .infinity)
                Group {
                    if let start = work.oldestStart {
                        TimelineView(.periodic(from: start, by: 1)) { context in
                            let seconds = max(0, context.date.timeIntervalSince(start))
                            Text("\(work.summary) · \(ChatSubagentText.time(seconds))")
                        }
                    } else {
                        Text(work.summary)
                    }
                }
                .monospacedDigit()
                .fixedSize()
            }
            .font(.rafu(11))
            .foregroundStyle(isHovered ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 4)
            .rafuFrame(height: 16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(work.kinds). Press to see the list.")
        .accessibilityLabel(work.spoken)
        .accessibilityHint("Shows the list")
        .onChange(of: model.workFocusRequest, initial: true) {
            if model.answerWorkFocusRequest() { isListShown = true }
        }
        .popover(isPresented: $isListShown, arrowEdge: .top) {
            ChatRunningWorkRows(
                work: work, items: work.items[...], agent: agent, model: model,
                takesFocus: true, chosen: { isListShown = false },
                leave: {
                    isListShown = false
                    model.focusRequest += 1
                }
            )
            .padding(6)
            .rafuFrame(width: 460)
            .presentationBackground(theme.palette.elevatedBackground)
        }
    }
}

extension ChatSubagent.State {
    fileprivate func mark(in style: ChatStyle) -> Color {
        switch self {
        case .working: style.statusMark(.working)
        case .done: style.statusMark(.done)
        case .failed: style.mark(.error)
        case .stopped: style.mark(.muted)
        }
    }
}
