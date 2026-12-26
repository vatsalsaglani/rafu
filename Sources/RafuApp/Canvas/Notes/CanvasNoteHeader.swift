import AppKit
import RafuCore
import SwiftUI

/// The colour band at the top of a note. The name is saved with the card, not
/// in the Markdown.
nonisolated enum CanvasNoteCover: String, CaseIterable, Sendable {
    case thread, dusk, field

    /// Nil also for a name from a newer Rafu.
    init?(card: CanvasCard) {
        guard let cover = card.noteCover.flatMap(CanvasNoteCover.init(rawValue:)) else {
            return nil
        }
        self = cover
    }

    var next: CanvasNoteCover {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }
}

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

// MARK: - The header

/// What is above the text, as a value, so both modes keep the same space.
struct CanvasNoteHeaderLook: Equatable {
    var cover: CanvasNoteCover?
    /// Only in the panel. The card shows the emoji in its title.
    var icon: String?
    var isCard = false

    static let none = CanvasNoteHeaderLook()

    var showsIcon: Bool { icon != nil }
    var coverHeight: CGFloat { cover == nil ? 0 : (isCard ? 5 : 60) }

    /// The space that the header needs above the normal top of the text. A
    /// note with no cover and no icon keeps its place.
    var space: CGFloat {
        guard !isCard else { return coverHeight }
        guard cover != nil || icon != nil else { return 0 }
        return coverHeight + Self.toolsHeight
            + (icon == nil ? 0 : Self.iconHeight + 2 - (cover == nil ? 0 : 18))
    }

    static let toolsHeight: CGFloat = 24
    static let iconHeight: CGFloat = 30
}

struct CanvasNoteHeaderActions {
    /// Nil: no cover.
    var setCover: (CanvasNoteCover?) -> Void = { _ in }
    /// The list of icons, at a place on the screen.
    var chooseIcon: (_ anchor: CGRect) -> Void = { _ in }

    func chooseIconAtPointer() { chooseIcon(CGRect(origin: NSEvent.mouseLocation, size: .zero)) }
}

