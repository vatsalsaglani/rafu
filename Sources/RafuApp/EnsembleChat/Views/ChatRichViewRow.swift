import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// A rich view in a reply: `reply_view` made it, and a `rafu` block of the reply
/// names it.
///
/// Drawing has no effect: it starts no process, uses no network, and reads only
/// the saved copy. The state actions of a view change its own memory. All that
/// leaves the view goes through a closure of this row after a press.
///
/// `draft` puts `ChatRichDraft.text` in the message field and never sends it; a
/// `.failure` has the words for the notice. With no closure the button of a form
/// is off. `isAnswered` comes from the conversation (`ChatReplyTurn`).
struct ChatRichViewRow: View {
    /// What the conversation says about the reply.
    struct Turn: Equatable {
        /// A message of the user came after the reply.
        var isEarlier = false
        /// The agent works now, so it can change an open view.
        var isWorking = false
        /// The time of the reply.
        var date: Date?
    }

    let reference: ChatRichReference
    /// The title in the reply, for a view that is not there.
    let title: String?
    /// The block as the agent wrote it.
    let source: String
    let look: ChatViewLook
    let agentName: String
    let program: ConductorCLIID?
    let row: ChatRow.ID
    /// The place of the block in the reply.
    let part: Int
    let board: CanvasBoardState
    var turn = Turn()
    var isNew = false
    var showsSpec = false
    var openLink: ((URL) -> Void)?
    var openFile: ((String) -> Void)?
    var draft: ((ChatRichDraft) -> Void)?
    var isAnswered = false
    /// Shows a problem to the user.
    var notify: ((String) -> Void)?
    var views = ChatRichViews.shared
    var models = ChatRichViewModels.shared
    var now = Date()

    var body: some View {
        let live = views.source(for: reference)
        Group {
            switch live.content {
            case .view(let view):
                ChatRichViewFrame(
                    row: self, view: view,
                    model: models.model(
                        for: .init(reference: reference, row: row, part: part), view: view,
                        on: board))
            case .earlierRafu(let envelope):
                ChatRichNotice(
                    title: envelope.title,
                    text:
                        "This view is from an earlier Rafu, so Rafu cannot draw it. The text of the reply is complete.",
                    name: "A view from an earlier Rafu", spec: envelope.spec, delete: delete)
            case .deleted:
                ChatRichNotice(
                    title: title ?? "View",
                    text: "You deleted this view. The text of the reply is complete.",
                    name: "A view that you deleted")
            case .missing:
                if let date = turn.date, now.timeIntervalSince(date) > views.store.policy.maximumAge
                {
                    ChatRichNotice(
                        title: title ?? "View",
                        text:
                            "Rafu no longer has this view. The agent made it on \(date.formatted(date: .abbreviated, time: .omitted)), and Rafu keeps the copy of a view for 90 days. The text of the reply is complete.",
                        name: "A view that Rafu no longer has")
                } else if turn.isEarlier {
                    // The user can have deleted it, also before Rafu started. An old
                    // reply is not a fault that the agent can correct.
                    ChatRichNotice(
                        title: title ?? "View",
                        text:
                            "Rafu does not have this view. Rafu keeps the copy of a view for at most 90 days, and you can delete it before that. The text of the reply is complete.",
                        name: "A view that Rafu does not have")
                } else {
                    // Line 0 is the fence and line 1 the title.
                    ChatWrongBlockView(
                        source: source, reason: ChatViewStoreError.notFound.message, line: 2)
                }
            case nil:
                // The copy comes in a few milliseconds.
                Color.clear.frame(height: 60)
            }
        }
        .task(id: reference) { await views.load(live) }
    }

    /// Removes the copy of this view on this Mac.
    func delete() {
        Task(name: "Delete a rich view") {
            do throws(ChatViewStoreError) {
                try await views.remove(reference)
            } catch {
                notify?(error.message)
            }
        }
    }
}

/// The frame, the marks, and the view.
private struct ChatRichViewFrame: View {
    let row: ChatRichViewRow
    let view: ChatRichView
    let model: ChatRichViewModel

