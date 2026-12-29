import Foundation
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore

/// What a spec must obey in a reply, in addition to the rules of the package.
///
/// The purpose: a view does nothing before a press of the user, it cannot ask
/// for a secret, it cannot look like a question of Rafu, and a small spec cannot
/// become a very large view.
nonisolated enum ChatRichRules {
    /// The events that are a press of the user. `change`, `focus` and `blur`
    /// also come from typing and from a move of the keyboard focus.
    static let pressEvents: Set<String> = ["press", "select"]
    static let actionsPerEvent = 8
    /// The elements that one view can draw, with each repeat counted as full.
    static let drawnElements = 4_000
    /// The text of all props after the expressions have their values.
    static let resolvedBytes = 256 * 1_024

    static func issues(_ spec: Spec, _ state: ChatRichValue?) -> [SpecIssue] {
        spec.elements.keys.sorted().flatMap { id in
            spec.elements[id].map { issues($0, id: id) } ?? []
        }
    }

    private static func issue(_ id: String, _ text: String) -> SpecIssue {
        SpecIssue(
            severity: .error, code: .customRule, message: "Element \"\(id)\": \(text)",
            elementKey: id)
    }

    // MARK: Elements

    private static func issues(_ element: UIElement, id: String) -> [SpecIssue] {
        var issues: [SpecIssue] = []
        if element.type == "Input", let type = element.props["type"], type != .null {
            switch type.stringValue {
            case "password":
                issues.append(issue(id, "a view in a reply cannot ask for a password."))
            // An expression can become `password` later.
            case nil: issues.append(issue(id, "\"type\" must be a fixed word in a reply."))
            default: break
            }
        }
        if element.type == "Avatar", element.props["src"] ?? .null != .null {
            issues.append(
                issue(id, "a view in a reply loads no picture, so \"src\" is not available."))
        }
        // A state change of the agent would run it with no press.
        if element.watch?.isEmpty == false {
            issues.append(
                issue(
                    id, "\"watch\" is not available in a reply. An action runs only after a press.")
            )
        }
        for event in (element.on ?? [:]).keys.sorted() {
            issues += self.issues(element.on?[event] ?? [], event: event, id: id)
        }
        return issues
    }

    // MARK: Actions

    private static func issues(_ bindings: [ActionBinding], event: String, id: String)
        -> [SpecIssue]
    {
        var issues: [SpecIssue] = []
        if bindings.count > actionsPerEvent {
            issues.append(issue(id, "one event runs at most \(actionsPerEvent) actions."))
        }
        if bindings.count(where: { ChatRichCatalog.hostActions.contains($0.action) }) > 1 {
            issues.append(
                issue(id, "one press does at most one \"open_file\" or \"draft_answer\"."))
        }
        for binding in bindings {
            issues += self.issues(binding.action, params: binding.params, event: event, id: id)
            if binding.confirm != nil {
                issues.append(
                    issue(id, "\"confirm\" is not available in a reply (it opens above the chat)."))
            }
            switch binding.onSuccess {
            case .navigate: issues.append(issue(id, "\"navigate\" is not available in a reply."))
            case .action(let name, _): issues += followUp(name, id: id)
            case .set, nil: break
            }
            if case .action(let name, _) = binding.onError { issues += followUp(name, id: id) }
        }
        return issues
    }

    /// The action after another one. It changes the state only.
    private static func followUp(_ name: String, id: String) -> [SpecIssue] {
        if ChatRichCatalog.stateActions.contains(name) { return [] }
        if ChatRichCatalog.hostActions.contains(name) {
            return [issue(id, "\"\(name)\" runs only from a press, not after another action.")]
        }
        return [refused(name, id: id)]
    }

    private static func refused(_ name: String, id: String) -> SpecIssue {
        switch name {
        case "focus_node":
            issue(id, "the action \"focus_node\" is not available in a reply (it moves the board).")
        case "open_url":
            issue(
                id,
                "the action \"open_url\" is not available in a reply (use a Link, or a link in the text)."
            )
        default:
            SpecIssue(
                severity: .error, code: .customRule,
                message: "Element \"\(id)\" names the unknown action \"\(name)\".", elementKey: id)
        }
    }

    private static func issues(
        _ name: String, params: [String: ChatRichValue]?, event: String, id: String
    ) -> [SpecIssue] {
        if ChatRichCatalog.stateActions.contains(name) { return [] }
        guard ChatRichCatalog.hostActions.contains(name) else { return [refused(name, id: id)] }
        var issues: [SpecIssue] = []
        if !pressEvents.contains(event) {
            issues.append(issue(id, "\"\(name)\" runs only from \"press\" or \"select\"."))
        }
        if name == ChatRichCatalog.openFile, params?["path"] == nil {
            issues.append(issue(id, "open_file needs a \"path\"."))
        }
        if name == ChatRichCatalog.draftAnswer, !isDraft(params?["fields"]) {
            issues.append(
                issue(
                    id,
                    "draft_answer needs \"fields\": \(ChatAnswerDraft.fieldCount.lowerBound) to \(ChatAnswerDraft.fieldCount.upperBound) items of {label, value}; a label is one line of at most \(ChatAnswerDraft.labelBytes) bytes with no @name."
                ))
        }
        return issues
    }

    /// A label is fixed text, so the check of now is also good at the press.
    private static func isDraft(_ fields: ChatRichValue?) -> Bool {
        guard case .array(let fields)? = fields, ChatAnswerDraft.fieldCount.contains(fields.count)
        else { return false }
        return fields.allSatisfy { field in
            guard case .object(let members) = field, members["value"] != nil,
                case .string(let label)? = members["label"]
            else { return false }
            return ChatAnswerDraft.isValidLabel(label)
        }
    }

    // MARK: Size

    /// For a spec that has no cycle.
    static func sizeIssues(_ spec: Spec, catalog: Catalog) -> [SpecIssue] {
        guard let bytes = textBytes(spec, catalog: catalog) else {
            return [
                SpecIssue(
                    severity: .error, code: .specTooLarge,
                    message:
                        "The view would draw more than \(resolvedBytes / 1_024) KiB of text. Use fewer templates and shared values."
                )
            ]
        }
        guard drawnCount(spec, textBytes: bytes) <= drawnElements else {
            return [
                SpecIssue(
                    severity: .error, code: .tooManyElements,
                    message:
                        "The view would draw more than \(drawnElements) parts. Use fewer repeated or shared elements."
                )
            ]
        }
        return []
    }

    /// An element can be the child of many others, and a repeat can be in a
    /// repeat, so 80 elements can draw millions. A long text counts as many.
    private static func drawnCount(_ spec: Spec, textBytes: [String: Int]) -> Int {
        var known: [String: Int] = [:]
        let most = drawnElements + 1
        func count(_ id: String) -> Int {
            if let known = known[id] { return known }
            guard let element = spec.elements[id] else { return 0 }
            var children = 0
            for child in element.children ?? [] { children = min(most, children + count(child)) }
            if element.repeat != nil { children = min(most, children * ChatViewLimits.repeatRows) }
            for child in (element.slots ?? [:]).values.joined() {
                children = min(most, children + count(child))
            }
            let total = min(most, max(1, (textBytes[id] ?? 0) / 256) + children)
            known[id] = total
            return total
        }
        return count(spec.root)
    }

    /// The text of each element after the expressions have their values. A
    /// template can name one long value many times. Nil: more than the limit.
    private static func textBytes(_ spec: Spec, catalog: Catalog) -> [String: Int]? {
        let state = spec.state ?? .object([:])
        let stateBytes = GeneratedViewStatePersistence.canonicalText(state)?.utf8.count ?? 0
        var result: [String: Int] = [:]
        var total = 0
        for (id, element) in spec.elements {
            // Before the work: the worst case of the templates.
            let references = element.props.values.reduce(0) { $0 + references(in: $1) }
            guard references * stateBytes <= 32 * resolvedBytes else { return nil }
            let props = ElementResolution.resolve(
                element: element, scope: nil, state: state, catalog: catalog
            ).props
            let bytes = props.values.reduce(0) { $0 + size($1) }
            result[id] = bytes
            total += bytes
            guard total <= resolvedBytes else { return nil }
        }
        return result
    }

    private static func references(in value: ChatRichValue) -> Int {
        switch value {
        case .string(let text): text.components(separatedBy: "${").count - 1
        case .array(let items): items.reduce(0) { $0 + references(in: $1) }
        case .object(let members): members.values.reduce(0) { $0 + references(in: $1) }
        default: 0
        }
    }

    private static func size(_ value: ChatRichValue?) -> Int {
        switch value {
        case .string(let text)?: text.utf8.count + 4
        case .array(let items)?: items.reduce(2) { $0 + size($1) }
        case .object(let members)?: members.values.reduce(2) { $0 + size($1) }
        default: 4
        }
    }
}
