import JSONRenderClient
import JSONRenderCore
import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import MarkdownUI
import RafuCore
import SwiftUI

/// What the parts of a rich view read from the row around them. The colours and
/// the size come from `\.chatView`.
struct ChatRichContext {
    /// Weak, because a view must not keep the model of a row that is gone.
    weak var model: ChatRichViewModel?
    /// The form is old, or the user sent the answer.
    var isLocked = false
    /// The row has a place for a draft.
    var canDraft = false
    /// Below 470 points at the standard reading size.
    var isNarrow = false
    /// The element that the style draws now.
    var element = ""
    /// The Input that the style draws now: the package gives a style no value.
    var input: JRRenderContext?
}

extension EnvironmentValues {
    /// Set by `ChatRichViewRow`.
    @Entry var chatRich = ChatRichContext()
}

/// The renderers that the chat has in the place of the ones of the board. The
/// definitions stay the same, so an agent writes the same spec for both.
nonisolated enum ChatRichComponents {
    /// The controls that lock with the form.
    private static let controls = [
        "Radio", "Select", "Input", "Textarea", "Checkbox", "Switch", "Toggle", "ToggleGroup",
        "Slider", "Questions",
    ]

    /// The blocks of a document.
    private static let documents = ["Callout", "Checklist", "Questions", "FileTree"]

    static func replace(in catalog: inout Catalog) throws(CatalogError) {
        // The style of a button or a table must know its element.
        for name in ["Button", "Table"] {
            guard let standard = catalog.viewFactory(for: name) else { continue }
            try catalog.override(name) { context in
                AnyView(
                    standard.make(context).transformEnvironment(\.chatRich) {
                        $0.element = context.id
                    })
            }
        }
        for name in controls {
            guard let standard = catalog.viewFactory(for: name) else { continue }
            try catalog.override(name) { context in
                AnyView(
                    ChatRichLock(content: standard.make(context))
                        .transformEnvironment(\.chatRich) {
                            if name == "Input" { $0.input = context }
                        })
            }
        }
        for name in documents {
            guard let standard = catalog.viewFactory(for: name) else { continue }
            try catalog.override(name) { context in
                AnyView(ChatRichDocument(content: standard.make(context)))
            }
        }
        try catalog.override("Code") {
            let shown = RafuDocCode.truncated($0.prop("text")?.stringValue ?? "").text
            return AnyView(
                ChatRichMarkdown(
                    text: RafuDocCode.fenced(shown, language: $0.prop("language")?.stringValue)))
        }
        try catalog.override("Stat") { AnyView(ChatRichStat(context: $0)) }
        try catalog.override("Timeline") { AnyView(ChatRichTimeline(context: $0)) }
        try catalog.override("DiffSummary") { AnyView(ChatRichDiff(context: $0)) }
        try catalog.override("FileLink") { AnyView(ChatRichFileLink(context: $0)) }
        try catalog.override("Markdown") {
            AnyView(ChatRichMarkdown(text: $0.prop("text")?.stringValue ?? ""))
        }
        try catalog.override("KeyValue") { context in
            let rows = RafuKeyValue.rows(context.prop("items")?.arrayValue ?? [])
            let items = rows.map {
                JSONRenderCore.JSONValue.object([
                    "label": .string($0.key), "value": .string($0.value),
                ])
            }
            return AnyView(
                ChatFactsView(
                    context: JRRenderContext(id: context.id, props: ["items": .array(items)])))
        }
    }
}

private struct ChatRichLock: View {
    let content: AnyView
    @Environment(\.chatRich) private var rich

    var body: some View { content.disabled(rich.isLocked) }
}

/// A block of a document with the size of the text and the surface of the view.
private struct ChatRichDocument: View {
    let content: AnyView
    @Environment(\.chatView) private var view

    var body: some View {
        content
            // Its texts are for a page: 13.5 points in the place of 12.5.
            .environment(\.rafuTypeScale, view.scale * 12.5 / 13.5)
            .environment(\.rafuDocumentFill, view.ink.cardFill)
    }
}

/// A sign of the meaning of a figure or of an event. The word stands beside it or
/// in the words for VoiceOver.
struct ChatRichSign: View {
    let intent: GeneratedViewIntent
    let size: CGFloat
    @Environment(\.chatView) private var view

    var body: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(.chatView(size, weight: .bold))
                .foregroundStyle(color.color)
                .accessibilityHidden(true)
        }
    }

    private var symbol: String? {
        switch intent {
        case .neutral: nil
        case .good: "checkmark"
        case .warning: "exclamationmark.triangle"
        case .critical: "xmark"
        case .info: "info.circle"
        }
    }

    private var color: ChatTone {
        switch intent {
        case .neutral: view.ink.secondary
        case .good: view.ink.good
        case .warning: view.ink.warning
        case .critical: view.ink.bad
        case .info: view.ink.info
        }
    }
}

