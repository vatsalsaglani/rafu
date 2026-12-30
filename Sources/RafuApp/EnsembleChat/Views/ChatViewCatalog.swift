import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI
import os

/// The components that a view in a chat reply can use: one for each kind, and
/// nothing more. It is apart from `RafuCatalog`, the catalog of the board: it
/// has no action, no function, no directive and no component that loads an image.
nonisolated enum ChatViewCatalog {
    static let shared: Catalog = build()

    private static let entries: [RafuCatalog.Entry] = [
        RafuCatalog.component(ChatFactsView.self),
        RafuCatalog.component(ChatTestResultView.self),
        RafuCatalog.component(ChatStepsView.self),
        RafuCatalog.component(ChatFilesView.self),
        RafuCatalog.component(ChatComparisonView.self),
        RafuCatalog.component(ChatBarChartView.self),
        RafuCatalog.component(ChatTimelineView.self),
        RafuCatalog.component(ChatChoiceView.self),
        RafuCatalog.component(ChatLinksView.self),
    ]

    /// The kinds that this catalog draws: all but the rich view and the files.
    static let kinds = ChatViewKind.allCases.filter { $0 != .view && $0 != .show }

    static func componentName(of kind: ChatViewKind) -> String {
        switch kind {
        case .facts: ChatFactsView.definition.name
        case .tests: ChatTestResultView.definition.name
        case .steps: ChatStepsView.definition.name
        case .files: ChatFilesView.definition.name
        case .compare: ChatComparisonView.definition.name
        case .chart: ChatBarChartView.definition.name
        case .timeline: ChatTimelineView.definition.name
        case .choice: ChatChoiceView.definition.name
        case .link: ChatLinksView.definition.name
        // Not in this catalog. `ChatViewBlockView` never asks for them.
        case .show: "ChatSharedFiles"
        case .view: "ChatRichView"
        }
    }

    static func buildThrowing() throws(CatalogError) -> Catalog {
        var catalog = Catalog()
        for entry in entries { try entry(&catalog) }
        return catalog
    }

    /// A failure is a programming error that a test catches. A release build
    /// then draws a calm "cannot show" line in the place of each view.
    private static func build() -> Catalog {
        do {
            return try buildThrowing()
        } catch {
            Logger(subsystem: "dev.vatsalsaglani.rafu", category: "ChatViewCatalog")
                .error("The catalog of the views in replies could not be built.")
            assertionFailure("ChatViewCatalog.build failed: \(error)")
            return Catalog()
        }
    }

    /// What `JSONRenderView` draws for one block. The host does nothing.
    @MainActor
    static func renderModel(for block: ChatViewBlock, catalog: Catalog = shared) -> RenderModel {
        RenderModel(
            spec: ChatViewSpec.make(block), catalog: catalog, host: NoopActionHost(),
            limits: ChatViewSpec.limits)
    }
}

/// One row of a component, read from the props of the spec.
nonisolated struct ChatViewRow {
    private let members: [String: JSONRenderCore.JSONValue]

    static func rows(_ values: [JSONRenderCore.JSONValue]) -> [ChatViewRow] {
        values.compactMap { value in
            guard case .object(let members) = value else { return nil }
            return ChatViewRow(members: members)
        }
    }

    /// Nil when the agent did not write this cell.
    func text(_ key: String) -> String? { members[key]?.stringValue }
    func text(_ key: String, or other: String) -> String { text(key) ?? other }
    func number(_ key: String) -> Double? { members[key]?.numberValue }
    func isTrue(_ key: String) -> Bool { members[key] == .bool(true) }
    func texts(_ key: String) -> [String] {
        guard case .array(let values)? = members[key] else { return [] }
        return values.map { $0.stringValue ?? "" }
    }
    var mark: ChatViewMark? { text("mark").flatMap(\.first).flatMap(ChatViewMark.init) }
}
