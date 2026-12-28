import Foundation

/// The slash menu and the menu of a block, as values: what they list, in the
/// order of the prototype (`docs/plans/look-and-feel/notes.html`), how the
/// filter works, and when the menu opens.
nonisolated struct CanvasNoteMenuItem: Equatable, Sendable, Identifiable {
    enum Action: Equatable, Sendable {
        case block(CanvasNoteBlockKind)
        /// Writes `@`, which opens the list of agents and cards.
        case mention
        case link(CanvasNoteMentionTarget)
        /// Opens the icon list or the cover gallery.
        case choose(CanvasNoteTools.Picker)
        case moveUp, moveDown, duplicate, delete
    }

    enum Icon: Equatable, Sendable {
        case drawn(CanvasNoteIcon)
        /// H1, H2, H3.
        case letters(String)
        /// The mark of an agent program.
        case agent(ConductorCLIID)
    }

    let group: String
    let title: String
    let icon: Icon
    /// The Markdown, the keys, or the kind of a link target.
    let hint: String
    let words: String
    let action: Action

    var id: String { group + "/" + title + "/" + hint + "/" + words }

    static let slash: [CanvasNoteMenuItem] = [
        block("Basic", .text, "Text", .drawn(.text), "", "text plain paragraph"),
        block("Basic", .heading1, "Heading 1", .letters("H1"), "#", "h1 heading title"),
        block("Basic", .heading2, "Heading 2", .letters("H2"), "##", "h2 heading"),
        block("Basic", .heading3, "Heading 3", .letters("H3"), "###", "h3 heading"),
        block("Basic", .quote, "Quote", .drawn(.quote), ">", "quote blockquote"),
        block(
            "Basic", .callout, "Callout", .drawn(.note), "> [!NOTE]",
            "callout note tip warning alert"),
        block("Basic", .code, "Code", .drawn(.code), "```", "code fence snippet"),
        block("Basic", .divider, "Divider", .drawn(.rule), "---", "divider rule line hr"),
        block("Lists", .task, "To-do list", .drawn(.task), "- [ ]", "todo task check list"),
        block("Lists", .bullets, "Bulleted list", .drawn(.bullets), "-", "bullets ul list"),
        block("Lists", .numbers, "Numbered list", .drawn(.numbers), "1.", "numbers ol list"),
        block("Media", .image, "Image", .drawn(.image), "![]()", "image picture photo screenshot"),
        block("Media", .table, "Table", .drawn(.table), "| |", "table grid"),
        block(
            "Rafu", .diagram, "Diagram", .drawn(.diagram), "```mermaid",
            "diagram mermaid flowchart"),
        CanvasNoteMenuItem(
            group: "Rafu", title: "Link to an agent or card", icon: .drawn(.mention), hint: "@",
            words: "link agent card mention board at", action: .mention),
        CanvasNoteMenuItem(
            group: "Note", title: "Icon", icon: .drawn(.smile), hint: "",
            words: "icon emoji symbol", action: .choose(.icons)),
        CanvasNoteMenuItem(
            group: "Note", title: "Cover", icon: .drawn(.cover), hint: "",
            words: "cover banner image top", action: .choose(.covers)),
    ]

    /// For a window where covers and icons are off.
    private var isOfHeader: Bool { if case .choose = action { true } else { false } }

    private static func block(
        _ group: String, _ kind: CanvasNoteBlockKind, _ title: String, _ icon: Icon,
        _ hint: String, _ words: String
    ) -> CanvasNoteMenuItem {
        CanvasNoteMenuItem(
            group: group, title: title, icon: icon, hint: hint, words: words,
            action: .block(kind))
    }

    /// The menu of a block: "Turn into" for a block with text, then the rest.
    static func block(_ kind: CanvasNoteOutline.Kind) -> [CanvasNoteMenuItem] {
        var items: [CanvasNoteMenuItem] = []
        if CanvasNoteBlockEdits.canTurn(kind) {
            items = slash.compactMap { item in
                guard case .block(let target) = item.action,
                    CanvasNoteBlockEdits.turnTargets.contains(target), !target.makes(kind)
                else { return nil }
                return CanvasNoteMenuItem(
                    group: "Turn into", title: item.title, icon: item.icon, hint: item.hint,
                    words: item.words, action: item.action)
            }
        }
        func own(_ title: String, _ icon: CanvasNoteIcon, _ hint: String, _ action: Action) {
            items.append(
                CanvasNoteMenuItem(
                    group: "Block", title: title, icon: .drawn(icon), hint: hint, words: "",
                    action: action))
        }
        own("Move up", .up, "⌥↑", .moveUp)
        own("Move down", .down, "⌥↓", .moveDown)
        own("Duplicate", .duplicate, "", .duplicate)
        own("Delete", .delete, "", .delete)
        return items
    }

    /// An entry with a word that starts with the filter comes before one that
    /// only contains it.
    static func filtered(_ query: String, hasHeader: Bool = true) -> [CanvasNoteMenuItem] {
        let query = query.lowercased()
        let slash = hasHeader ? slash : slash.filter { !$0.isOfHeader }
        guard !query.isEmpty else { return slash }
        let found = slash.filter { ($0.title + " " + $0.words).lowercased().contains(query) }
        let starts = found.filter {
            (" " + $0.title + " " + $0.words).lowercased().contains(" " + query)
        }
        return starts.isEmpty ? found : starts
    }

    static func mentions(_ targets: [CanvasNoteMentionTarget], _ query: String)
        -> [CanvasNoteMenuItem]
    {
        let query = query.lowercased()
        return targets.filter { query.isEmpty || $0.title.lowercased().contains(query) }
            .sorted { $0.isAgent && !$1.isAgent }
            .map {
                CanvasNoteMenuItem(
                    group: $0.isAgent ? "Agents" : "Board items", title: $0.title,
                    icon: $0.icon, hint: $0.hint, words: $0.id.uuidString,
                    action: .link($0))
            }
    }
}