nonisolated extension GeneratedViewIntent {
    /// The words of the marks in the other views of a reply.
    var chatWord: String? {
        switch self {
        case .neutral: nil
        case .good: "good"
        case .warning: "attention"
        case .critical: "failed"
        case .info: "information"
        }
    }
}

/// A key figure.
private struct ChatRichStat: View {
    let context: JRRenderContext
    @Environment(\.chatView) private var view
    @Environment(\.chatRich) private var rich

    var body: some View {
        let ink = view.ink
        let s = view.scale
        let label = context.prop("label")?.stringValue ?? ""
        let value = Self.text(context.prop("value"))
        let unit = context.prop("unit")?.stringValue ?? ""
        let delta = (context.prop("delta")?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        let intent = GeneratedViewIntent(context.prop("intent")?.stringValue)
        VStack(alignment: .leading, spacing: 2 * s) {
            Text(label).chatViewText(11.5).foregroundStyle(ink.secondary.color)
            // One text, so that a unit does not change the height of the line.
            Text(figure(value, unit: unit)).lineLimit(1).minimumScaleFactor(0.6)
                // Only a small width makes it smaller, not a part of a point in height.
                .fixedSize(horizontal: false, vertical: true)
            if !delta.isEmpty {
                HStack(spacing: 3 * s) {
                    if let arrow = RafuStat.arrow(delta) {
                        ChatRichArrow(name: arrow, intent: intent)
                    }
                    Text(delta)
                    if let word = intent.chatWord {
                        ChatRichSign(intent: intent, size: 8)
                        Text(word)
                    }
                }
                .font(.chatView(11).monospacedDigit())
                .foregroundStyle(ink.secondary.color)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutValue(key: ChatRichRowPart.self, value: .top)
        .accessibilityElement(children: .ignore)
        // One text: VoiceOver leaves out the value of an element that is no control.
        .accessibilityLabel(
            [
                "\(label): \(value)" + (unit.isEmpty ? "" : " \(unit)"),
                delta.isEmpty ? nil : "change \(delta)", delta.isEmpty ? nil : intent.chatWord,
            ].compactMap { $0 }.joined(separator: ", "))
    }

    private func figure(_ value: String, unit: String) -> AttributedString {
        func part(_ text: String, _ font: RafuFont, _ color: ChatTone) -> AttributedString {
            var part = AttributedString(text)
            part.font = font.resolved(scale: 1, reading: view.readingSize)
            part.foregroundColor = color.color
            return part
        }
        let number = part(
            value, .chatView(rich.isNarrow ? 19 : 22, weight: .semibold).monospacedDigit(),
            view.ink.text)
        return unit.isEmpty
            ? number : number + part("\u{a0}" + unit, .chatView(), view.ink.secondary)
    }

    /// 8,609 and not 8609, as in the other views of a reply.
    static func text(_ value: JSONRenderCore.JSONValue?) -> String {
        guard let value else { return "—" }
        if let number = value.numberValue, number.isFinite { return number.formatted() }
        return RafuStat.text(value)
    }
}

private struct ChatRichArrow: View {
    let name: String
    let intent: GeneratedViewIntent
    @Environment(\.chatView) private var view

    var body: some View {
        let ink = view.ink
        let color =
            switch intent {
            case .neutral: ink.secondary
            case .good: ink.good
            case .warning: ink.warning
            case .critical: ink.bad
            case .info: ink.info
            }
        Image(systemName: name).font(.chatView(8, weight: .bold)).foregroundStyle(color.color)
    }
}

/// What happened, in the order of time.
private struct ChatRichTimeline: View {
    let context: JRRenderContext
    @Environment(\.chatView) private var view

    var body: some View {
        let events = RafuTimeline.events(context.prop("events")?.arrayValue ?? [])
        let s = view.scale
        ChatViewColumns(
            columns: [.fit(min: 38 * s, part: 0.35), .fixed(14 * s), .share(1)], spacing: 8 * s
        ) {
            ForEach(events.indices, id: \.self) { index in
                let event = events[index]
                Text(event.time)
                    .chatViewCode()
                    .foregroundStyle(view.ink.secondary.color)
                    .padding(.top, 3.75 * s)
                    .accessibilityHidden(true)
                sign(event.intent)
                    .padding(.vertical, 2 * s)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(alignment: .topLeading) {
                        if index < events.count - 1 { ChatViewRail() }
                    }
                Text(line(event))
                    .chatViewText()
                    .padding(.vertical, 2 * s)
                    .accessibilityLabel(
                        [event.time, event.title, event.intent.chatWord ?? "", event.text ?? ""]
                            .filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func sign(_ intent: GeneratedViewIntent) -> some View {
        if intent == .neutral {
            ChatViewMarkSign(mark: nil, kind: .timeline)
        } else {
            ChatRichSign(intent: intent, size: 9)
                .frame(width: 14 * view.scale, height: 14 * view.scale)
                .padding(.vertical, 1.75 * view.scale)
        }
    }

    private func line(_ event: RafuTimeline.Event) -> AttributedString {
        var line = AttributedString(event.title)
        line.font = RafuFont.chatView(weight: .medium).resolved(scale: 1, reading: view.readingSize)
        line.foregroundColor = view.ink.text.color
        if let text = event.text {
            var part = AttributedString(" " + text)
            part.font = RafuFont.chatView(11.5).resolved(scale: 1, reading: view.readingSize)
            part.foregroundColor = view.ink.secondary.color
            line += part
        }
        return line
    }
}

/// A file of the project. A press gives the path to the chat, which examines it.
struct ChatRichFileChip: View {
    let path: String
    let text: String
    /// A row of a list: no fill until the pointer is there, and its sign starts at
    /// the left edge of the list.
    var isRow = false
    @Environment(\.chatView) private var view

    var body: some View {
        chip.padding(.leading, isRow ? -6 * view.scale : 0)
    }

    @ViewBuilder
    private var chip: some View {
        if let openFile = view.openFile {
            Button {
                openFile(path)
            } label: {
                label
            }
            .buttonStyle(
                ChatViewRowButtonStyle(
                    fill: isRow ? nil : view.ink.hover, border: isRow ? nil : view.ink.line,
                    radius: 6)
            )
            .help("Open \(path) in Rafu")
            .accessibilityLabel("Open \(text)")
        } else {
            label
                .background(
                    isRow ? .clear : view.ink.hover.color, in: .rect(cornerRadius: 6 * view.scale)
                )
                .help(path)
        }
    }

    private var label: some View {
        HStack(spacing: 5 * view.scale) {
            ChatViewIconImage(icon: .file, size: 11 * view.scale)
                .foregroundStyle(view.ink.secondary.color)
                .accessibilityHidden(true)
            Text(text)
                .font(.chatView(11.5, design: .monospaced))
                .foregroundStyle(view.ink.text.color)
                .lineLimit(1)
                // The name of the file stays in view.
                .truncationMode(.head)
        }
        .padding(.leading, 6 * view.scale)
        .padding(.trailing, 8 * view.scale)
        .frame(height: 20 * view.scale)
    }
}

private struct ChatRichFileLink: View {
    let context: JRRenderContext

    var body: some View {
        let path = context.prop("path")?.stringValue ?? ""
        let line = context.prop("line")?.numberValue.map {
            ":\($0.formatted(.number.grouping(.never)))"
        }
        ChatRichFileChip(
            path: path, text: context.prop("label")?.stringValue ?? path + (line ?? ""))
    }
}

/// Changed files with the lines added and removed.
private struct ChatRichDiff: View {
    let context: JRRenderContext
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = RafuDiffSummary.rows(context.prop("files")?.arrayValue ?? [])
        let s = view.scale
        VStack(alignment: .leading, spacing: 3 * s) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                HStack(spacing: 8 * s) {
                    ChatRichFileChip(path: row.path, text: row.path, isRow: true)
                    Spacer(minLength: 0)
                    ChatViewLineCounts(added: row.added, removed: row.removed, showsZero: true)
                        .fixedSize()
                }
            }
            if rows.count > 1 {
                HStack(spacing: 8 * s) {
                    Text("\(rows.count) files")
                        .chatViewText()
                        .foregroundStyle(view.ink.secondary.color)
                    Spacer(minLength: 0)
                    ChatViewLineCounts(
                        added: rows.reduce(0) { $0 + $1.added },
                        removed: rows.reduce(0) { $0 + $1.removed }, showsZero: true
                    )
                    .fixedSize()
                }
                .padding(.top, 4 * s)
                .overlay(alignment: .top) { view.ink.line.color.frame(height: 1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Markdown text that loads no picture: not from a web address and not from the
/// disk. Its links go through the rule of the view.
private struct ChatRichMarkdown: View {
    let text: String
    @Environment(\.chatView) private var view

    var body: some View {
        Markdown(text)
            .markdownImageProvider(MeetingNoImageProvider())
            .markdownInlineImageProvider(MeetingNoInlineImageProvider())
            // As the Text beside it.
            .rafuMarkdownStyling(baseSize: 12.5 * view.scale, hasBlockStyles: true)
            .environment(\.rafuDocumentFill, view.ink.cardFill)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
