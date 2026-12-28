import AppKit
import RafuCore
import SwiftUI

/// The icon of a note: the emoji at the start of its title, `# 🧵 Board flow`.
/// It is plain Markdown, so an agent reads and writes it too.
nonisolated struct CanvasNoteTitleIcon: Equatable, Sendable {
    let emoji: String
    /// From the start of the line to the text after the emoji and its space.
    let range: NSRange

    /// `line` is the first line of the note that is not blank.
    static func find(in line: String) -> CanvasNoteTitleIcon? {
        guard line.hasPrefix("#") else { return nil }
        let rest = line.dropFirst().drop { $0 == " " }
        guard line.dropFirst().first == " ", let first = rest.first, isEmoji(first) else {
            return nil
        }
        let end = rest.dropFirst().drop { $0 == " " }.startIndex
        return CanvasNoteTitleIcon(
            emoji: String(first),
            range: NSRange(location: 0, length: line[..<end].utf16.count))
    }

    private static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        guard let first = scalars.first, first.properties.isEmoji, first.value > 0xFF else {
            return false
        }
        return first.properties.isEmojiPresentation || scalars.contains { $0.value == 0xFE0F }
    }

    static func find(inNote source: String) -> String? {
        title(of: source).flatMap { find(in: (source as NSString).substring(with: $0)) }?.emoji
    }

    /// The first line, when it is a `# ` heading.
    private static func title(of source: String) -> NSRange? {
        let text = Array(source.utf16)
        guard
            let line = CanvasNoteMarkdown.lines(in: text).first(where: { line in
                text[line.start..<line.contentEnd].contains { $0 != 32 && $0 != 9 }
            }), text[line.start] == 35, line.start + 1 < line.contentEnd,
            text[line.start + 1] == 32
        else { return nil }
        return NSRange(location: line.start, length: line.contentEnd - line.start)
    }

    /// Puts the icon at the start of the title, changes it, or removes it. A
    /// note with no title gets one.
    static func set(_ emoji: String?, in source: String, title name: String, selection: NSRange)
        -> CanvasNoteFormatResult?
    {
        let range: NSRange
        let made: String
        if let line = title(of: source) {
            let text = (source as NSString).substring(with: line)
            let old = find(in: text)?.range ?? NSRange(location: 0, length: 2)
            range = NSRange(location: line.location, length: old.length)
            made = "# " + (emoji.map { $0 + " " } ?? "")
        } else {
            guard let emoji else { return nil }
            range = NSRange(location: 0, length: 0)
            made = "# \(emoji) \(CanvasAgentText.singleLine(name, limit: 80))\n\n"
        }
        let growth = made.utf16.count - range.length
        let caret =
            selection.location >= NSMaxRange(range)
            ? NSRange(location: selection.location + growth, length: selection.length)
            : NSRange(location: range.location + made.utf16.count, length: 0)
        return CanvasNoteFormatResult(range: range, replacement: made, selection: caret)
    }
}

/// The icon of a note as the header shows it. An emoji is in the title, so it
/// wins: an agent that writes `# 🚀 Title` sees its effect. A symbol is a value
/// of the card (`CanvasCard.noteIcon`).
nonisolated enum CanvasNoteHeaderIcon: Equatable, Sendable {
    case emoji(String)
    case symbol(String)

    init?(emoji: String?, symbol: String?) {
        if let emoji {
            self = .emoji(emoji)
        } else if let symbol, AgentProfileIcon.isSymbolName(symbol) {
            self = .symbol(symbol)
        } else {
            return nil
        }
    }

    init(_ icon: AgentProfileIcon) {
        self = icon.kind == .emoji ? .emoji(icon.value) : .symbol(icon.value)
    }

    var isEmoji: Bool { if case .emoji = self { true } else { false } }

    var profileIcon: AgentProfileIcon? {
        switch self {
        case .emoji(let value): AgentProfileIcon(kind: .emoji, value: value)
        case .symbol(let value): AgentProfileIcon(kind: .symbol, value: value)
        }
    }

    /// A symbol that this macOS does not have shows nothing.
    @MainActor var isAvailable: Bool {
        if case .symbol(let name) = self {
            AgentProfileSymbolAvailability.isAvailable(name)
        } else {
            true
        }
    }
}

