import Foundation
import JSONRenderCore
import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import RafuCore

/// A spec in which each control has a place in the state of the view.
///
/// A control with no `$bindState` keeps its value in its SwiftUI view, and that
/// value goes when the row scrolls away. Here each such control gets a place
/// below `controls`, so its value stays, Reset can set it back, and Copy as text
/// can read it.
nonisolated struct ChatRichSpec: Equatable, Sendable {
    static let controls = "rafu-controls"

    let spec: Spec
    /// As the agent gave it, for the spec text.
    let original: Spec

    init(_ original: Spec) {
        self.original = original
        var spec = original
        var state = original.state?.objectValue ?? [:]
        // The agent cannot fill the place of Rafu.
        state[Self.controls] = nil
        var values: [String: ChatRichValue] = [:]
        let repeated = Self.repeated(in: original)
        for (id, element) in original.elements where !repeated.contains(id) {
            guard let prop = Self.valueProp[element.type] else { continue }
            if case .object? = element.props[prop] { continue }
            if case .array? = element.props[prop] { continue }
            values[id] = Self.start(of: element, prop: prop) ?? .null
            spec.elements[id]?.props[prop] = .object([
                "$bindState": .string(
                    JSONPointer(tokens: [Self.controls, id]).description)
            ])
        }
        if !values.isEmpty { state[Self.controls] = .object(values) }
        spec.state = .object(state)
        self.spec = spec
    }

    private static let valueProp = [
        "Tabs": "value", "ButtonGroup": "selected", "ToggleGroup": "value", "Radio": "value",
        "Select": "value", "Input": "value", "Textarea": "value", "Checkbox": "checked",
        "Switch": "checked", "Toggle": "pressed", "Slider": "value", "Pagination": "page",
    ]

    /// What the control shows before the user touches it.
    private static func start(of element: UIElement, prop: String) -> ChatRichValue? {
        func first(_ list: String) -> ChatRichValue? { element.props[list]?[0]?["value"] }
        switch element.type {
        case "Tabs": return element.props["defaultValue"] ?? first("tabs")
        case "ButtonGroup": return element.props[prop] ?? first("buttons")
        case "Pagination": return element.props[prop] ?? 1
        default: return element.props[prop]
        }
    }

    /// The elements below a repeat: one place in the state is not sufficient for
    /// all rows.
    private static func repeated(in spec: Spec) -> Set<String> {
        var found: Set<String> = []
        var open = spec.elements.values.filter { $0.repeat != nil }.flatMap { $0.children ?? [] }
        while let id = open.popLast() {
            guard found.insert(id).inserted, let element = spec.elements[id] else { continue }
            open += (element.children ?? []) + (element.slots ?? [:]).values.joined()
        }
        return found
    }

    // MARK: Facts about the spec

    /// A table, tabs, a chart or four columns need more width.
    var isWide: Bool {
        original.elements.values.contains { element in
            if element.type == "Grid" { return (element.props["columns"]?.numberValue ?? 1) > 3 }
            return Self.wideTypes.contains(element.type)
        }
    }

    private static let wideTypes: Set = [
        "Table", "Tabs", "BarChart", "LineChart", "AreaChart", "ComboChart", "Heatmap",
    ]

    /// The view asks for an answer.
    var hasForm: Bool { original.elements.values.contains(where: Self.makesDraft) }

    static func makesDraft(_ element: UIElement) -> Bool {
        (element.on ?? [:]).values.joined().contains {
            $0.action == ChatRichCatalog.draftAnswer
        }
    }

    /// The spec as the agent gave it, with line breaks.
    var sourceText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(original)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// One rich view at one place of one window: what it draws, and what the user
/// chose in it. The values live in memory only.
@Observable @MainActor
final class ChatRichViewModel {
    let render: RenderModel
    @ObservationIgnored let host: ChatRichViewHost
    private(set) var view: ChatRichView
    /// Rises with Reset, so that a chart also forgets its table.
    private(set) var resetCount = 0
    /// The sort of each table, by its element.
    @ObservationIgnored var sorts: [String: JRTableSort] = [:]

    init(_ view: ChatRichView) {
        self.view = view
        host = ChatRichViewHost()
        render = RenderModel(
            spec: view.spec.spec, catalog: ChatRichCatalog.shared, host: host,
            limits: ChatRichCatalog.limits)
    }

    /// Shows a newer state. A value that the user changed stays: a value of the
    /// state changes only when the agent changed its start value.
    func show(_ new: ChatRichView) {
        guard new != view else { return }
        let old = view.spec.spec.state?.objectValue ?? [:]
        view = new
        guard new.spec.spec != render.spec else { return }
        let start = new.spec.spec.state?.objectValue ?? [:]
        render.update(spec: new.spec.spec)
        for key in Set(old.keys).union(start.keys) where old[key] != start[key] {
            if key == ChatRichSpec.controls {
                let oldValues = old[key]?.objectValue ?? [:]
                let values = start[key]?.objectValue ?? [:]
                if render.stateSnapshot.state[key] == nil {
                    render.write(JSONPointer(tokens: [key]), .object([:]))
                }
                for id in values.keys where oldValues[id] != values[id] {
                    render.write(JSONPointer(tokens: [key, id]), values[id] ?? .null)
                }
            } else {
                render.write(JSONPointer(tokens: [key]), start[key] ?? .null)
            }
        }
    }

    /// The start state of the newest spec.
    func reset() {
        sorts = [:]
        let start = view.spec.spec.state?.objectValue ?? [:]
        for key in Set((render.stateSnapshot.state.objectValue ?? [:]).keys).union(start.keys) {
            render.write(JSONPointer(tokens: [key]), start[key] ?? .null)
        }
        resetCount += 1
    }

    /// What the view shows now, in words.
    var plainText: String {
        ChatRichViewText.text(
            title: view.envelope.title, spec: render.spec, state: render.stateSnapshot.state,
            sorts: sorts)
    }
}

/// The models of the rich views in each window. A row that scrolls away finds
/// its model again, and a second window has its own.
@MainActor
final class ChatRichViewModels {
    static let shared = ChatRichViewModels()

    /// One reply can show the same view two times.
    struct Key: Hashable {
        let reference: ChatRichReference
        let row: ChatRow.ID
        let part: Int
    }

    private struct Entry {
        weak var board: CanvasBoardState?
        var models: [Key: ChatRichViewModel] = [:]
        /// The oldest use first.
        var order: [Key] = []
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    /// For one window. More than the views that one terminal can have.
    static let limit = 60

    /// Cheap when the model exists, so a body can call it.
    func model(for key: Key, view: ChatRichView, on board: CanvasBoardState) -> ChatRichViewModel {
        let id = ObjectIdentifier(board)
        // The address of a board that is gone can come back.
        if let entry = entries[id], entry.board !== board { entries[id] = nil }
        if let model = entries[id]?.models[key] { return model }
        entries = entries.filter { $0.value.board != nil }
        var entry = entries[id] ?? Entry(board: board)
        let model = ChatRichViewModel(view)
        entry.models[key] = model
        entry.order.append(key)
        if entry.order.count > Self.limit { entry.models[entry.order.removeFirst()] = nil }
        entries[id] = entry
        return model
    }
}
