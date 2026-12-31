import AppKit
import RafuCore
import SwiftUI

/// The message field. Return sends; Shift-Return makes a new line. The line
/// above the field always says which agent gets the text.
struct ChatComposer: View {
    let agents: [ChatAgentEntry]
    @Bindable var model: ChatScreenModel
    let board: CanvasBoardState
    let session: WorkspaceSession
    let sender: (any ChatMessageSending)?
    /// Nil: the field has no voice.
    var voice: VoiceSession?
    /// False: the board has the orb in its own first line.
    var hasOrb = true
    /// False: the board draws the line of the box, with the lines below it in it.
    var hasFrame = true

    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(VoiceCompanionModel.self) private var companion: VoiceCompanionModel?
    @State private var fieldID = UUID()
    @State private var isFocused = false
    @State private var fieldHandle = ChatMessageFieldHandle()
    /// Files are over the composer, or over the text that the user writes.
    @State private var isDropOver = false
    @State private var isDropOverField = false
    /// The marked row of the `@` list.
    @State private var markedIndex = 0

    var body: some View {
        let route = model.route(in: agents)
        let suggestions = model.suggestions(in: agents)
        let names = ChatAgentText.shortNames(agents)
        let voice = voice.map {
            ChatVoice(session: $0, model: model, board: board, workspace: session)
        }
        VStack(alignment: .leading, spacing: 6) {
            if !suggestions.isEmpty {
                ChatMentionList(
                    agents: suggestions, names: names, markedID: marked(in: suggestions)?.id,
                    accept: accept)
            }
            if let voice, !ChatVoiceAbove.isEmpty(voice) {
                ChatVoiceAbove(
                    voice: voice, agents: agents, names: names,
                    focusField: { fieldHandle.focus() })
            }
            answerLine(route, names: names, voice: hasOrb ? voice : nil)
                // The line of the board is higher than the empty line here.
                .frame(minHeight: voice.map(ChatVoiceAbove.isEmpty) == false ? 26 : nil)
                .alignmentGuide(.chatFirstLine) { $0[VerticalAlignment.center] }
            // The board has its own first line over the one here.
            if !hasFrame, let answer = model.answer { chip(answer) }
            ChatAttachmentStatus(model: model, sizeProblem: model.sizeProblem(in: agents))
            if !model.quotes.quotes.isEmpty {
                ChatQuoteStrip(
                    model: model, canShow: hasFrame, focusField: { fieldHandle.focus() })
            }
            field(suggestions: suggestions)
                .chatVoiceLanding(model.voice.landing)
                .onChange(of: model.answerLanding) {
                    var words = AttributedString(ChatAnswerChip.landed)
                    // The field says its name when it takes the keyboard.
                    words.accessibilitySpeechAnnouncementPriority = .high
                    AccessibilityNotification.Announcement(words).post()
                }
            if !model.attachments.isEmpty {
                ChatAttachmentThumbs(
                    attachments: model.attachments,
                    editing: .init(
                        remove: model.removeAttachment, focusField: { fieldHandle.focus() }))
            }
            HStack(spacing: RafuMetrics.space2) {
                Button("Attach Files", systemImage: "paperclip", action: chooseFiles)
                    .buttonStyle(RafuIconButtonStyle(size: 24))
                    .help("Attach files. You can also paste or drop files and pictures.")
                    // The glyph starts where the text above it starts.
                    .padding(.leading, -6)
                if let target = route.target, ChatAgentSettingsActions.hasMenu(target.cli) {
                    ChatModelMenu(
                        agent: target, settings: model.conversations[target.id]?.settings,
                        board: board, session: session)
                }
                Spacer(minLength: 0)
                ChatSendButton(
                    isEnabled: model.canSend(in: agents),
                    target: route.target.flatMap { names[$0.id] },
                    isHeld: model.voice.hold != nil,
                    action: send)
            }
        }
        .padding(.horizontal, RafuMetrics.space3)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .strokeBorder(border, lineWidth: style.lineWidth)
                .opacity(hasFrame ? 1 : 0)
                .allowsHitTesting(false)
        )
        .chatQuoteLanding(model.quoteLanding)
        .overlay {
            if let voice, hasFrame {
                ChatVoiceThread(
                    voice: voice, cli: model.openAgent(in: agents)?.cli)
            }
        }
        .background {
            if model.voice.hold != nil {
                ChatVoiceStopKey { _ = model.stopVoiceSend(isEscape: true, isReturn: false) }
            }
        }
        .onChange(of: voice?.isOff == false, initial: true) { _, isVoice in
            companion?.setField(fieldID, isShown: isVoice)
        }
        .onDisappear { companion?.setField(fieldID, isShown: false) }
        .overlay { if isDropOver || isDropOverField { ChatDropHint() } }
        // The drag pasteboard, as the paste: one rule for both, and the files
        // keep their order.
        .onDrop(of: [.fileURL, .png, .tiff], isTargeted: $isDropOver) { _ in
            guard let item = ChatPasteboard.item(in: NSPasteboard(name: .drag)) else {
                return false
            }
            model.add(item)
            fieldHandle.focus()
            return true
        }
        .task { model.sweepFiles() }
        // A quote gives way first, so that the user need not make it shorter.
        .onChange(of: needsShorterLine, initial: true) { _, isLong in
            if isLong { model.shortenLine() }
        }
        .onChange(of: model.focusRequest, initial: true) {
            if model.answerFocusRequest(on: board) { fieldHandle.focus() }
        }
        .onChange(of: isFrameGone, initial: true) { model.checkFrame(on: board) }
        if let voice { ChatVoiceNote(voice: voice) }
        if let target = route.target {
            ChatModelNoticeLine(
                agent: target, settings: model.conversations[target.id]?.settings)
        }
        ChatSendResultLine(agents: agents, model: model, board: board, session: session)
            .onChange(of: refusedAgent?.runState) { old, new in
                // The agent started or stopped, so the reason is old.
                if let old, let new, old != new { model.clearRefusal() }
            }
    }

    /// The first line, with the answer that is in the message.
    @ViewBuilder
    private func answerLine(
        _ route: ChatRoute, names: [CanvasCardID: String], voice: ChatVoice?
    ) -> some View {
        if hasFrame, let answer = model.answer {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    firstLine(route, names: names, voice: nil)
                    chip(answer)
                    if let voice {
                        ChatVoiceLead(voice: voice).padding(.trailing, -2)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    firstLine(route, names: names, voice: voice)
                    chip(answer)
                }
            }
        } else {
            firstLine(route, names: names, voice: voice)
        }
    }

    private func chip(_ answer: ChatAnswer) -> some View {
        let agent = agents.first { $0.id == answer.card }
        let isFromView = if case .view = answer.source { true } else { false }
        return ChatAnswerChip(
            title: answer.title, isFromView: isFromView,
            agentName: agent.map(ChatAgentText.shortName),
            cli: agent?.cli, remove: model.removeAnswer)
    }

    @ViewBuilder
    private func firstLine(
        _ route: ChatRoute, names: [CanvasCardID: String], voice: ChatVoice?
    ) -> some View {
        let line = { (part: ChatRouteLine.Part) in
            ChatRouteLine(
                route: route, openCardID: model.openAgent(in: agents)?.id,
                numbers: ChatAgentText.programNumbers(agents), names: names, part: part
            ) {
                model.choose($0)
                fieldHandle.focus()
            }
        }
        let row = HStack(spacing: 8) {
            line(.all).layoutPriority(1)
            if let voice { ChatVoiceLead(voice: voice).padding(.trailing, -2) }
        }
        if case .ambiguous = route, let voice {
            // The names must be easy to read, so they can have a line of their own.
            ViewThatFits(in: .horizontal) {
                row
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        line(.sentence).layoutPriority(1)
                        ChatVoiceLead(voice: voice).padding(.trailing, -2)
                    }
                    line(.choices)
                }
            }
        } else {
            row
        }
    }

    /// False while a quote goes in a file, so that the next one goes after it.
    private var needsShorterLine: Bool {
        !model.quotes.quotes.isEmpty && model.addingCount == 0
            && model.sizeProblem(in: agents) != nil
    }

    private var isFrameGone: Bool {
        model.frameReference.map { ChatScreenModel.frame($0, on: board) == nil } ?? false
    }

    /// In focus: from the accent to the colour of the open agent.
    private var border: AnyShapeStyle {
        guard isFocused else { return AnyShapeStyle(theme.palette.borderSubtle) }
        return AnyShapeStyle(
            style.line(theme.palette.accent, style.tint(model.openAgent(in: agents)?.cli)))
    }

    private var refusedAgent: ChatAgentEntry? {
        agents.first { $0.id == model.refusedCardID }
    }

    private func field(suggestions: [ChatAgentEntry]) -> some View {
        ChatMessageField(
            text: $model.draft, prompt: "Write a message. Use @ to name an agent.",
            handle: fieldHandle,
            press: { key in press(key, suggestions: suggestions) },
            take: { item in
                model.add(item)
                return true
            },
            focusChanged: {
                isFocused = $0
                if $0 { model.setField(fieldHandle) }
            }, dropChanged: { isDropOverField = $0 },
            attachments: { model.attachments }, quotes: { model.quotes.quotes },
            typed: { model.noteTyped() },
            keyDown: { event in
                model.stopsRepeatedReturn(event)
                    || model.stopVoiceSend(
                        isEscape: event.keyCode == 53, isReturn: [36, 76].contains(event.keyCode))
            },
            tinted: model.voice.taken.map {
                ($0, NSColor(VoiceOrbPalette.seaGlass.opacity(0.18)))
            }
        )
        .onChange(of: ObjectIdentifier(model), initial: true) { model.setField(fieldHandle) }
        .onChange(of: suggestions.map(\.id)) { markedIndex = 0 }
    }

    /// False: the field moves the insertion point, or does what its key does.
    private func press(_ key: ChatMessageField.Key, suggestions: [ChatAgentEntry]) -> Bool {
        let agent = marked(in: suggestions)
        switch key {
        case .submit:
            if let agent { accept(agent) } else { send() }
            return true
        case .up: return move(by: -1, in: suggestions)
        case .down: return move(by: 1, in: suggestions)
        case .tab:
            guard let agent else { return false }
            accept(agent)
            return true
        case .escape:
            guard !suggestions.isEmpty else { return false }
            model.dismissSuggestions()
            return true
        }
    }

    /// The keyboard path to a file. The panel is not SwiftUI's `fileImporter`:
    /// the window has one already, and a second one does not open.
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "Attach Files"
        panel.prompt = "Attach"
        panel.message = "The agent gets the paths of the files. Rafu does not copy them."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let model = model
        let handle = fieldHandle
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK { model.addFiles(panel.urls) }
            handle.focus()
        }
        if let window = handle.field?.window {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func marked(in suggestions: [ChatAgentEntry]) -> ChatAgentEntry? {
        suggestions.indices.contains(markedIndex) ? suggestions[markedIndex] : suggestions.first
    }

    private func move(by offset: Int, in suggestions: [ChatAgentEntry]) -> Bool {
        guard !suggestions.isEmpty else { return false }
        markedIndex = (markedIndex + offset + suggestions.count) % suggestions.count
        return true
    }

    private func accept(_ agent: ChatAgentEntry) {
        model.accept(agent)
        fieldHandle.focus()
    }

    private func send() {
        guard model.canSend(in: agents) else { return }
        model.send(agents: agents, board: board, session: session, sender: sender)
    }
}