// MARK: - The header

/// What is above the text, as a value, so both modes keep the same space.
struct CanvasNoteHeaderLook: Equatable {
    var cover: CanvasNoteCoverChoice?
    /// Only in the panel. The card shows the emoji in its title.
    var icon: CanvasNoteHeaderIcon?
    /// The note has an icon, but the title below shows it.
    var hasIconInTitle = false
    var isCard = false

    static let none = CanvasNoteHeaderLook()

    /// The panel: the emoji shows above the title, or in it. With Live Markdown
    /// off, Edit mode shows the title as it is, so the emoji is there already.
    static func panel(
        cover: CanvasNoteCoverChoice?, icon: CanvasNoteHeaderIcon?, isRawEdit: Bool
    ) -> CanvasNoteHeaderLook {
        let isInTitle = isRawEdit && icon?.isEmoji == true
        return CanvasNoteHeaderLook(
            cover: cover, icon: isInTitle ? nil : icon, hasIconInTitle: isInTitle)
    }

    /// The header shows the emoji, so the title does not.
    var hidesTitleEmoji: Bool { icon?.isEmoji == true }

    /// 5 points of a photo are only noise.
    var coverHeight: CGFloat {
        switch cover {
        case nil: 0
        case .drawn: isCard ? 5 : 60
        case .picture: isCard ? 28 : 60
        }
    }

    /// The space that the header needs above the normal top of the text. A
    /// note with no cover and no icon keeps its place.
    var space: CGFloat {
        guard !isCard else { return coverHeight }
        guard cover != nil || icon != nil else { return 0 }
        return coverHeight + Self.toolsHeight
            + (icon == nil ? 0 : Self.iconHeight + 5 - (cover == nil ? 1 : 10))
    }

    static let toolsHeight: CGFloat = 24
    static let iconHeight: CGFloat = 30
}

struct CanvasNoteHeaderActions {
    var removeCover: () -> Void = {}
    /// Opens the icon list or the cover gallery, at a place on the screen.
    var choose: (_ picker: CanvasNoteTools.Picker, _ anchor: CGRect) -> Void = { _, _ in }

    /// For a menu, which is at the pointer.
    func chooseAtPointer(_ picker: CanvasNoteTools.Picker) {
        choose(picker, CGRect(origin: NSEvent.mouseLocation, size: .zero))
    }
}

/// Where a button is on the screen, so that a panel opens below it also after a
/// key press or a press by VoiceOver.
final class CanvasNoteScreenPlace {
    fileprivate weak var view: NSView?