    @State private var isNarrow = Self.lastIsNarrow
    @State private var flash = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.rafuReduceMotion) private var reduceMotion

    /// The next view starts with the width of the last one, so that it does not
    /// change its height after its first draw.
    private static var lastIsNarrow = false

    var body: some View {
        let scale = ChatViewMetrics.scale(sizes)
        let hasForm = view.spec.hasForm
        let isLocked = hasForm && (row.turn.isEarlier || row.isAnswered)
        let _ = connect(isLocked: isLocked)
        let isLive = view.isOpen && row.turn.isWorking && !row.turn.isEarlier
        ChatViewContainer(
            heading: .init(
                title: view.envelope.title, icon: .view, kind: ChatViewKind.view.name),
            look: row.look, agentName: row.agentName, program: row.program,
            source: view.spec.sourceText,
            sourceTitle: "Show the spec that \(row.agentName) gave to Rafu",
            copy: { ChatViewBlockView.copyToClipboard(model.plainText) },
            reset: { model.reset() }, delete: row.delete,
            // A wide one ends where the text of the reply ends.
            maxWidth: view.spec.isWide ? .infinity : 520,
            isNew: row.isNew,
            showsSource: row.showsSpec
        ) {
            if isLive { ChatRichLiveMark(agentName: row.agentName) }
            let changes = view.envelope.revision - 1
            if changes > 0 {
                ChatViewChip(text: changes == 1 ? "1 change" : "\(changes.formatted()) changes")
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if hasForm, !isLocked { formLine(scale: scale) }
                JSONRenderView(model: model.render)
                    .id(model.resetCount)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let note = note(isLive: isLive, hasForm: hasForm) {
                    ChatRichNote(symbol: note.symbol, text: note.text)
                        .padding(.top, 6 * scale)
                }
            }
            .chatRichStyles()
            .jsonRenderTheme(
                ChatRichThemeCache.theme(
                    for: theme,
                    ink: .init(
                        theme: theme, look: row.look, program: row.program, isFlat: style.isFlat),
                    size: sizes.reading)
            )
            .environment(
                \.chatRich,
                ChatRichContext(
                    model: model, isLocked: isLocked, canDraft: row.draft != nil,
                    isNarrow: isNarrow)
            )
            .transformEnvironment(\.chatView) { $0.openFile = row.openFile }
            // A link of Markdown text obeys the rule of the view too.
            .environment(
                \.openURL,
                OpenURLAction { url in
                    MainActor.assumeIsolated { _ = model.host.openLink(url) }
                    return .handled
                }
            )
            .onGeometryChange(for: Bool.self) {
                $0.size.width <= 470 * scale
            } action: {
                isNarrow = $0
                Self.lastIsNarrow = $0
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.palette.info, lineWidth: 1.5)
                .opacity(flash ? 1 : 0)
                .allowsHitTesting(false)
        }
        .onChange(of: view) { old, new in
            model.show(new)
            guard new.envelope.revision > old.envelope.revision else { return }
            announce()
        }
        .onAppear { model.show(view) }
    }

    /// One time for each change. Reduce Motion shows only the new values.
    private func announce() {
        guard motionLevel.limited(reduceMotion: reduceMotion) == .full else { return }
        flash = true
        withAnimation(.easeOut(duration: 0.5)) { flash = false }
    }

    /// The host has the closures of the row that shows now. This changes no
    /// observed value.
    private func connect(isLocked: Bool) {
        model.host.actions = .init(
            openFile: row.openFile, openLink: row.openLink, draft: row.draft,
            title: view.envelope.title, reference: row.reference, takesAnswer: !isLocked)
    }

    private func formLine(scale: CGFloat) -> some View {
        HStack(spacing: 5 * scale) {
            if let program = row.program {
                ChatAgentMark(cli: program, size: 11 * scale)
            }
            Text(
                "\(row.agentName) asks. Your answer goes into the message field. Nothing is sent."
            )
            .chatViewText(11.5)
            .foregroundStyle(theme.palette.textSecondary)
        }
        .padding(.bottom, 10 * scale)
    }

    private func note(isLive: Bool, hasForm: Bool) -> (symbol: String, text: String)? {
        let time = Self.time(view.envelope.changedAt, now: row.now)
        if hasForm, row.isAnswered {
            return ("checkmark", "Your answer is in your message. This form is closed.")
        }
        if hasForm, row.turn.isEarlier {
            return ("clock", "An earlier form. Type your answer if it is still necessary.")
        }
        if row.turn.isEarlier {
            return ("lock", "As it was at \(time). It does not change now.")
        }
        return isLive ? ("clock", "Changed at \(time)") : nil
    }

    static func time(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct ChatRichNote: View {
    let symbol: String
    let text: String
    @Environment(\.chatView) private var view

    var body: some View {
        HStack(spacing: 5 * view.scale) {
            Image(systemName: symbol)
                .font(.chatView(10.5, weight: .medium))
                .frame(width: 12 * view.scale)
                .accessibilityHidden(true)
            Text(text).chatViewText(11.5)
        }
        .foregroundStyle(view.ink.secondary.color)
        .accessibilityElement(children: .combine)
    }
}

/// The agent can change the view. The dot blinks five times and then stays.
private struct ChatRichLiveMark: View {
    let agentName: String
    @State private var isDim = false
    @Environment(\.chatView) private var view
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    var body: some View {
        let ink = view.ink
        let shape = Capsule(style: .circular)
        HStack(spacing: 5 * view.scale) {
            Circle().fill(ink.info.color)
                .frame(width: 6 * view.scale, height: 6 * view.scale)
                .opacity(isDim ? 0.25 : 1)
            Text("Live")
                .font(.chatView(11, weight: .semibold))
                .foregroundStyle(ink.text.color)
        }
        .padding(.horizontal, 7 * view.scale)
        .frame(height: 17 * view.scale)
        .background(shape.fill(ink.chipFill(ink.info).color))
        .overlay(shape.strokeBorder(ink.chipBorder(ink.info).color, lineWidth: ink.borderWidth))
        .fixedSize()
        .help("\(agentName) can change this view")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live. \(agentName) can change this view")
        .task {
            guard motionAllowed else { return }
            for _ in 0..<5 {
                withAnimation(.easeInOut(duration: 0.6)) { isDim = true }
                try? await Task.sleep(for: .seconds(0.6))
                withAnimation(.easeInOut(duration: 0.6)) { isDim = false }
                try? await Task.sleep(for: .seconds(0.6))
                if Task.isCancelled { return }
            }
        }
    }
}

/// A quiet line in the place of a view that Rafu cannot draw.
struct ChatRichNotice: View {
    let title: String
    let text: String
    /// For VoiceOver.
    let name: String
    /// The saved spec, when Rafu has one.
    var spec: String?
    var delete: (() -> Void)?
    @State private var isSpecShown = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes

    var body: some View {
        let palette = theme.palette
        let scale = ChatViewMetrics.scale(sizes)
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 6 * scale) {
                ChatViewIconImage(icon: .gone, size: 13 * scale)
                    .foregroundStyle(palette.textSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .chatViewText(weight: .semibold)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if spec != nil {
                    Spacer(minLength: 0)
                    Button(isSpecShown ? "Hide the spec" : "Show the spec") { isSpecShown.toggle() }
                        .buttonStyle(.link)
                        .font(.chatView(11.5))
                }
                if let delete {
                    ChatViewMoreMenu { ChatViewDeleteItem(delete: delete) }
                }
            }
            Text(text)
                .chatViewText(12)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if isSpecShown, let spec { ChatViewSourceBox(source: spec) }
        }
        .textSelection(.enabled)
        .padding(.vertical, 8 * scale)
        .padding(.horizontal, 11 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.borderStrong, style: .init(lineWidth: 1, dash: [3, 3]))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: 620 * scale, alignment: .leading)
        .transformEnvironment(\.chatView) { $0.scale = scale }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}
