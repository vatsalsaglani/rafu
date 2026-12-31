import AppKit
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// One view in a reply of an agent, made from a `rafu` block of the reply.
///
/// Drawing reads no file, uses no network and starts nothing. A press only
/// calls a closure of the host; the one exception is the source button, which
/// changes what this view shows. swift-json-render draws the rows with
/// `ChatViewCatalog`, a small catalog with no actions.
///
///     ChatViewBlockView(
///         block, source: source, look: block.look ?? .tint,
///         agentName: agent.name, program: agent.cli,
///         choice: isLastQuestion ? .open(marked: markedID) : .earlier,
///         openLink: { openURL($0) }, openFile: { path in … },
///         choose: { answer in try model.putAnswer(…) })
struct ChatViewBlockView: View {
    private let block: ChatViewBlock
    private let source: String
    private let firstSource: String?
    private let look: ChatViewLook
    private let agentName: String
    private let program: ConductorCLIID?
    private let choice: ChatViewChoiceState
    private let isNew: Bool
    private let openLink: ((URL) -> Void)?
    private let openFile: ((String) -> Void)?
    private let choose: ((ChatViewBlock.Answer) -> Void)?
    private let copy: (String) -> Void

    @State private var render = ChatViewRenderCache()
    @Environment(\.rafuTheme) private var theme

    /// - Parameters:
    ///   - source: the block as the agent wrote it, with its fence lines.
    ///   - firstSource: the wrong block that the agent wrote before this one.
    ///   - look: the look to draw. The host decides between the word of the
    ///     agent (`block.look`) and the setting of the user.
    ///   - program: gives the mark and the colour of the agent. Nil for an agent
    ///     that is gone.
    ///   - choice: only a choice reads it. The answers are buttons only in
    ///     `.open` and with a `choose` closure.
    ///   - isNew: true for a reply that came while the user looks. The view then
    ///     comes in one time, as the motion level permits.
    ///   - openLink: opens an `https` address. Nil: web links are not buttons.
    ///   - openFile: gets a path as the agent wrote it, from a link or from a
    ///     row of changed files. Nobody examined it: the host applies its path
    ///     rule. Nil: these rows are not buttons.
    ///   - choose: gets the answer that the user pressed. It must not send.
    ///   - copy: gets the plain text of the view. The standard one puts it on
    ///     the clipboard.
    init(
        _ block: ChatViewBlock, source: String, firstSource: String? = nil, look: ChatViewLook,
        agentName: String,
        program: ConductorCLIID?, choice: ChatViewChoiceState = .open(marked: nil),
        isNew: Bool = false, openLink: ((URL) -> Void)? = nil,
        openFile: ((String) -> Void)? = nil,
        choose: ((ChatViewBlock.Answer) -> Void)? = nil,
        copy: @escaping (String) -> Void = { Self.copyToClipboard($0) }
    ) {
        self.block = block
        self.source = source
        self.firstSource = firstSource
        self.look = look
        self.agentName = agentName
        self.program = program
        self.choice = choice
        self.isNew = isNew
        self.openLink = openLink
        self.openFile = openFile
        self.choose = choose
        self.copy = copy
    }

