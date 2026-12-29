import Foundation
import JSONRenderCore
import JSONRenderStandardCatalog
import JSONRenderSwiftUI

/// The words of a rich view, for Copy as text: only what the view shows now, in
/// the order of the view.
nonisolated struct ChatRichViewText {
    private let spec: Spec
    private let state: ChatRichValue
    private let sorts: [String: JRTableSort]
    private var lines: [String] = []

    static func text(title: String, spec: Spec, state: ChatRichValue, sorts: [String: JRTableSort])
        -> String
    {
        var text = ChatRichViewText(spec: spec, state: state, sorts: sorts)
        text.lines = [title]
        text.add(spec.root, scope: nil, depth: 0)
        return text.lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private init(spec: Spec, state: ChatRichValue, sorts: [String: JRTableSort]) {
        self.spec = spec
        self.state = state
        self.sorts = sorts
    }

    private mutating func add(_ id: String, scope: RepeatScope?, depth: Int) {
        guard depth <= ChatViewDepth.most, let element = spec.elements[id] else { return }
        let catalog = ChatRichCatalog.shared
        let resolved = ElementResolution.resolve(
            element: element, scope: scope, state: state, catalog: catalog)
        guard resolved.isVisible else { return }
        let props = Props(values: resolved.props)
        var rows: [RepeatScope]?
        if element.repeat != nil {
            rows =
                ElementResolution.repeatRows(
                    element: element, id: id, scope: scope, state: state,
                    itemFilter: resolved.itemFilter, limits: ChatRichCatalog.limits
                ).scopes
        }
        if element.type == "Table" {
            addTable(id, props: props, rows: rows)
            return
        }
        lines += Self.words(of: element.type, props)
        for row in rows ?? [] {
            for child in element.children ?? [] { add(child, scope: row, depth: depth + 1) }
        }
        if rows == nil {
            for child in element.children ?? [] { add(child, scope: scope, depth: depth + 1) }
        }
        for name in (element.slots ?? [:]).keys.sorted() where name != "tooltip" {
            for child in element.slots?[name] ?? [] { add(child, scope: scope, depth: depth + 1) }
        }
    }

    // MARK: Table

    private mutating func addTable(_ id: String, props: Props, rows scopes: [RepeatScope]?) {
        let columns = props.list("columns").compactMap { column -> (key: String, label: String)? in
            if let name = column.stringValue { return (name, name) }
            guard let key = column["key"]?.stringValue ?? column["label"]?.stringValue else {
                return nil
            }
            return (key, column["label"]?.stringValue ?? key)
        }
        lines.append(columns.map(\.label).joined(separator: " | "))
        var rows: [[String]] =
            scopes.map { $0.map { row in columns.map { Self.cell(row.item[$0.key]) } } }
            ?? props.list("rows").prefix(ChatRichCatalog.limits.maxRepeatRows).map { row in
                if let cells = row.arrayValue { return cells.map(Self.cell) }
                return columns.map { Self.cell(row[$0.key]) }
            }
        if let sort = sorts[id], let index = columns.firstIndex(where: { $0.key == sort.column }) {
            func cell(_ row: [String]) -> String { index < row.count ? row[index] : "" }
            rows = rows.enumerated().sorted { one, other in
                let result = cell(one.element).compare(cell(other.element), options: .numeric)
                if result == .orderedSame { return one.offset < other.offset }
                return (result == .orderedAscending) == sort.ascending
            }.map(\.element)
        }
        lines += rows.map { $0.joined(separator: " | ") }
        lines.append(props.text("caption"))
    }

    private static func cell(_ value: ChatRichValue?) -> String {
        switch value {
        case nil, .null?: ""
        case .array?, .object?: "—"
        case .some(let value): value.jsString
        }
    }

    // MARK: Other components

    private struct Props {
        let values: [String: ChatRichValue?]

        func value(_ name: String) -> ChatRichValue? { values[name] ?? nil }
        func list(_ name: String) -> [ChatRichValue] { value(name)?.arrayValue ?? [] }
        func text(_ name: String) -> String { cell(value(name)) }
    }

    /// The label of the selected entry of a list.
    private static func selected(_ list: String, _ value: String, _ props: Props) -> String? {
        let entries = props.list(list)
        let now = props.value(value) ?? .null
        return (entries.first { $0["value"] == now } ?? nil)?["label"]?.stringValue
    }

    private static func words(of type: String, _ props: Props) -> [String] {
        func joined(_ first: String, _ rest: String, _ separator: String = ": ") -> String {
            rest.isEmpty ? first : first + separator + rest
        }
        switch type {
        case "Heading", "Text", "Badge", "Markdown", "Code": return [props.text("text")]
        case "Card": return [props.text("title"), props.text("description")]
        case "Alert", "Callout":
            return [
                joined(
                    props.text("title"), props.text("message") + props.text("text"), ". ")
            ]
        case "Stat":
            let intent = GeneratedViewIntent(props.value("intent")?.stringValue)
            let delta = [props.text("delta"), intent.chatWord ?? ""].filter { !$0.isEmpty }
            let value = [props.text("value"), props.text("unit")].filter { !$0.isEmpty }
            return [
                "\(props.text("label")): \(value.joined(separator: " "))"
                    + (props.text("delta").isEmpty ? "" : " (\(delta.joined(separator: ", ")))")
            ]
        case "Progress", "Gauge":
            let most = props.value("max").map { cell($0) } ?? "100"
            let label = props.text("label").isEmpty ? "Progress" : props.text("label")
            return ["\(label): \(props.text("value")) of \(most)"]
        case "KeyValue":
            return props.list("items").map { "\(cell($0["key"])): \(cell($0["value"]))" }
        case "Timeline":
            return props.list("events").map { event in
                let word = GeneratedViewIntent(event["intent"]?.stringValue).chatWord
                let line =
                    joined(
                        "\(cell(event["time"])) \(cell(event["title"]))", cell(event["text"]), " - "
                    )
                return (line + (word.map { " (\($0))" } ?? "")).trimmingCharacters(in: .whitespaces)
            }
        case "Tabs":
            let names = props.list("tabs").compactMap { $0["label"]?.stringValue }
            guard let now = selected("tabs", "value", props) else { return [] }
            return ["Tab: \(now) (of \(names.joined(separator: ", ")))"]
        case "ButtonGroup":
            return selected("buttons", "selected", props).map { ["Shown: \($0)"] } ?? []
        case "ToggleGroup": return selected("items", "value", props).map { ["Shown: \($0)"] } ?? []
        case "Radio", "Select", "Input", "Textarea", "Slider":
            let value = props.text("value")
            return ["\(props.text("label")): \(value.isEmpty ? "(empty)" : value)"]
        case "Checkbox", "Switch":
            return [
                "\(props.text("label")): \(props.value("checked") == .bool(true) ? "yes" : "no")"
            ]
        case "Checklist":
            return props.list("items").map {
                "\($0["done"] == .bool(true) ? "Done" : "Not done"): \(cell($0["text"]))"
            }
        case "Link":
            return [joined(props.text("label"), props.text("href"))]
        case "FileLink": return [joined(props.text("label"), props.text("path"))]
        case "DiffSummary":
            return RafuDiffSummary.rows(props.list("files")).map {
                "\($0.path) +\($0.added) -\($0.removed)"
            }
        case let type where ChatRichViewText.charts[type] != nil: return [chart(type, props)]
        default: return []
        }
    }

    /// The names of the props that hold the label and the value of a point.
    private static let charts: [String: (label: String, value: String)] = [
        "BarChart": ("x", "y"), "LineChart": ("x", "y"), "AreaChart": ("x", "y"),
        "ScatterChart": ("x", "y"), "PieChart": ("label", "value"),
        "Waterfall": ("label", "value"), "Funnel": ("label", "value"),
        "Treemap": ("label", "value"),
    ]

    private static func chart(_ type: String, _ props: Props) -> String {
        let title = props.text("title").isEmpty ? "Chart" : props.text("title")
        guard let names = charts[type] else { return title }
        let label = props.text(names.label)
        let value = props.text(names.value)
        var rows = props.list("data").compactMap { row in
            row[value]?.numberValue.map { (cell(row[label]), $0) }
        }
        switch props.text("sort") {
        case "desc": rows.sort { $0.1 > $1.1 }
        case "asc": rows.sort { $0.1 < $1.1 }
        default: break
        }
        if let limit = props.value("limit")?.numberValue, limit >= 1, limit < 1_000 {
            rows = Array(rows.prefix(Int(limit)))
        }
        let unit = props.text("unit")
        return "\(title): "
            + rows.map { "\($0.0) \(cell(.number($0.1)))\(unit.isEmpty ? "" : " \(unit)")" }
            .joined(separator: ", ")
    }
}

/// One more than the rule of the tool, because the package counts from 0.
private nonisolated enum ChatViewDepth {
    static let most = ChatRichCatalog.limits.maxDepth + 1
}
