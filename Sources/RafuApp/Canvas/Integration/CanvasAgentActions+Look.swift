import Foundation
import RafuCore

/// `node_update`: the title and the place of a node, and the look of a note.
extension CanvasAgentActions {
    private enum Icon {
        case emoji(String)
        case symbol(String)
        case none
    }

    static func nodeUpdate(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        // Everything is checked before the first change.
        let cover = try await cover(call, caller: caller)
        let icon = try icon(call)
        let card = try findCard(call.nodeID, in: board)
        if cover != nil || icon != nil {
            guard case .note = card.content else {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: cover != nil ? "cover" : "icon", reason: "only a note has it")
            }
        }
        var text: String?
        if let icon {
            text = try titleText(icon, card: card, caller: caller)
        }
        try board.edit { document in
            guard let index = document.cards.firstIndex(where: { $0.id == card.id }) else {
                return
            }
            if let title = call.title { document.cards[index].title = title }
            if let x = call.x { document.cards[index].rect.x = x }
            if let y = call.y { document.cards[index].rect.y = y }
            if let width = call.width { document.cards[index].rect.width = width }
            if let height = call.height { document.cards[index].rect.height = height }
            guard document.cards[index].rect.isValid else {
                throw CanvasAgentToolError.invalidArgument("width")
            }
            if let cover { document.cards[index].noteCover = cover?.value }
            switch icon {
            case .symbol(let name): document.cards[index].noteIcon = name
            case .some(.none): document.cards[index].noteIcon = nil
            // The emoji is in the title, and it wins.
            case .emoji, nil: break
            }
        }
        if let text { try write(text, in: card, caller: caller) }
        board.select([card.id])
        return ok("Updated \"\(call.title ?? card.title)\".", node: card.id)
    }

    // MARK: Values

    /// Nil: the call has no cover. `.some(nil)`: remove it.
    private static func cover(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async throws
        -> CanvasNoteCoverChoice??
    {
        guard let value = call.cover else { return nil }
        if value == CanvasAgentNoteLook.none { return .some(nil) }
        if CanvasAgentNoteLook.covers.contains(value), let cover = CanvasNoteCover(rawValue: value)
        {
            return .drawn(cover)
        }
        let help =
            "use \(CanvasAgentNoteLook.covers.joined(separator: ", ")), the workspace path of a picture, or none"
        guard let root = caller.session.rootURL,
            let path = CanvasAgentPaths.normalizedRelative(value, allowRoot: false),
            CanvasDroppedFileKind.isImage(URL(filePath: path)),
            let checked = try? await workspaceFile(path, root: root),
            let picture = CanvasNoteCoverChoice(file: checked)
        else { throw CanvasAgentToolError.invalidArgumentReason(key: "cover", reason: help) }
        return picture
    }

    private static func icon(_ call: CanvasAgentToolCall) throws -> Icon? {
        guard let value = call.icon else { return nil }
        if value == CanvasAgentNoteLook.none { return Icon.none }
        if AgentProfileIcon.isSingleEmoji(value) { return .emoji(value) }
        guard AgentProfileIcon.isSymbolName(value),
            AgentProfileSymbolAvailability.isAvailable(value)
        else {
            throw CanvasAgentToolError.invalidArgumentReason(
                key: "icon", reason: "use the name of an SF Symbol, one emoji, or none")
        }
        return .symbol(value)
    }

    // MARK: The title line

    /// The note with the emoji of its title set or removed. Nil when the text
    /// stays as it is.
    private static func titleText(_ icon: Icon, card: CanvasCard, caller: CanvasAgentCaller) throws
        -> String?
    {
        let text = try noteText(card, board: caller.board)
        let emoji: String? = if case .emoji(let value) = icon { value } else { nil }
        guard emoji != nil || CanvasNoteTitleIcon.find(inNote: text) != nil,
            let change = CanvasNoteTitleIcon.set(
                emoji, in: text, title: card.title, selection: NSRange(location: 0, length: 0))
        else { return nil }
        let new = (text as NSString).replacingCharacters(in: change.range, with: change.replacement)
        guard new != text else { return nil }
        guard new.utf8.count <= CanvasLimits.noteBytes else {
            throw CanvasAgentToolError.noteTooLarge
        }
        if let buffer = caller.session.canvasResources[caller.board.id]?.note(for: card),
            buffer.model.isEditing || buffer.textView.hasMarkedText()
        {
            throw CanvasAgentRefusal(
                message:
                    "The user is typing in this note, so nothing changed. Call node_update again later."
            )
        }
        return new
    }

    private static func write(_ text: String, in card: CanvasCard, caller: CanvasAgentCaller) throws
    {
        let board = caller.board
        guard let buffer = caller.session.canvasResources[board.id]?.note(for: card) else {
            try board.edit { document in
                guard let index = document.cards.firstIndex(where: { $0.id == card.id }) else {
                    return
                }
                document.cards[index].content = .note(snapshot: text)
            }
            return
        }
        guard buffer.agentChanges.write(text, by: noteAgent(caller)) else {
            throw CanvasAgentToolError.noteTooLarge
        }
        buffer.model.refreshTitleIcon()
        if let mark = buffer.agentChanges.mark { board.noteAgentText(in: card.id, mark: mark.id) }
    }
}
