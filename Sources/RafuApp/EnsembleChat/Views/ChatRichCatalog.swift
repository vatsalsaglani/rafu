import Foundation
import JSONRenderCharts
import JSONRenderCore
import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import RafuCore
import os

/// A value of a spec. The app has another type with the name `JSONValue`.
typealias ChatRichValue = JSONRenderCore.JSONValue

/// The components, the actions and the rules for a rich view in a reply.
///
/// It is the catalog of the board (`RafuCatalog`) without the components that
/// need the board, open above the chat, or load a picture. An agent makes the
/// spec, and a copy on the disk can change, so each spec goes through `check`
/// at the tool call and again before it is drawn.
nonisolated enum ChatRichCatalog {
    /// Bump the number after `+chat.` when a rule or a component of the chat
    /// changes.
    static let version = RafuCatalog.version + "+chat.1"

    static let limits = SpecLimits(
        maxBytes: ChatViewLimits.specBytes, maxElements: ChatViewLimits.specElements,
        maxDepth: ChatViewLimits.specDepth, maxRepeatRows: ChatViewLimits.repeatRows)

    static let shared: Catalog = build()

    /// Why a component of the board is not in a reply. The names are the ones of
    /// `CanvasAgentToolCatalog.replyViewExcludedComponents`; a test compares them.
    static let excluded: [String: String] = [
        "Dialog": "it opens above the chat", "Drawer": "it opens above the chat",
        "Popover": "it opens above the chat",
        "Carousel": "it scrolls to the side in a column",
        "Image": "a view in a reply loads no picture",
        "Figure": "a view in a reply loads no picture",
        "Mermaid": "a diagram has its own card on the board",
        "CardLink": "it needs the board", "TerminalStatus": "it needs the board",
        "AgentStatus": "it needs the board",
        "IconLibraryIcon": "it reads the icon packs of the user",
    ]

    /// The actions that change only the state of the view.
    static let stateActions = Set(BuiltInAction.allCases.map(\.rawValue))
    static let openFile = "open_file"
    static let draftAnswer = "draft_answer"
    /// The actions that leave the view. Each one needs a press of the user.
    static let hostActions: Set<String> = [openFile, draftAnswer]

    static func buildThrowing() throws(CatalogError) -> Catalog {
        let full = try RafuCatalog.buildThrowing()
        var catalog = Catalog(
            components: full.components.filter { excluded[$0.name] == nil }.map(definition))
        catalog.renderers = full.renderers.filter { excluded[$0.key] == nil }
        catalog.directives = full.directives
        for name in full.functionOrder {
            guard let function = full.functions[name] else { continue }
            catalog.function(
                name, description: full.functionDescriptions[name] ?? "", function)
        }
        catalog.validators = full.validators
        for name in full.ruleOrder {
            if let rule = full.rules[name] { catalog.rule(name, rule) }
        }
        try ChatRichComponents.replace(in: &catalog)
        registerActions(&catalog)
        catalog.rule("chat", ChatRichRules.issues)
        return catalog
    }

    /// The table of the package also draws a column `{key, label}`, for rows that
    /// are objects. Its definition permits only words, so the chat has its own.
    private static func definition(_ standard: ComponentDefinition) -> ComponentDefinition {
        guard standard.name == "Table", case .object(var fields) = standard.props.kind,
            let columns = fields.firstIndex(where: { $0.name == "columns" })
        else { return standard }
        fields[columns].schema = .array(
            .union([
                .string,
                .object([
                    .init(name: "key", schema: .string), .init(name: "label", schema: .string),
                ]),
            ]))
        var table = standard
        table.props.kind = .object(fields)
        return table
    }

    /// A failure is a programming error that a test catches. A release build then
    /// refuses each spec, and the chat shows the text.
    private static func build() -> Catalog {
        do {
            return try buildThrowing()
        } catch {
            Logger(subsystem: "dev.vatsalsaglani.rafu", category: "ChatRichCatalog")
                .error("The catalog of the rich views could not be built.")
            assertionFailure("ChatRichCatalog.build failed: \(error)")
            return Catalog()
        }
    }

    private static func registerActions(_ catalog: inout Catalog) {
        catalog.action(
            openFile,
            params: .object([
                .init(name: "path", schema: .string, description: "Workspace-relative path.")
            ]),
            description: "Open a file of the project in Rafu."
        ) { params, host in
            guard let host = host as? ChatRichViewHost, let path = params["path"]??.stringValue
            else { throw ActionFailure("open_file needs a path") }
            await host.openFile(path)
            return nil
        }
        catalog.action(
            draftAnswer,
            params: .object([
                .init(
                    name: "fields", schema: .any,
                    description: "1 to 8 items of {label, value} for the answer.")
            ]),
            description: "Put the answer of a form in the message field. Nothing is sent."
        ) { params, host in
            guard let host = host as? ChatRichViewHost else { return nil }
            await host.draftAnswer(params["fields"].flatMap { $0 })
            return nil
        }
    }

    // MARK: Checks

    /// A spec that the chat can draw.
    struct Checked: Sendable {
        let spec: Spec
        /// Canonical JSON, for the store.
        let text: String
        /// What the agent must know, for example that rows are cut.
        let warnings: [String]
    }

    /// Why Rafu refuses a spec. The texts have codes, the names of elements and
    /// of types, and never the value of a prop.
    struct Refusal: Error, Equatable {
        let codes: [String]
        let messages: [String]

        init(_ issues: [SpecIssue]) {
            codes = issues.map(\.code.rawValue)
            messages = issues.map(\.message)
        }

        init(message: String) {
            codes = []
            messages = [message]
        }

        static let messageLimit = 1_000

        /// One line for the agent.
        var reason: String {
            CanvasAgentText.singleLine(messages.joined(separator: " "), limit: Self.messageLimit)
        }
    }

    static func check(_ text: String) throws(Refusal) -> Checked {
        let spec: Spec
        do {
            spec = try Spec.decode(Data(text.utf8), limits: limits).spec
        } catch {
            throw Refusal(message: error.message)
        }
        return try check(spec)
    }

    static func check(_ spec: Spec) throws(Refusal) -> Checked {
        let report = shared.validate(
            spec, options: ValidateSpecOptions(checkOrphans: false), limits: limits)
        let errors = report.errors.map(named)
        guard errors.isEmpty else { throw Refusal(errors) }
        // Only for a spec with no cycle and with known elements.
        let drawn = ChatRichRules.sizeIssues(spec, catalog: shared)
        guard drawn.isEmpty else { throw Refusal(drawn) }
        guard let text = GeneratedViewStatePersistence.canonicalText(spec) else {
            throw Refusal(message: "The spec could not be encoded.")
        }
        guard text.utf8.count <= limits.maxBytes else {
            throw Refusal([
                SpecIssue(
                    severity: .error, code: .specTooLarge,
                    message:
                        "The spec is \(text.utf8.count) bytes; the limit is \(limits.maxBytes).")
            ])
        }
        return Checked(
            spec: spec, text: text,
            warnings: report.warnings.filter { $0.code == .tooManyRepeatRows }.map(\.message))
    }

    /// Applies patches to a spec that Rafu keeps, and checks the full result.
    static func applying(_ patches: String, to text: String) async throws(Refusal) -> Checked {
        let list: [SpecPatch]
        do {
            list = try GeneratedViewActions.patches(patches)
        } catch GeneratedViewError.invalidSpec(let reason) {
            throw Refusal(message: reason)
        } catch {
            throw Refusal(message: "The patches could not be read.")
        }
        let spec: Spec
        do {
            spec = try Spec.decode(Data(text.utf8), limits: limits).spec
        } catch {
            throw Refusal(message: error.message)
        }
        let (patched, errors, _) = await SpecStore.applying(
            list, to: spec, catalog: shared, limits: limits)
        if let error = errors.first { throw Refusal(message: GeneratedViewActions.text(error)) }
        return try check(patched)
    }

    /// Tells a component that the chat does not have from one that is not there.
    private static func named(_ issue: SpecIssue) -> SpecIssue {
        guard issue.code == .unknownComponent, let id = issue.elementKey else { return issue }
        for (type, reason) in excluded
        where issue.message.hasPrefix("Element \"\(id)\" has type \"\(type)\",") {
            var issue = issue
            issue.message =
                "Element \"\(id)\": \"\(type)\" is not available in a reply (\(reason))."
            return issue
        }
        return issue
    }
}
