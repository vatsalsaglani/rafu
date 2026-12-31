import RafuCore
import SwiftUI

/// The frame round a view in a reply: the title line, the look, the colour of
/// the agent, the source button and the copy button.
///
/// It knows nothing about the nine kinds, so it can hold other content, for
/// example a larger view that the agent makes with a tool. The content reads
/// the colours and the size from `\.chatView`.
struct ChatViewContainer<Summary: View, Content: View>: View {
    /// What the container says about its content.
    struct Heading {
        var title: String
        var icon: ChatViewIcon
        /// The kind in words, for VoiceOver: "Changed files".
        var kind: String
        /// False: the title line shows only together with the source.
        var isShown = true
        /// Flat puts a line at the left. A single link needs none.
        var hasFlatLine = true
    }

    private let heading: Heading
    private let look: ChatViewLook
    private let agentName: String
    private let program: ConductorCLIID?
    private let source: String?
    private let sourceTitle: String?
    private let firstSource: String?
    private let copy: (() -> Void)?
    private let quoteText: String?
    private let quoteRow: ((Int) -> String?)?
    private let reset: (() -> Void)?
    private let delete: (() -> Void)?
    private let maxWidth: CGFloat
    private let isNew: Bool
    private let summary: Summary
    private let content: Content

    @State private var isSourceShown: Bool
    @State private var isHovered = false
    @FocusState private var hasFocusedTool: Bool
    @State private var hasArrived = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.chatReplyQuoting) private var quoting

    /// - Parameters:
    ///   - source: the text that the agent wrote. Nil hides the source button.
    ///   - sourceTitle: the words of the source button for a long text that is not
    ///     in the reply. The text then scrolls in a box.
    ///   - firstSource: the text before the agent corrected it. It shows below the
    ///     source.
    ///   - copy: nil hides the copy button.
    ///   - quoteText: the text that the quote icon of the view puts in the message.
    ///     Nil hides the icon.
    ///   - quoteRow: the text of one row, for the quote icon that a row shows under
    ///     the pointer or the keyboard focus. Nil: the kind has no rows to quote.
    ///   - reset: nil hides the button that puts the start values back.
    ///   - delete: nil hides the menu with "Delete This View".
    ///   - maxWidth: at the standard reading size.
    ///   - isNew: true for a view that came while the user looks: it comes in
    ///     one time.
    ///   - showsSource: starts with the source in the place of the content.
    ///   - summary: short facts beside the title.
    init(
        heading: Heading, look: ChatViewLook, agentName: String, program: ConductorCLIID?,
        source: String? = nil, sourceTitle: String? = nil, firstSource: String? = nil,
        copy: (() -> Void)? = nil, quoteText: String? = nil,
        quoteRow: ((Int) -> String?)? = nil,
        reset: (() -> Void)? = nil, delete: (() -> Void)? = nil, maxWidth: CGFloat = .infinity,
        isNew: Bool = false, showsSource: Bool = false, @ViewBuilder summary: () -> Summary,
        @ViewBuilder content: () -> Content
    ) {
        self.heading = heading
        self.look = look
        self.agentName = agentName
        self.program = program
        self.source = source
        self.sourceTitle = sourceTitle
        self.firstSource = firstSource
        self.copy = copy
        self.quoteText = quoteText
        self.quoteRow = quoteRow
        self.reset = reset
        self.delete = delete
        self.maxWidth = maxWidth
        self.isNew = isNew
        self.summary = summary()
        self.content = content()
        _isSourceShown = State(initialValue: showsSource && source != nil)
    }

    var body: some View {
        let scale = ChatViewMetrics.scale(sizes)
        let ink = ChatViewInkCache.ink(
            .init(theme: theme, look: look, program: program, isFlat: style.isFlat))
        let level = motionLevel.limited(reduceMotion: reduceMotion)
        // `motionAllowed` is the gate for loops at Full; it is false while no
        // person can see the window.
        let isWaiting = isNew && !hasArrived && level != .off && (motionAllowed || level == .calm)
        let hasHeading = heading.isShown || isSourceShown
        VStack(alignment: .leading, spacing: 4 * scale) {
            if hasHeading { head(ink: ink, scale: scale) }
            if isSourceShown, let source {
                if sourceTitle == nil {
                    ChatViewSourceText(source: source)
                    if let firstSource {
                        Text("First text, before \(agentName) corrected it")
                            .chatViewText(11.5)
                            .foregroundStyle(ink.secondary.color)
                            .padding(.top, 4 * scale)
                            .accessibilityAddTraits(.isHeader)
                        ChatViewSourceText(source: firstSource)
                    }
                } else {
                    ChatViewSourceBox(source: source)
                }
            } else {
                content
            }
        }
        .environment(\.chatView, context(ink, scale: scale, isGrown: !isWaiting || level == .calm))
        .modifier(ChatViewLookSurface(look: look, ink: ink, scale: scale, hasLine: hasLine))
        .chatViewQuoteFlash(flashTarget)
        .overlay(alignment: .topTrailing) {
            if !hasHeading {
                tools
                    .background(ink.hover.color, in: .rect(cornerRadius: 7))
                    .padding(4)
                    // At 0 the keyboard and VoiceOver would not find the buttons.
                    .opacity(isHovered || hasFocusedTool || isQuoted ? 1 : 0.01)
            }
        }
        .frame(maxWidth: maxWidth * scale, alignment: .leading)
        .contentShape(.rect)
        .modifier(ChatViewContextMenu(isOn: delete != nil) { menu })
        .onHover { isHovered = $0 }
        .opacity(isWaiting ? 0 : 1)
        .offset(y: isWaiting && level == .full ? 4 : 0)
        .onAppear {
            guard isNew, !hasArrived else { return }
            withAnimation(level.once(ChatViewMotion.enter)) { hasArrived = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            heading.title == heading.kind
                ? "\(heading.kind) from \(agentName)"
                : "\(heading.kind) from \(agentName): \(heading.title)")
    }

    private var hasLine: Bool { heading.hasFlatLine || isSourceShown }

    /// The place of the whole view, for its quote icon. Nil: there is no icon,
    /// or no row around it knows where this view is.
    private var wholeViewPlace: ChatQuotePlace? {
        guard let quoting, let quoteText else { return nil }
        return .ofView(quoting.spot, words: quoteText)
    }

    /// The number of a quote is never dim, as the icons at rest are.
    private var isQuoted: Bool {
        wholeViewPlace.flatMap { quoting?.model.quoteNumber(at: $0) } != nil
    }

    private var flashTarget: (model: ChatScreenModel, place: ChatQuotePlace)? {
        guard let quoting, let place = wholeViewPlace else { return nil }
        return (quoting.model, place)
    }

    private func context(_ ink: ChatViewInk, scale: CGFloat, isGrown: Bool) -> ChatViewContext {
        var context = ChatViewContext()
        context.ink = ink
        context.scale = scale
        context.readingSize = sizes.reading
        context.isGrown = isGrown
        context.agentName = agentName
        context.program = program
        context.quoteRow = quoteRow
        return context
    }

    private func head(ink: ChatViewInk, scale: CGFloat) -> some View {
        HStack(spacing: 6 * scale) {
            ChatViewIconImage(icon: heading.icon, size: 13 * scale)
                .foregroundStyle((look == .tint ? ink.agent : ink.secondary).color)
                .accessibilityHidden(true)
            if isSourceShown {
                title(ink).lineLimit(2)
            } else {
                // In a narrow place the short facts go below the title.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6 * scale) {
                        title(ink).lineLimit(1)
                        summary
                    }
                    VStack(alignment: .leading, spacing: 3 * scale) {
                        title(ink).lineLimit(2)
                        HStack(spacing: 6 * scale) { summary }
                    }
                }
            }
            Spacer(minLength: 0)
            tools.opacity(isHovered || hasFocusedTool || isQuoted ? 1 : 0.7)
        }
        .frame(minHeight: 22 * scale)
    }

    private func title(_ ink: ChatViewInk) -> some View {
        Text(heading.title)
            .font(.chatView(weight: .semibold))
            .foregroundStyle(ink.text.color)
            .help(heading.title)
            .accessibilityAddTraits(.isHeader)
    }

    private var tools: some View {
        HStack(spacing: 1) {
            if source != nil {
                let title =
                    isSourceShown
                    ? "Show the view" : sourceTitle ?? "Show the text that \(agentName) wrote"
                ChatViewToolButton(
                    title: title, icon: .source,
                    isActive: isSourceShown
                ) { isSourceShown.toggle() }
                .focused($hasFocusedTool)
            }
            if let copy { ChatViewCopyButton(copy: copy).focused($hasFocusedTool) }
            if let place = wholeViewPlace {
                ChatViewQuoteAffordance(place: place, title: "Quote This View")
                    .focused($hasFocusedTool)
            }
            if let reset {
                ChatViewToolButton(
                    title: "Reset the view", icon: .system("arrow.counterclockwise"),
                    action: reset
                )
                .focused($hasFocusedTool)
            }
            if delete != nil { ChatViewMoreMenu { menu }.focused($hasFocusedTool) }
        }
    }

    /// The same as the buttons, and what has no button.
    @ViewBuilder
    private var menu: some View {
        if source != nil {
            Button(isSourceShown ? "Show the View" : "Show the Spec") { isSourceShown.toggle() }
        }
        if let copy { Button("Copy as Text", action: copy) }
        if let reset { Button("Reset the View", action: reset) }
        if let delete {
            Divider()
            ChatViewDeleteItem(delete: delete)
        }
    }
}

