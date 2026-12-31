import RafuCore
import SwiftUI

/// One row of the sound list: a play button, the name, its waveform (a flat
/// line until the real shape loads), its length, and the button that answers
/// with its number. The row has the same height
/// before and after the file loads, and also when it cannot play.
struct ChatMediaSoundRow: View {
    let source: ChatSharedSource
    let file: ChatSharedFile
    let places: ChatSharedFilePlaces
    let isGranted: Bool
    /// Nil when the block has only one sound: no number shows.
    let number: Int?
    /// The sounds of the block.
    var count = 1
    /// The longest sound of this block, for the width of the waveform.
    let longest: Double
    let height: Double
    /// The space for the name in a wide row.
    let nameWidth: Double
    let isNarrow: Bool
    let isMarked: Bool
    /// A row that nobody sees reads no file.
    var isVisible = true
    let show: () -> Void
    /// Puts the number in the message field. Nil when the row gives no answer.
    var answer: (() -> Void)?

    @State private var isHovering = false
    /// In view on the page of the conversation, and not only its block.
    @State private var isOnPage = false
    @State private var anchor = ChatMediaRowAnchor()
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatAskAboutFile) private var ask

    private var playback: ChatMediaPlayback { source.panel.media }

    var request: ChatSharedFileRequest {
        ChatSharedFileRequest(file: file, places: places, isGranted: isGranted)
    }

    var key: ChatMediaKey { source.mediaKey(file.path) }

    private var state: ChatMediaRowState {
        ChatMediaRowAction.state(request, key: key, playback: playback)
    }

    private var readInfo: ChatMediaInfo? {
        if case .success(let info)? = ChatMediaInfoCache.shared.cachedInfo(request) {
            info
        } else {
            nil
        }
    }

    private var length: Double { readInfo?.length ?? 0 }

    private var isSelected: Bool { playback.current?.key == key }
    private var isPlaying: Bool { playback.isPlaying(key) }
    /// Only the selected row reads the ticking position: every other row
    /// would otherwise redraw 20 times a second for a file it does not play.
    private var position: Double {
        isSelected ? playback.position(of: key) : playback.keptPosition(of: key)
    }

    var body: some View {
        content
            .frame(height: height)
            // A text size that the layout did not foresee clips rather than
            // pushing into the next row: the chat page must not jump.
            .clipped()
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .background(
                isSelected ? theme.palette.selection : isHovering ? theme.palette.hover : .clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay {
                if isMarked {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.palette.focusRing, lineWidth: 2)
                }
            }
            .onHover { isHovering = $0 }
            .background { if isSelected { ChatMediaRowAnchorView(anchor: anchor) } }
            .onScrollVisibilityChange(threshold: 0.01) { isOnPage = $0 }
            .onChange(of: isSelected && !isOnPage) { _, isAway in
                if isAway {
                    playback.rowLeft(
                        .init(key: key, number: number, title: caption.title, anchor: anchor))
                } else {
                    playback.rowCame(key)
                }
            }
            // Two VoiceOver stops: the row (number, play, caption, time) and,
            // when it plays, the waveform as its own adjustable value.
            .accessibilityElement(children: .contain)
            .task(id: isVisible ? request : nil) {
                guard isVisible else { return }
                _ = await playback.look(request)
            }
            .task(id: isVisible ? request : nil) {
                guard isVisible else { return }
                _ = await ChatMediaWaveformCache.shared.peaks(request)
            }
    }

    /// Not private: a test measures its natural height against
    /// `ChatMediaLayout.soundRowHeight`, without the row's own fixed frame.
    @ViewBuilder var content: some View {
        if isNarrow { narrow } else { wide }
    }

    private var wide: some View {
        HStack(spacing: 8) {
            lead
            words.frame(width: nameWidth, alignment: .leading)
            if canShowWave {
                waveform().frame(maxWidth: .infinity)
                timeText
            } else {
                why.frame(maxWidth: .infinity, alignment: .leading)
            }
            if number != nil { answerSlot }
        }
        .modifier(spoken)
    }

    private var narrow: some View {
        HStack(spacing: 8) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                if canShowWave {
                    waveform(height: ChatMediaLayout.narrowWaveformHeight)
                } else {
                    why
                }
            }
            if canShowWave {
                timeText
                if number != nil { answerSlot }
            }
        }
        .modifier(spoken)
    }

    @ViewBuilder private var lead: some View {
        if number != nil { numberText.frame(width: 18, alignment: .trailing) }
        playButton
    }

    /// Rafu Voice or a meeting turns the buttons of all rows off, and the header of
    /// the block says why.
    private var canShowWave: Bool {
        switch state {
        case .ok, .blocked: true
        case .refusal, .notPlayable: false
        }
    }

    private var spoken: Spoken {
        Spoken(
            label: label, toggle: toggle, actionTitle: actionTitle, action: action,
            answerTitle: answerTitle, answer: canShowWave ? answer : nil)
    }

    private struct Spoken: ViewModifier {
        let label: String
        let toggle: () -> Void
        let actionTitle: String?
        let action: (() -> Void)?
        let answerTitle: String
        let answer: (() -> Void)?

        func body(content: Content) -> some View {
            content
                .accessibilityElement(children: .combine)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default) { toggle() }
                .accessibilityActions {
                    if let actionTitle, let action { Button(actionTitle, action: action) }
                    if let answer { Button(answerTitle, action: answer) }
                }
        }
    }

    private var numberText: some View {
        Text(number.map(String.init) ?? "")
            .font(.rafu(12, weight: .semibold))
            .foregroundStyle(isSelected ? theme.palette.accent : theme.palette.textMuted)
            .monospacedDigit()
    }

    private var playButton: some View {
        let isLit = state == .ok && (isSelected || isHovering)
        return Button(action: toggle) {
            Image(systemName: state.symbol(isPlaying: isPlaying))
                .font(.rafu(12))
                .foregroundStyle(
                    isLit
                        ? theme.palette.onAccent
                        : state == .ok ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .frame(width: 28, height: 28)
                .background(isLit ? theme.palette.accent : theme.palette.hover, in: Circle())
                .overlay {
                    if !isLit { Circle().strokeBorder(theme.palette.borderSubtle) }
                }
                .opacity(state == .ok ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(state != .ok)
        .help(isPlaying ? "Pause" : "Play")
        .accessibilityHidden(true)
    }

    private var caption: ChatMediaCaption {
        ChatMediaCaption(caption: file.caption, name: file.name)
    }

    /// What is small beside or below the name.
    private var second: String {
        guard file.caption != nil else {
            let bytes = readInfo?.byteCount ?? file.byteCount
            return [ChatSharedFileKind.name(file), bytes.map(ChatSharedRefusal.size)]
                .compactMap(\.self).joined(separator: " · ")
        }
        if isNarrow { return caption.note ?? file.name }
        return [file.name, caption.note].compactMap(\.self).joined(separator: " · ")
    }

    private var words: some View {
        let isOff = !canShowWave
        let layout =
            isNarrow
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return layout {
            Text(verbatim: caption.title)
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(isOff ? theme.palette.textSecondary : theme.palette.textPrimary)
                .layoutPriority(1)
            Text(verbatim: second)
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textMuted)
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .help([file.caption, file.name].compactMap(\.self).joined(separator: "\n"))
    }

    private func waveform(height: Double = 26) -> some View {
        ChatMediaWaveformArea(
            peaks: ChatMediaWaveformCache.shared.cachedPeaks(file.path), length: length,
            longest: longest, position: position,
            isSelected: isSelected, height: height,
            seek: { ChatMediaRowAction.seek($0, key: key, playback: playback) })
    }

    private var timeText: some View {
        Text(
            isSelected || position > 0
                ? "\(ChatMediaTime.text(position)) / \(ChatMediaTime.text(length))"
                : ChatMediaTime.text(length)
        )
        .font(.rafu(11.5).monospacedDigit())
        .foregroundStyle(isSelected ? theme.palette.textPrimary : theme.palette.textSecondary)
        .lineLimit(1)
        .fixedSize()
        .frame(minWidth: 34, alignment: .trailing)
    }

    private var answerTitle: String { "Answer with number \(number ?? 1)" }

    /// The space is always there, so the row keeps its shape when the button shows.
    private var answerSlot: some View {
        ZStack {
            if let answer, canShowWave, isHovering || isSelected || isMarked {
                Button(action: answer) {
                    Image(systemName: "arrowshape.turn.up.left")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(answerTitle)
                .accessibilityHidden(true)
            }
        }
        .frame(width: 22, height: 22)
    }

    /// In the place of the waveform. The icon is in the place of the play button.
    private var why: some View {
        HStack(spacing: 8) {
            // Beside the button there is not always room for the whole sentence.
            ViewThatFits(in: .horizontal) {
                Text(sentence).fixedSize()
                Text(shortSentence).truncationMode(.middle)
            }
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(1)
            .help(sentence)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .modifier(ChatMediaPill(isProminent: state == .refusal(.needsClick)))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityHidden(true)
            }
        }
    }

    private var sentence: String {
        guard state == .refusal(.needsClick) else { return state.sentence }
        return "Outside the project, in \(ChatMediaText.folder(request))."
    }

    private var shortSentence: String {
        switch state {
        case .refusal(.needsClick): "In \(ChatMediaText.folder(request))"
        case .refusal(.gone): "Not there now."
        default: sentence
        }
    }

    private var actionTitle: String? {
        switch state {
        case .refusal(.needsClick): "Show"
        case .refusal(.gone): ask != nil ? "Ask the Agent" : nil
        default: nil
        }
    }

    private var action: (() -> Void)? {
        switch state {
        case .refusal(.needsClick): show
        case .refusal(.gone): ask.map { ask in { ask(.makeAgain(name: file.name)) } }
        default: nil
        }
    }

    private var label: String {
        let count = number.map { "Sound \($0) of \(count), " } ?? "Sound, "
        let rest = [
            file.caption ?? file.name, file.caption != nil ? file.name : nil,
            length > 0 && canShowWave ? ChatMediaText.spokenLength(length) : nil,
            state == .ok ? nil : sentence,
        ]
        return count + rest.compactMap(\.self).joined(separator: ", ")
    }

    private func toggle() { ChatMediaRowAction.toggle(request, key: key, playback: playback) }
}

extension ChatMediaRowState {
    func symbol(isPlaying: Bool) -> String {
        switch self {
        case .ok: isPlaying ? "pause.fill" : "play.fill"
        case .refusal(let refusal): refusal.symbol
        case .notPlayable: "exclamationmark.triangle"
        case .blocked: "play.fill"
        }
    }

    /// One sentence for the user. Empty when the file can play.
    var sentence: String {
        switch self {
        case .ok: ""
        case .refusal(let refusal): refusal.sentence
        case .notPlayable: "macOS cannot play this file."
        case .blocked(let block): ChatMediaText.blocked(block)
        }
    }
}

/// The small button of a row that cannot play.
struct ChatMediaPill: ViewModifier {
    let isProminent: Bool
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .font(.rafu(11.5, weight: .semibold))
            .foregroundStyle(isProminent ? theme.palette.onAccent : theme.palette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(isProminent ? theme.palette.accent : theme.palette.hover, in: shape)
            .overlay { if !isProminent { shape.strokeBorder(theme.palette.borderStrong) } }
            .contentShape(shape)
    }
}

nonisolated enum ChatMediaText {
    /// "~/Music/takes"
    static func folder(_ request: ChatSharedFileRequest) -> String {
        let folder = "/" + request.file.path.split(separator: "/").dropLast().joined(separator: "/")
        return ChatSharedFolderText.short(folder, home: request.places.home)
    }

    /// "11 seconds"
    static func spokenLength(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    static func blocked(_ block: VoiceSampleBlock, noun: String = "Sounds") -> String {
        switch block {
        case .voiceSession: "Rafu Voice is on. \(noun) play when it is off."
        case .meeting: "A meeting records. \(noun) play when it stops."
        }
    }

    /// "Video · 18 MB"
    static func videoLine(_ file: ChatSharedFile, info: ChatMediaInfo?) -> String {
        let bytes = info?.byteCount ?? file.byteCount
        return ["Video", bytes.map(ChatSharedRefusal.size)].compactMap(\.self)
            .joined(separator: " · ")
    }
}
