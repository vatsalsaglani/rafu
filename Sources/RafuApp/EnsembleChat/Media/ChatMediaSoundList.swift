import RafuCore
import SwiftUI

/// The sounds of one block, as one list: a Tab stop of its own. The row with
/// the keyboard mark has the keys; the arrow keys move the mark without
/// starting anything, so a sighted keyboard user can look before a press.
/// VoiceOver reaches each row on its own, with "Play", "Show" and "Ask the
/// Agent" as its actions.
struct ChatMediaSoundList: View {
    struct Entry: Identifiable {
        let id: Int
        let file: ChatSharedFile
        let number: Int?
    }

    let source: ChatSharedSource
    let title: String
    let entries: [Entry]
    let places: ChatSharedFilePlaces
    let width: Double
    var isVisible = true
    @FocusState private var isFocused: Bool
    @State private var mark = 0
    @Environment(\.rafuTheme) private var theme

    private var playback: ChatMediaPlayback { source.panel.media }
    private var isNarrow: Bool { width < ChatSharedFileLayout.narrowWidth }
    private var rowHeight: Double { ChatMediaLayout.soundRowHeight(width: width) }
    private var showNumbers: Bool { entries.count > 1 }

    private func request(_ file: ChatSharedFile) -> ChatSharedFileRequest {
        ChatSharedFileRequest(
            file: file, places: places,
            isGranted: source.panel.sharedGrants.contains(file.path, in: source.sessionID))
    }

    private var longest: Double { entries.map(length).max() ?? 0 }

    var body: some View {
        let listWidth = showNumbers ? width : min(width, ChatMediaLayout.singleSoundWidth)
        let longest = longest
        VStack(spacing: ChatMediaLayout.rowGap) {
            ForEach(entries) { entry in
                ChatMediaSoundRow(
                    source: source, file: entry.file, places: places,
                    isGranted: source.panel.sharedGrants.contains(
                        entry.file.path, in: source.sessionID),
                    number: showNumbers ? entry.number : nil, count: entries.count,
                    longest: longest, height: rowHeight,
                    // The rest is the padding of the list and of the row.
                    nameWidth: ChatMediaLayout.soundNameWidth(rowWidth: listWidth - 20),
                    isNarrow: isNarrow, isMarked: isFocused && mark == index(of: entry),
                    isVisible: isVisible,
                    show: {
                        source.panel.sharedGrants.add(entry.file.path, in: source.sessionID)
                    }, answer: showNumbers ? answer(entry) : nil)
            }
        }
        .padding(ChatMediaLayout.listPadding)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isFocused ? theme.palette.accent : theme.palette.borderSubtle,
                    lineWidth: isFocused ? 2 : 1)
        )
        .frame(width: max(listWidth, 1))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(keys: [.space, .return]) { _ in
            act { request, key in ChatMediaRowAction.toggle(request, key: key, playback: playback) }
        }
        .onKeyPress(.leftArrow) { seek(-step) }
        .onKeyPress(.rightArrow) { seek(step) }
        .onKeyPress(.home) {
            act { _, key in ChatMediaRowAction.seek(0, key: key, playback: playback) }
        }
        .onKeyPress(.escape) {
            act { _, key in playback.release(key: key) }
        }
        .onKeyPress(characters: ["a", "A"], phases: .down) { press in
            guard press.modifiers.isDisjoint(with: [.command, .option, .control]), showNumbers,
                let entry = entries[safe: mark], let answer = answer(entry), canPlay(entry)
            else { return .ignored }
            answer()
            return .handled
        }
        .onKeyPress { press in digit(press) }
        // The row left the conversation, or the chat left the window: a sound with no
        // control must not go on. A row that only scrolls away stays.
        .onDisappear {
            for entry in entries { playback.release(key: source.mediaKey(entry.file.path)) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func answer(_ entry: Entry) -> (() -> Void)? {
        guard let answer = source.answer, let number = entry.number else { return nil }
        return { answer(number, entry.file.name, title) }
    }

    /// The button of a row shows by the same rule.
    private func canPlay(_ entry: Entry) -> Bool {
        let state = ChatMediaRowAction.state(
            request(entry.file), key: source.mediaKey(entry.file.path), playback: playback)
        return switch state {
        case .ok, .blocked: true
        case .refusal, .notPlayable: false
        }
    }

    private func index(of entry: Entry) -> Int { entries.firstIndex { $0.id == entry.id } ?? 0 }

    private var step: Double { ChatMediaTime.step(forLength: entries[safe: mark].map(length) ?? 0) }

    private func length(of entry: Entry) -> Double {
        if case .success(let info) = ChatMediaInfoCache.shared.cachedInfo(request(entry.file)) {
            return info.length
        }
        return 0
    }

    private func move(_ by: Int) -> KeyPress.Result {
        guard !entries.isEmpty else { return .handled }
        mark = min(max(mark + by, 0), entries.count - 1)
        return .handled
    }

    private func seek(_ seconds: Double) -> KeyPress.Result {
        act { _, key in
            ChatMediaRowAction.seek(
                playback.position(of: key) + seconds, key: key, playback: playback)
        }
    }

    /// Runs `body` with the request and the key of the marked row.
    @discardableResult
    private func act(
        _ body: (ChatSharedFileRequest, ChatMediaKey) -> Void
    ) -> KeyPress.Result {
        guard let entry = entries[safe: mark] else { return .handled }
        body(request(entry.file), source.mediaKey(entry.file.path))
        return .handled
    }

    private func digit(_ press: KeyPress) -> KeyPress.Result {
        guard let digit = Int(press.characters), (1...9).contains(digit),
            entries.indices.contains(digit - 1)
        else { return .ignored }
        mark = digit - 1
        let entry = entries[digit - 1]
        ChatMediaRowAction.playFromStart(
            request(entry.file), key: source.mediaKey(entry.file.path), playback: playback)
        return .handled
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