/// Only a view with a menu gets one. The others keep the menu of their text.
private struct ChatViewContextMenu<Items: View>: ViewModifier {
    let isOn: Bool
    @ViewBuilder let items: Items

    func body(content: Content) -> some View {
        if isOn { content.contextMenu { items } } else { content }
    }
}

struct ChatViewDeleteItem: View {
    let delete: () -> Void

    var body: some View {
        Button("Delete This View", role: .destructive, action: delete)
    }
}

/// The last button in the title line of a view that Rafu keeps.
struct ChatViewMoreMenu<Items: View>: View {
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 10))
        .fixedSize()
        .help("More for this view")
        .accessibilityLabel("More for this view")
    }
}

/// The fill, the line and the padding of a look.
private struct ChatViewLookSurface: ViewModifier {
    let look: ChatViewLook
    let ink: ChatViewInk
    let scale: CGFloat
    /// Only Flat can have no line.
    let hasLine: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(insets)
            .background {
                switch look {
                case .flat:
                    if hasLine {
                        ink.line.color.frame(width: 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .card:
                    shape.fill(ink.surface.color)
                case .tint:
                    shape.fill(ink.surface.color)
                    if !ink.isFlat { light.clipShape(shape) }
                }
            }
            .overlay {
                if look != .flat {
                    shape.strokeBorder(ink.border.color, lineWidth: ink.borderWidth)
                        .allowsHitTesting(false)
                }
                if look == .tint {
                    UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2)
                        .fill(ink.agent.color)
                        .frame(width: 2.5)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                }
            }
    }

