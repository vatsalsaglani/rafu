import SwiftUI

/// What the `+` of the side panel adds.
enum ChatPanelAddChoice: Equatable, Identifiable {
    case card(CanvasAddKind)
    case frame
    case diagram

    static let all: [ChatPanelAddChoice] =
        [.card(.note), .card(.file), .card(.image), .card(.webApp), .frame, .diagram]

    var id: String { title }

    var title: String {
        switch self {
        case .card(let kind): kind.title
        case .frame: "Frame"
        case .diagram: "Diagram"
        }
    }

    var symbol: String {
        switch self {
        case .card(let kind): kind.symbol
        case .frame: "rectangle.dashed"
        case .diagram: "point.3.connected.trianglepath.dotted"
        }
    }

    /// ⌃⌘1 for the first kind of `all`.
    var shortcut: KeyboardShortcut? {
        guard let index = Self.all.firstIndex(of: self),
            CanvasNavigationShortcuts.addCard.indices.contains(index)
        else { return nil }
        return CanvasNavigationShortcuts.addCard[index]
    }

    /// "⌃⌘1"
    var key: String { shortcut.map(RafuKeyHint.text(for:)) ?? "" }

    /// The kind that a plain 1 to 6 chooses in an empty search field. No title
    /// has a digit in it, so the digit is never the start of a search.
    static func typed(_ query: String, after old: String) -> ChatPanelAddChoice? {
        guard old.isEmpty, query.count == 1, let number = Int(query),
            all.indices.contains(number - 1)
        else { return nil }
        return all[number - 1]
    }

    static func matches(_ query: String) -> [ChatPanelAddChoice] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(text) }
    }
}

/// The list behind the `+`. Type to filter, or press 1 to 6 for a kind. The
/// arrows move, Return adds and Escape closes.
struct ChatPanelAddList: View {
    @Environment(\.rafuTheme) private var theme
    let isFull: Bool
    let choose: (ChatPanelAddChoice) -> Void
    let dismiss: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @State private var hovered: String?
    @FocusState private var isSearching: Bool

    var body: some View {
        let choices = ChatPanelAddChoice.matches(query)
        VStack(alignment: .leading, spacing: 10) {
            RafuPopupSearchField(
                prompt: "Add a card", text: $query, hint: "↩", focus: $isSearching
            )
            .onSubmit {
                if !isFull, choices.indices.contains(highlighted) { choose(choices[highlighted]) }
            }
            .onKeyPress(.downArrow) { move(.down, choices.count) }
            .onKeyPress(.upArrow) { move(.up, choices.count) }
            .onKeyPress(.leftArrow) { query.isEmpty ? move(.left, choices.count) : .ignored }
            .onKeyPress(.rightArrow) { query.isEmpty ? move(.right, choices.count) : .ignored }
            if choices.isEmpty {
                Text("No matching card type")
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .rafuFrame(maxWidth: .infinity, minHeight: 70)
            } else {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 8),
                        count: CanvasAddPaletteNavigation.tileColumns), spacing: 8
                ) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        tile(choice, isHighlighted: index == highlighted)
                    }
                }
                .disabled(isFull)
                .opacity(isFull ? 0.5 : 1)
            }
            Divider()
            Text(
                isFull
                    ? CanvasFrameEditError.boardFull.localizedDescription
                    : "A card opens here, and it is also on the board. A frame holds a drawing or a diagram. Terminals and shells are on the Board."
            )
            .font(.rafu(11.5))
            .foregroundStyle(isFull ? theme.palette.textPrimary : theme.palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .rafuFrame(width: 336, alignment: .topLeading)
        .onAppear { isSearching = true }
        .onChange(of: query) { old, query in
            highlighted = 0
            if !isFull, let choice = ChatPanelAddChoice.typed(query, after: old) { choose(choice) }
        }
        .onExitCommand(perform: dismiss)
    }

    private func move(_ direction: CanvasAddPaletteNavigation.Direction, _ count: Int)
        -> KeyPress.Result
    {
        highlighted = CanvasAddPaletteNavigation.move(
            highlighted, direction, tileCount: count, chipCount: 0)
        return .handled
    }

    private func tile(_ choice: ChatPanelAddChoice, isHighlighted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button {
            choose(choice)
        } label: {
            VStack(spacing: 7) {
                Image(systemName: choice.symbol)
                    .font(.rafu(17))
                    .foregroundStyle(theme.palette.textPrimary)
                    .rafuFrame(height: 20)
                    .accessibilityHidden(true)
                Text(choice.title)
                    .font(.rafu(12, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                Text(choice.key)
                    .font(.rafu(10))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .padding(.top, -4)
                    .accessibilityHidden(true)
            }
            .rafuFrame(maxWidth: .infinity, minHeight: 78)
            .background(
                hovered == choice.id ? theme.palette.hover : theme.palette.editorBackground,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isHighlighted && !query.isEmpty
                        ? theme.palette.accent : theme.palette.borderSubtle)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = choice.id } else if hovered == choice.id { hovered = nil }
        }
        .help("Add \(choice.title) (\(choice.key))")
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}
