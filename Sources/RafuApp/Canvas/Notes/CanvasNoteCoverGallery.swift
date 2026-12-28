import AppKit
import Observation
import SwiftUI

/// What the gallery offers and which part has the keys.
@Observable
final class CanvasNoteCoverGalleryModel {
    enum Item: Equatable {
        case cover(CanvasNoteCover)
        case upload, remove
    }

    static let columns = 4

    let selected: CanvasNoteCoverChoice?
    /// The covers in rows of four, then the buttons in one row.
    let items: [Item]
    private(set) var highlighted: Int
    @ObservationIgnored let choose: (Item) -> Void

    init(selected: CanvasNoteCoverChoice?, choose: @escaping (Item) -> Void) {
        self.selected = selected
        self.choose = choose
        items =
            CanvasNoteCover.allCases.map(Item.cover)
            + (selected == nil ? [.upload] : [.upload, .remove])
        highlighted =
            switch selected {
            case .drawn(let cover): CanvasNoteCover.allCases.firstIndex(of: cover) ?? 0
            case .picture: CanvasNoteCover.allCases.count
            case nil: 0
            }
    }

    func move(_ direction: AgentProfileIconGridNavigation.Direction) {
        let covers = CanvasNoteCover.allCases.count
        highlighted = AgentProfileIconGridNavigation.move(
            highlighted, direction, sectionCounts: [covers, items.count - covers],
            columns: Self.columns)
    }

    func chooseHighlighted() { choose(items[highlighted]) }

    func isHighlighted(_ item: Item) -> Bool { items[highlighted] == item }
}

/// The covers that Rafu draws, a picture of the user, and no cover.
struct CanvasNoteCoverGallery: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let model: CanvasNoteCoverGalleryModel
    /// The picture that is the cover now.
    var picture: NSImage?
    let close: () -> Void
    @FocusState private var hasKeys: Bool

    private static let tile = CGSize(width: 72, height: 32)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RafuPopupHeader(symbol: "photo.on.rectangle", title: "Choose Cover") { EmptyView() }
            RafuPopupDivider()
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.fixed(Self.tile.width), spacing: 8),
                    count: CanvasNoteCoverGalleryModel.columns), spacing: 8
            ) {
                ForEach(CanvasNoteCover.allCases, id: \.self) { cover in
                    CanvasNoteCoverTile(
                        cover: cover, size: Self.tile,
                        isHighlighted: model.isHighlighted(.cover(cover)),
                        isSelected: model.selected == .drawn(cover)
                    ) { model.choose(.cover(cover)) }
                }
            }
            .padding(12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Covers")
            // Only the grid: a button below a view with the focus draws its own
            // focus ring.
            .focusable()
            .focused($hasKeys)
            .focusEffectDisabled()
            RafuPopupFooter(
                hints: model.selected == nil
                    ? [("↑↓←→", "Move"), ("↩", "Select")] : [("↩", "Select")]
            ) {
                if case .picture = model.selected { current }
                button("Upload…", .upload, hint: "Chooses a picture file")
                if model.selected != nil { button("Remove", .remove, hint: "Removes the cover") }
            }
        }
        .frame(width: 4 * Self.tile.width + 3 * 8 + 2 * 12)
        .fixedSize()
        .canvasNotePickerSurface()
        .onKeyPress(.upArrow) { move(.up) }
        .onKeyPress(.downArrow) { move(.down) }
        .onKeyPress(.leftArrow) { move(.left) }
        .onKeyPress(.rightArrow) { move(.right) }
        .onKeyPress(keys: [.return, .space]) { _ in
            model.chooseHighlighted()
            return .handled
        }
        .onExitCommand(perform: close)
        .onAppear { hasKeys = true }
    }

    private func move(_ direction: AgentProfileIconGridNavigation.Direction) -> KeyPress.Result {
        model.move(direction)
        return .handled
    }

    private var current: some View {
        RoundedRectangle(cornerRadius: 5).fill(theme.palette.hover)
            .overlay {
                if let picture {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                }
            }
            .frame(width: 44, height: 22)
            .clipShape(.rect(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5).strokeBorder(theme.palette.borderStrong)
            }
            .overlay(alignment: .bottomTrailing) { CanvasNoteCoverCheck() }
            .help("Your picture is the cover")
            .accessibilityElement()
            .accessibilityLabel("Your picture is the cover")
    }

    private func button(
        _ title: String, _ item: CanvasNoteCoverGalleryModel.Item, hint: String
    ) -> some View {
        Button(title) { model.choose(item) }
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        model.isHighlighted(item) ? ring : .clear,
                        lineWidth: contrast == .increased ? 2 : 1.5)
            }
            .accessibilityHint(hint)
    }

    private var ring: Color {
        contrast == .increased ? theme.palette.borderStrong : theme.palette.focusRing
    }
}

private struct CanvasNoteCoverTile: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let cover: CanvasNoteCover
    let size: CGSize
    let isHighlighted: Bool
    let isSelected: Bool
    let choose: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: choose) {
            CanvasNoteCoverBand(cover: cover)
                .frame(width: size.width, height: size.height)
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            isHovering || contrast == .increased
                                ? theme.palette.borderStrong : theme.palette.borderSubtle,
                            lineWidth: 1)
                }
                // Outside the picture, so it shows on each colour.
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(
                            isHighlighted
                                ? (contrast == .increased
                                    ? theme.palette.borderStrong : theme.palette.focusRing)
                                : .clear, lineWidth: 2
                        )
                        .padding(-3.5)
                }
                .overlay(alignment: .bottomTrailing) {
                    if isSelected { CanvasNoteCoverCheck() }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(cover.title)
        .accessibilityLabel("Cover, \(cover.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The selected mark is a shape, so it does not need the colour.
private struct CanvasNoteCoverCheck: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textPrimary, theme.palette.cardBackground)
            .padding(2)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The ground and the edge of the icon list and the cover gallery.
    func canvasNotePickerSurface() -> some View { modifier(CanvasNotePickerSurface()) }
}

private struct CanvasNotePickerSurface: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(theme.palette.elevatedBackground)
            .clipShape(.rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        contrast == .increased
                            ? theme.palette.borderStrong : theme.palette.borderSubtle,
                        lineWidth: 1)
            }
    }
}