    private var light: some View {
        LinearGradient(
            colors: [ink.surfaceTop.color, ink.surface.color], startPoint: .top, endPoint: .bottom
        )
        .frame(maxHeight: 56 * scale)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var insets: EdgeInsets {
        switch look {
        case .flat: EdgeInsets(top: 1, leading: hasLine ? 10 : 0, bottom: 1, trailing: 0)
        case .card: EdgeInsets(top: 7, leading: 10, bottom: 8, trailing: 10)
        case .tint: EdgeInsets(top: 7, leading: 12, bottom: 8, trailing: 10)
        }
    }
}

struct ChatViewToolButton: View {
    let title: String
    let icon: ChatViewIcon
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { ChatViewIconImage(icon: icon, size: 12, lineWidth: 1.4) }
            .buttonStyle(RafuIconButtonStyle(isActive: isActive, size: 20, iconSize: 10))
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Shows a check for a moment after the copy.
private struct ChatViewCopyButton: View {
    let copy: () -> Void
    @State private var copies = 0
    @State private var isDone = false

    var body: some View {
        ChatViewToolButton(
            title: isDone ? "Copied as text" : "Copy as text",
            icon: isDone ? .system("checkmark") : .copy
        ) {
            copy()
            copies += 1
        }
        .task(id: copies) {
            guard copies > 0 else { return }
            isDone = true
            AccessibilityNotification.Announcement("Copied as text").post()
            try? await Task.sleep(for: .seconds(RafuMotion.successHold))
            if !Task.isCancelled { isDone = false }
        }
    }
}

/// The text that the agent wrote, with quiet fence lines.
private struct ChatViewSourceText: View {
    let source: String
    @Environment(\.chatView) private var view

    var body: some View {
        Text(styled)
            .chatViewCode(spacing: 0.3)
            .foregroundStyle(view.ink.text.color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var styled: AttributedString {
        var text = AttributedString()
        for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
        {
            if index > 0 { text += AttributedString("\n") }
            var part = AttributedString(String(line))
            if line.hasPrefix("```") { part.foregroundColor = view.ink.secondary.color }
            text += part
        }
        return text
    }
}

/// A long text, for example the spec of a rich view, that scrolls in its box.
struct ChatViewSourceBox: View {
    let source: String
    @Environment(\.chatView) private var view
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let s = view.scale
        let shape = RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: 330 * s)
        .background(shape.fill(theme.palette.appBackground))
        .overlay { shape.strokeBorder(view.ink.line.color).allowsHitTesting(false) }
        .clipShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The spec of the view")
    }

    private var text: some View {
        Text(source)
            .chatViewCode(11, spacing: 0.3)
            .foregroundStyle(theme.palette.textPrimary)
            .textSelection(.enabled)
            .padding(.vertical, 7 * view.scale)
            .padding(.horizontal, 9 * view.scale)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