struct CanvasNoteHeader: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motion
    let look: CanvasNoteHeaderLook
    let layout: CanvasNoteLayout
    let actions: CanvasNoteHeaderActions
    @State private var isOnCover = false
    @State private var isOnIcon = false
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover = look.cover {
                CanvasNoteCoverBand(cover: cover)
                    .frame(height: look.coverHeight)
                    .overlay(alignment: .bottomTrailing) { coverTools(cover) }
                    .onHover { isOnCover = $0 }
            }
            if !look.isCard, look.cover != nil || look.icon != nil { document }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }

    @ViewBuilder private func coverTools(_ cover: CanvasNoteCover) -> some View {
        if !look.isCard {
            HStack(spacing: 4) {
                CanvasNoteIconButton(name: "Change the cover", icon: .cover, isOnCover: true) {
                    actions.setCover(cover.next)
                }
                CanvasNoteIconButton(name: "Remove the cover", icon: .close, isOnCover: true) {
                    actions.setCover(nil)
                }
            }
            .padding(.trailing, 10).padding(.bottom, 8)
            .opacity(isOnCover ? 1 : 0)
            .animation(motion.once(RafuMotion.hoverIn), value: isOnCover)
        }
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                if look.icon == nil { CanvasNoteAddButtons(look: look, actions: actions) }
                if look.cover == nil { CanvasNoteAddButtons(look: look, actions: actions) }
            }
            .frame(height: CanvasNoteHeaderLook.toolsHeight)
            .opacity(isHovering ? 1 : 0)
            .animation(motion.once(RafuMotion.hoverIn), value: isHovering)
            .padding(.leading, -4)
            if let icon = look.icon {
                Button(action: actions.chooseIconAtPointer) {
                    Text(icon).font(.system(size: 24)).fixedSize()
                        .frame(height: 24).padding(3)
                        .background(
                            isOnIcon ? theme.palette.hover : .clear, in: .rect(cornerRadius: 8)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { isOnIcon = $0 }
                .help("Change the icon")
                .accessibilityLabel("Icon \(icon)")
                .accessibilityHint("Changes the icon")
                .padding(.leading, -3)
                .padding(.top, look.cover == nil ? 0 : -18)
            }
        }
        .padding(.top, layout.top)
        .padding(.leading, layout.leading)
        .frame(maxWidth: CanvasNoteLayout.maximumWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// "Add an icon" and "Add a cover", for what the note does not have.
struct CanvasNoteAddButtons: View {
    let look: CanvasNoteHeaderLook
    let actions: CanvasNoteHeaderActions

    var body: some View {
        HStack(spacing: 2) {
            if look.icon == nil {
                CanvasNoteIconButton(
                    name: "Add an icon", icon: .smile, action: actions.chooseIconAtPointer)
            }
            if look.cover == nil {
                CanvasNoteIconButton(name: "Add a cover", icon: .cover) {
                    actions.setCover(.thread)
                }
            }
        }
    }
}

/// The colours of a cover, from the theme.
struct CanvasNoteCoverBand: View {
    @Environment(\.rafuTheme) private var theme
    let cover: CanvasNoteCover

    var body: some View {
        let palette = theme.palette
        Canvas { context, size in
            let area = Path(CGRect(origin: .zero, size: size))
            switch cover {
            case .thread:
                let (start, end) = Self.line(110, size)
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: palette.accent, location: 0),
                            .init(color: palette.violet, location: 0.58),
                            .init(color: palette.info, location: 1),
                        ]), startPoint: start, endPoint: end))
                // A light line of 1 pt after each 9 pt, at 115 degrees.
                let angle = 115 * CGFloat.pi / 180
                let direction = CGVector(dx: sin(angle), dy: -cos(angle))
                let length = abs(size.width * direction.dx) + abs(size.height * direction.dy)
                var lines = Path()
                for step in stride(from: 9.5, to: length, by: 10) {
                    let offset = step - length / 2
                    let point = CGPoint(
                        x: size.width / 2 + direction.dx * offset,
                        y: size.height / 2 + direction.dy * offset)
                    let reach = size.width + size.height
                    lines.move(
                        to: CGPoint(
                            x: point.x - direction.dy * reach, y: point.y + direction.dx * reach))
                    lines.addLine(
                        to: CGPoint(
                            x: point.x + direction.dy * reach, y: point.y - direction.dx * reach))
                }
                context.stroke(lines, with: .color(.white.opacity(0.10)), lineWidth: 1)
            case .dusk:
                let (start, end) = Self.line(100, size)
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [palette.violet, palette.info]), startPoint: start,
                        endPoint: end))
                Self.glow(
                    palette.remoteIndicator, at: CGPoint(x: 0.85, y: 0),
                    radius: CGSize(width: 1.2, height: 1.6),
                    end: 0.60, context, size)
            case .field:
                let (start, end) = Self.line(100, size)
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [palette.accent, palette.warning]), startPoint: start,
                        endPoint: end))
                Self.glow(
                    palette.success, at: CGPoint(x: 0.1, y: 1),
                    radius: CGSize(width: 0.9, height: 1.8), end: 0.62, context, size)
            }
        }
        .accessibilityHidden(true)
    }

    /// The line of a CSS gradient at an angle.
    private static func line(_ degrees: CGFloat, _ size: CGSize) -> (CGPoint, CGPoint) {
        let angle = degrees * .pi / 180
        let direction = CGVector(dx: sin(angle), dy: -cos(angle))
        let half = (abs(size.width * direction.dx) + abs(size.height * direction.dy)) / 2
        return (
            CGPoint(
                x: size.width / 2 - direction.dx * half, y: size.height / 2 - direction.dy * half),
            CGPoint(
                x: size.width / 2 + direction.dx * half, y: size.height / 2 + direction.dy * half)
        )
    }

    /// An ellipse of light, as `radial-gradient(120% 160% at 85% 0%, …)`.
    private static func glow(
        _ color: Color, at place: CGPoint, radius: CGSize, end: CGFloat,
        _ context: GraphicsContext, _ size: CGSize
    ) {
        var context = context
        let width = radius.width * size.width
        let height = radius.height * size.height
        guard width > 0, height > 0 else { return }
        context.translateBy(x: place.x * size.width, y: place.y * size.height)
        context.scaleBy(x: 1, y: height / width)
        context.fill(
            Path(CGRect(x: -4 * width, y: -4 * width, width: 8 * width, height: 8 * width)),
            with: .radialGradient(
                Gradient(colors: [color, color.opacity(0)]), center: .zero, startRadius: 0,
                endRadius: width * end))
    }
}

// MARK: - The list of icons

struct CanvasNoteIconPicker: View {
    @Environment(\.rafuTheme) private var theme
    let pick: (String?) -> Void

    static let icons = ["🧵", "📌", "🗺️", "🧪", "🐛", "🚀", "📝", "💡", "🔒", "⚙️", "📦"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 2), count: 6), spacing: 2)
        {
            ForEach(Self.icons, id: \.self) { icon in
                CanvasNoteIconCell(name: "Icon \(icon)", action: { pick(icon) }) {
                    Text(icon).font(.system(size: 16))
                }
            }
            CanvasNoteIconCell(name: "No icon", action: { pick(nil) }) {
                Text("✕").font(.system(size: 13)).foregroundStyle(theme.palette.textSecondary)
            }
        }
        .padding(5)
        .fixedSize()
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Icons")
    }
}

private struct CanvasNoteIconCell<Label: View>: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let name: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .frame(width: 26, height: 26)
                .background(isHovering ? theme.palette.hover : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}