    var body: some View {
        if block.kind == .view || block.kind == .show {
            // `ChatRichViewRow` and `ChatSharedFilesRow` draw these. This is for a place
            // that has none.
            Text(block.plainText)
                .font(.chatView(ChatViewMetrics.replyText))
                .foregroundStyle(theme.palette.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            view
        }
    }

    private var view: some View {
        ChatViewContainer(
            heading: .init(
                title: block.title ?? block.kind.name, icon: block.kind.icon,
                kind: block.kind.name, isShown: block.title != nil || block.kind != .link,
                hasFlatLine: block.kind != .link),
            look: look, agentName: agentName, program: program, source: source,
            firstSource: firstSource, copy: copyPlainText, quoteText: block.plainText,
            quoteRow: quoteRowText,
            maxWidth: ChatViewMetrics.maxWidth(of: block.kind), isNew: isNew
        ) {
            ChatViewSummary(content: block.content)
        } content: {
            JSONRenderView(model: render.model(for: block))
                .jsonRenderTheme(GeneratedViewThemeCache.theme(for: theme))
                .transformEnvironment(\.chatView) { view in
                    view.choice = choice
                    view.openLink = openLink
                    view.openFile = openFile
                    view.choose = pick
                }
        }
    }

    private func copyPlainText() { copy(block.plainText) }

    private func quoteRowText(_ index: Int) -> String? { block.plainText(ofRow: index) }

    /// The component knows only the id. The host gets the answer of the block.
    private var pick: ((String) -> Void)? {
        guard let choose, case .choice(let answers) = block.content else { return nil }
        return { id in
            if let answer = answers.first(where: { $0.id == id }) { choose(answer) }
        }
    }

    static func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Keeps the render model of one block, so that the view has its full height in
/// its first layout. `JSONRenderView(spec:)` makes its model after that, and a
/// row of the conversation would jump.
@MainActor
final class ChatViewRenderCache {
    private var known: (block: ChatViewBlock, model: RenderModel)?

    func model(for block: ChatViewBlock) -> RenderModel {
        if let known, known.block == block { return known.model }
        let model = ChatViewCatalog.renderModel(for: block)
        known = (block, model)
        return model
    }
}

nonisolated extension ChatViewKind {
    var icon: ChatViewIcon {
        switch self {
        case .facts: .facts
        case .tests: .tests
        case .steps: .steps
        case .files: .files
        case .compare: .compare
        case .chart: .chart
        case .timeline: .timeline
        case .choice: .choice
        case .link: .link
        case .show: .files
        case .view: .view
        }
    }
}

/// The short facts beside the title: the result of a test run, the progress of
/// steps, the size of a change.
private struct ChatViewSummary: View {
    let content: ChatViewBlock.Content
    @Environment(\.chatView) private var view

    var body: some View {
        switch content {
        case .tests(let result):
            if let failed = result.failed, failed > 0 {
                ChatViewChip(text: "\(failed.formatted()) failed", symbol: "xmark", tone: .bad)
            } else if result.failed == 0, !result.failures.contains(where: { $0.mark == .failed }) {
                ChatViewChip(text: "All passed", symbol: "checkmark", tone: .good)
            }
        case .steps(let steps):
            let done = steps.count { $0.mark == .good }
            if steps.contains(where: { $0.mark == .failed }) {
                ChatViewChip(text: "Stopped", symbol: "xmark", tone: .bad)
            }
            // Steps with no mark say nothing about the progress.
            if steps.contains(where: { $0.mark != nil }) {
                ChatViewChip(text: "\(done) of \(steps.count)")
                    .accessibilityLabel("\(done) of \(steps.count) done")
                ChatViewBar(
                    part: Double(done) / Double(max(steps.count, 1)), color: view.ink.good,
                    track: view.ink.track, radius: 2
                )
                .frame(minWidth: 24 * view.scale, maxWidth: 54 * view.scale)
                .frame(height: 4 * view.scale)
            }
        case .files(let files):
            ChatViewChip(text: files.count == 1 ? "1 file" : "\(files.count) files")
            ChatViewLineCounts(
                added: files.reduce(0) { $0 + ($1.added ?? 0) },
                removed: files.reduce(0) { $0 + ($1.removed ?? 0) }, showsZero: true
            )
            .fixedSize()
        case .facts, .compare, .chart, .timeline, .choice, .link, .show, .view:
            EmptyView()
        }
    }
}

/// "+42 −7": the lines that a change added and removed.
struct ChatViewLineCounts: View {
    let added: Int
    let removed: Int
    var showsZero = false
    @Environment(\.chatView) private var view

    var body: some View {
        HStack(spacing: 6 * view.scale) {
            if added > 0 || showsZero {
                Text("+\(added.formatted())").foregroundStyle(view.ink.good.color)
            }
            if removed > 0 || showsZero {
                Text("−\(removed.formatted())").foregroundStyle(view.ink.bad.color)
            }
        }
        .font(.chatView(11.5, design: .monospaced))
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) lines added, \(removed) removed")
    }
}
