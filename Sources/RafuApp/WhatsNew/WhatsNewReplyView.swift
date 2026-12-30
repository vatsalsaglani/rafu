import Foundation
import RafuCore

/// The rich view in the sample chat of the page "Views in replies". It is only
/// in memory: no agent made it, and Rafu saves no copy.
@MainActor
enum WhatsNewReplyView {
    private static let name = "tests-22222"
    private static let title = "Test time of the pill, in seconds"

    static let reply = """
        All tests of the pill are good. The pictures use most of the time.

        ```rafu
        view tint: \(title)
        \(name)
        ```
        """

    /// Gives the copy to the row that names it, so that the row reads no file.
    static func show(at place: ChatViewPlace, session: String, in views: ChatRichViews = .shared) {
        guard let view = try? view(at: place, session: session) else { return }
        views.source(for: .init(place: place, session: session, name: view.envelope.name))
            .show(.view(view))
    }

    /// Through the same checks as the view of an agent.
    static func view(at place: ChatViewPlace, session: String) throws -> ChatRichView {
        let checked = try ChatRichCatalog.check(spec)
        let date = 789_000_000.0
        let copy: [String: Any] = [
            "name": name, "board": place.board.uuidString, "card": place.card.uuidString,
            "session": session, "title": title, "catalogVersion": ChatRichCatalog.version,
            "revision": 1, "createdAt": date, "changedAt": date, "spec": checked.text,
        ]
        let envelope = try JSONDecoder().decode(
            ChatViewEnvelope.self, from: JSONSerialization.data(withJSONObject: copy))
        return ChatRichView(envelope: envelope, isOpen: false, spec: ChatRichSpec(checked.spec))
    }

    /// Small: the chat of the sample window has about 170 pt for its rows.
    private static let spec = #"""
        {"root": "root", "state": {"step": "Commit the change"}, "elements": {
          "root": {"type": "Grid", "props": {"columns": 2, "gap": "lg"},
            "children": ["chart", "next"]},
          "chart": {"type": "BarChart", "props": {"height": "compact", "data": [
              {"part": "Layout", "seconds": 9}, {"part": "Keyboard", "seconds": 14},
              {"part": "Pictures", "seconds": 25}],
            "x": "part", "y": "seconds", "orientation": "horizontal"}, "children": []},
          "next": {"type": "Stack", "props": {"gap": "sm"}, "children": ["step", "use"]},
          "step": {"type": "Radio", "props": {"label": "Next step", "name": "step",
            "options": ["Commit the change", "Test on a small window"],
            "value": {"$bindState": "/step"}}, "children": []},
          "use": {"type": "Button", "props": {"label": "Use this answer", "variant": "primary"},
            "children": [], "on": {"press": {"action": "draft_answer", "params": {"fields": [
              {"label": "Next step", "value": {"$state": "/step"}}]}}}}
        }}
        """#
}