nonisolated extension CanvasNoteBlockKind {
    fileprivate func makes(_ kind: CanvasNoteOutline.Kind) -> Bool {
        switch (self, kind) {
        case (.text, .paragraph), (.heading1, .heading(1)), (.heading2, .heading(2)),
            (.heading3, .heading(3)), (.quote, .quote), (.callout, .callout), (.task, .task),
            (.bullets, .bullet), (.numbers, .ordered):
            true
        default: false
        }
    }
}

/// An agent or a card of the board that a note can link to.
nonisolated struct CanvasNoteMentionTarget: Equatable, Sendable {
    let id: UUID
    let title: String
    let isAgent: Bool
    let hint: String
    let icon: CanvasNoteMenuItem.Icon

    static let scheme = "rafu"

    /// `[@Codex](rafu://node/…)`: a normal Markdown link.
    var markdown: String {
        let label = title.filter { !"[]()\n\r".contains($0) }
        return "[@\(label)](\(Self.scheme)://node/\(id.uuidString.lowercased()))"
    }

    static func node(of url: URL) -> UUID? {
        guard url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "node" else {
            return nil
        }
        return UUID(uuidString: url.lastPathComponent)
    }
}

/// `/he` or `@co` before the caret.
nonisolated struct CanvasNoteTrigger: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case slash, mention }

    static let maximumQuery = 18

    let kind: Kind
    /// The sign and the filter text.
    let range: NSRange
    let query: String

    /// The sign must be the first of its line or come after a space. A second
    /// slash, a space or a long word means that it is a path or plain text.
    /// Code has no menu.
    static func find(in source: String, caret: Int) -> CanvasNoteTrigger? {
        let text = source as NSString
        guard caret > 0, caret <= text.length else { return nil }
        var start = caret - 1
        while start >= 0, caret - start <= maximumQuery + 1 {
            let unit = text.character(at: start)
            if unit == 47 || unit == 64 { break }
            guard let scalar = Unicode.Scalar(unit),
                !CharacterSet.whitespacesAndNewlines.contains(scalar)
            else { return nil }
            start -= 1
        }
        guard start >= 0, caret - start <= maximumQuery + 1 else { return nil }
        let sign = text.character(at: start)
        guard sign == 47 || sign == 64 else { return nil }
        if start > 0 {
            guard let before = Unicode.Scalar(text.character(at: start - 1)),
                CharacterSet.whitespacesAndNewlines.contains(before)
            else { return nil }
        }
        guard !isInCode(text, start) else { return nil }
        return CanvasNoteTrigger(
            kind: sign == 47 ? .slash : .mention,
            range: NSRange(location: start, length: caret - start),
            query: text.substring(with: NSRange(location: start + 1, length: caret - start - 1)))
    }

    private static func isInCode(_ text: NSString, _ offset: Int) -> Bool {
        let units = Array((text as String).utf16)
        let lines = CanvasNoteMarkdown.lines(in: units)
        guard let index = lines.firstIndex(where: { offset < $0.end }) else { return false }
        return CanvasNoteMarkdown.fenceRoles(in: units, lines: lines)[index] != .none
    }
}
