import AppKit

extension WorkspaceSession {
    /// The agents and cards of the board that the note `card` can link to.
    func canvasNoteTargets(board: CanvasBoardState, excluding card: CanvasCardID)
        -> [CanvasNoteMentionTarget]
    {
        board.cards.compactMap { item in
            guard item.id != card else { return nil }
            let program = canvasNoteProgram(of: item)
            let name =
                canvasSearchTerminalInfo(for: item)?.shownTitle
                ?? (program != nil && TerminalNaming.isAutomaticGroupName(item.title)
                    ? program?.displayName : nil)
                ?? CanvasCardPresentation.displayTitle(title: item.title, content: item.content)
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return CanvasNoteMentionTarget(
                id: item.id.rawValue, title: name, isAgent: program != nil,
                hint: program != nil ? "agent" : item.content.kindName.lowercased(),
                icon: program.map(CanvasNoteMenuItem.Icon.agent) ?? .drawn(.of(item.content)))
        }
    }

    /// The marks for links to agents in a note.
    func canvasNoteNodeIcons(board: CanvasBoardState) -> [UUID: ConductorCLIID] {
        board.cards.reduce(into: [:]) { icons, card in
            if let program = canvasNoteProgram(of: card) { icons[card.id.rawValue] = program }
        }
    }

    func canvasNoteProgram(of card: CanvasCard) -> ConductorCLIID? {
        guard case .terminal = card.content else { return nil }
        let name = canvasSearchTerminalInfo(for: card)?.providerName
        return ConductorCLIID.allCases.first { $0.displayName == name } ?? card.startedBy?.cli
    }
}

/// What the board has for a link of a note.
nonisolated enum CanvasNoteNode: Equatable, Sendable {
    case agent(ConductorCLIID)
    case card
    /// The card was deleted.
    case missing

    static let missingHelp = "This card is not on the board any more"

    func help(_ name: String) -> String {
        if case .missing = self { Self.missingHelp } else { "Go to \(name)" }
    }
}

/// The pill of a link in Edit mode. It looks as in Read mode
/// (`CanvasNoteMarkRenderer`).
enum CanvasNoteNodePill {
    static func attachment(
        _ name: String, _ node: CanvasNoteNode, _ style: CanvasNoteEditStyle,
        maximumWidth: CGFloat
    ) -> NSTextAttachment {
        let size = style.layout.body
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        // As in Read mode: the mark of the program takes the place of `@`.
        var mark: NSImage?
        if case .agent(let cli) = node { mark = CanvasNoteInlineText.mark(cli, size) }
        let words = NSAttributedString(
            string: mark == nil ? "@" + name : name,
            attributes: [
                .font: NSFont.systemFont(ofSize: size * 0.92, weight: .semibold),
                .foregroundColor: style.text, .paragraphStyle: line,
            ])
        let inset = CanvasNoteMark.inset(.node)
        let lead = mark.map { $0.size.width + 4 } ?? 0
        let text = words.size()
        let width = min(max(60, maximumWidth), ceil(text.width) + lead + 2 * inset + 2)
        let height = ceil(text.height) + 2
        let color = style.text
        let fill = style.elevated
        let edge = [style.accent, style.violet]
        let attachment = NSTextAttachment()
        // One point at each side stays free, so two pills do not touch.
        attachment.image = NSImage(
            size: NSSize(width: width + 2, height: height), flipped: true
        ) { _ in
            let box = CGRect(x: 1, y: 0, width: width, height: height).insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(
                roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
            fill.setFill()
            path.fill()
            if let context = NSGraphicsContext.current?.cgContext {
                context.saveGState()
                context.addPath(path.cgPath)
                context.setLineWidth(1)
                context.replacePathWithStrokedPath()
                context.clip()
                NSGradient(colors: edge)?.draw(in: box, angle: 45)
                context.restoreGState()
                if let mark {
                    let place = CGRect(
                        x: box.minX + inset, y: box.midY - mark.size.height / 2,
                        width: mark.size.width, height: mark.size.height)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    mark.draw(
                        in: place, from: .zero, operation: .sourceOver, fraction: 1,
                        respectFlipped: true, hints: nil)
                    color.setFill()
                    place.fill(using: .sourceAtop)
                    context.endTransparencyLayer()
                }
            }
            words.draw(
                in: CGRect(
                    x: box.minX + inset + lead, y: box.midY - text.height / 2,
                    width: box.width - 2 * inset - lead + 1, height: text.height))
            return true
        }
        attachment.bounds = CGRect(
            x: 0, y: -(height - size * 0.72) / 2, width: width + 2, height: height)
        return attachment
    }
}

extension CanvasNoteIcon {
    fileprivate static func of(_ content: CanvasCardContent) -> CanvasNoteIcon {
        switch content {
        case .terminal: .terminal
        case .web: .web
        case .frame: .frame
        case .mermaid: .diagram
        case .text: .text
        default: .card
        }
    }
}