    var rect: CGRect {
        guard let view, let window = view.window else {
            return CGRect(origin: NSEvent.mouseLocation, size: .zero)
        }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

private struct CanvasNotePlaceReader: NSViewRepresentable {
    let place: CanvasNoteScreenPlace

    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { place.view = view }
}

/// An icon button that opens a panel below itself.
private struct CanvasNotePickerButton: View {
    let name: String
    let icon: CanvasNoteIcon
    var isOnCover = false
    let picker: CanvasNoteTools.Picker
    let actions: CanvasNoteHeaderActions
    @State private var place = CanvasNoteScreenPlace()

    var body: some View {
        CanvasNoteIconButton(name: name, icon: icon, isOnCover: isOnCover) {
            actions.choose(picker, place.rect)
        }
        .background { CanvasNotePlaceReader(place: place) }
    }
}

struct CanvasNoteHeader: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motion
    let look: CanvasNoteHeaderLook
    let layout: CanvasNoteLayout
    let actions: CanvasNoteHeaderActions
    let images: CanvasNotePictureImages
    @State private var iconPlace = CanvasNoteScreenPlace()
    @State private var isOnCover = false
    @State private var isOnIcon = false
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover = look.cover {
                CanvasNoteCoverView(cover: cover, images: images)
                    .frame(height: look.coverHeight)
                    .overlay(alignment: .bottomTrailing) { coverTools }
                    .onHover { isOnCover = $0 }
            }
            if !look.isCard, look.cover != nil || look.icon != nil { document }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder private var coverTools: some View {
        if !look.isCard {
            HStack(spacing: 4) {
                CanvasNotePickerButton(
                    name: "Change the cover", icon: .cover, isOnCover: true, picker: .covers,
                    actions: actions)
                CanvasNoteIconButton(
                    name: "Remove the cover", icon: .close, isOnCover: true,
                    action: actions.removeCover)
            }
            .padding(.trailing, 10).padding(.bottom, 8)
            .opacity(isOnCover ? 1 : 0)
            .animation(motion.once(RafuMotion.hoverIn), value: isOnCover)
        }
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                CanvasNoteAddButtons(look: look, actions: actions)
            }
            .frame(height: CanvasNoteHeaderLook.toolsHeight)
            .opacity(isHovering ? 1 : 0)
            .animation(motion.once(RafuMotion.hoverIn), value: isHovering)
            .padding(.leading, -4)
            if let icon = look.icon {
                Button {
                    actions.choose(.icons, iconPlace.rect)
                } label: {
                    glyph(icon)
                        .rafuFrame(height: 24).padding(3)
                        .background(
                            isOnIcon ? theme.palette.hover : .clear, in: .rect(cornerRadius: 8)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { isOnIcon = $0 }
                .help("Change the icon")
                .accessibilityLabel(Self.name(of: icon))
                .accessibilityHint("Changes the icon")
                .background { CanvasNotePlaceReader(place: iconPlace) }
                .padding(.leading, -3)
                .padding(.top, look.cover == nil ? 1 : -10)
            }
        }
        .padding(.top, layout.top)
        .padding(.leading, layout.leading)
        .frame(maxWidth: CanvasNoteLayout.maximumWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func glyph(_ icon: CanvasNoteHeaderIcon) -> some View {
        switch icon {
        case .emoji(let emoji):
            Text(emoji).font(Font(NSFont.systemFont(ofSize: 24))).fixedSize()
        case .symbol(let name):
            Image(systemName: name).font(Font(NSFont.systemFont(ofSize: 20, weight: .medium)))
                .foregroundStyle(theme.palette.textPrimary)
                .frame(minWidth: 26)
                // A cover is behind the upper part of it.
                .background(
                    look.cover == nil ? .clear : theme.palette.editorBackground,
                    in: .rect(cornerRadius: 7))
        }
    }

    private static func name(of icon: CanvasNoteHeaderIcon) -> String {
        guard let found = icon.profileIcon,
            let entry = AgentProfileIconCatalogue.bundled.entry(for: found)
        else {
            if case .emoji(let emoji) = icon { return "Icon \(emoji)" }
            return "Icon"
        }
        return "Icon, \(entry.name)"
    }
}

/// "Add an icon" and "Add a cover", for what the note does not have.
struct CanvasNoteAddButtons: View {
    let look: CanvasNoteHeaderLook
    let actions: CanvasNoteHeaderActions

    var body: some View {
        HStack(spacing: 2) {
            if look.icon == nil {
                CanvasNotePickerButton(
                    name: look.hasIconInTitle ? "Change the icon" : "Add an icon", icon: .smile,
                    picker: .icons, actions: actions)
            }
            if look.cover == nil {
                CanvasNotePickerButton(
                    name: "Add a cover", icon: .cover, picker: .covers, actions: actions)
            }
        }
    }
}