/// What happens with the files: Rafu still reads one, one was not added, or the
/// message is too long with them. Also when the frame of the message is gone.
private struct ChatAttachmentStatus: View {
    let model: ChatScreenModel
    let sizeProblem: String?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        if model.addingCount > 0 {
            Text("Adding…").font(.rafu(12)).foregroundStyle(theme.palette.textMuted)
        }
        if let notice = model.attachmentNotice { line(notice, tone: .warning) }
        if let notice = model.frameNotice { line(notice, tone: .warning) }
        if let sizeProblem { line(sizeProblem, tone: .error) }
    }

    private func line(_ text: String, tone: ChatStyle.Tone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(style.mark(tone))
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(12))
    }
}

/// Shows over the composer while files are over it.
private struct ChatDropHint: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
        Label("Drop to attach", systemImage: "paperclip")
            .font(.rafu(13, weight: .medium))
            .foregroundStyle(theme.palette.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(theme.palette.elevatedBackground))
            .overlay(shape.strokeBorder(theme.palette.accent, lineWidth: 2))
            .allowsHitTesting(false)
    }
}

/// "To Claude", or the choice when more than one agent has the name.
private struct ChatRouteLine: View {
    enum Part { case all, sentence, choices }

    let route: ChatRoute
    let openCardID: CanvasCardID?
    /// The same numbers as in the agent rail.
    let numbers: [CanvasCardID: Int]
    let names: [CanvasCardID: String]
    var part = Part.all
    let choose: (CanvasCardID) -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(spacing: 6) {
            switch route {
            case .none:
                Text("No agent")
            case .openAgent(let agent):
                target(agent)
            case .direct(let agent):
                target(agent)
                if agent.id != openCardID {
                    // In a narrow field the name in the capsule says it.
                    ViewThatFits(in: .horizontal) {
                        Text("Only \(names[agent.id] ?? agent.name) gets this message.")
                            .lineLimit(1)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            case .ambiguous(let agents):
                if part != .choices {
                    Text("More than one agent has this name. Send to").lineLimit(1)
                }
                if part != .sentence {
                    ForEach(agents) { agent in
                        Button(choiceTitle(agent)) { choose(agent.id) }
                            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                            .lineLimit(1)
                            .help(ChatAgentText.subtitle(agent))
                    }
                }
            }
        }
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textMuted)
        .accessibilityElement(children: .contain)
    }

    private func target(_ agent: ChatAgentEntry) -> some View {
        HStack(spacing: 6) {
            Text("To")
            HStack(spacing: 5) {
                ChatAgentMark(cli: agent.cli, size: 13)
                Text(names[agent.id] ?? agent.name)
                    .fontWeight(.medium)
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
            }
            .help(ChatAgentText.spokenName(agent))
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .circular).fill(
                    style.fill(style.tint(agent.cli), ChatStyle.markFill))
            )
            .overlay(
                Capsule(style: .circular).strokeBorder(
                    style.tint(agent.cli).opacity(style.isFlat ? 1 : 0.35)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("To \(ChatAgentText.spokenName(agent))")
    }

    /// Equal names get the program or a number, so that the choice is clear.
    private func choiceTitle(_ agent: ChatAgentEntry) -> String {
        let name = ChatAgentText.shortName(agent)
        if let number = numbers[agent.id] {
            if name == agent.cli.displayName { return "\(name) \(number)" }
            return "\(name) (\(agent.cli.displayName) \(number))"
        }
        return "\(name) (\(agent.cli.displayName))"
    }
}

/// The agents that match the text after `@`.
private struct ChatMentionList: View {
    let agents: [ChatAgentEntry]
    let names: [CanvasCardID: String]
    let markedID: CanvasCardID?
    let accept: (ChatAgentEntry) -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(agents) { agent in
                Button {
                    accept(agent)
                } label: {
                    HStack(spacing: RafuMetrics.space2) {
                        ChatAgentMark(cli: agent.cli, size: 14)
                        Text(names[agent.id] ?? agent.name)
                            .foregroundStyle(theme.palette.textPrimary)
                        Text(ChatAgentText.subtitle(agent))
                            .foregroundStyle(theme.palette.textMuted)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, RafuMetrics.space2)
                    .rafuFrame(height: RafuMetrics.rowHeight)
                    .background(
                        RoundedRectangle(
                            cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous
                        )
                        .fill(agent.id == markedID ? theme.palette.selection : .clear)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(agent.id == markedID ? .isSelected : [])
            }
        }
        .font(.rafu(12.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents to name")
    }
}

private struct ChatSendButton: View {
    let isEnabled: Bool
    /// Nil when the name is ambiguous or there is no agent.
    let target: String?
    /// The voice sends in a moment.
    let isHeld: Bool
    let action: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up")
                .font(.rafu(12, weight: .bold))
                .foregroundStyle(isEnabled ? theme.palette.onAccent : theme.palette.textMuted)
                .rafuFrame(width: 26, height: 26)
                .background(
                    Circle().fill(isEnabled ? theme.palette.accent : theme.palette.chipBackground)
                )
                .overlay { if isHeld { ChatVoiceSendRing() } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(target.map { "Send to \($0) (Return)" } ?? "Choose the agent first")
        .accessibilityLabel("Send")
    }
}

/// Why a message was not sent, or where it went.
private struct ChatSendResultLine: View {
    let agents: [ChatAgentEntry]
    let model: ChatScreenModel
    let board: CanvasBoardState
    let session: WorkspaceSession
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let refusal = model.refusal {
            HStack(spacing: RafuMetrics.space2) {
                ChatTag(text: "Not sent", symbol: "exclamationmark.triangle", tone: .error)
                Text(refusal)
                    .fixedSize(horizontal: false, vertical: true)
                if let agent = agents.first(where: { $0.id == model.refusedCardID }),
                    ChatAgentActions.offersStart(agent)
                {
                    Button("Start") {
                        ChatAgentActions.start(agent, on: board, session: session)
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!ChatAgentActions.canStart(agent))
                    .help(ChatAgentActions.startHelp(agent, on: board))
                    .accessibilityLabel("Start \(agent.name)")
                }
            }
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textPrimary)
        } else if let agent = agents.first(where: {
            $0.id == model.startedCardID && ChatAgentActions.isStartOpen($0)
                || $0.id == model.sentElsewhere
        }) {
            HStack(spacing: RafuMetrics.space2) {
                if agent.id == model.startedCardID {
                    Text(
                        "\(agent.name) did not run. Rafu starts it. \(ChatAgentActions.startEffect(agent, on: board))"
                    )
                } else {
                    Text("Sent to \(ChatAgentText.shortName(agent)). The answer is in that chat.")
                }
                if agent.id == model.sentElsewhere {
                    Button("Open") { model.open(agent.id) }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help("Open the chat with \(ChatAgentText.shortName(agent))")
                }
            }
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textSecondary)
        }
    }
}
