import AppKit
import SwiftUI

/// The state of an open menu: the slash menu, the list after `@`, or the menu
/// of a block. The keys of the text view change it.
@Observable
final class CanvasNoteMenuModel {
    enum Kind: Equatable { case slash, mention, block }

    let kind: Kind
    private(set) var items: [CanvasNoteMenuItem]
    private(set) var selection = 0
    /// The pointer chose the row, so the list does not scroll to it.
    @ObservationIgnored private(set) var isFromPointer = false
    @ObservationIgnored let pick: (CanvasNoteMenuItem) -> Void

    init(kind: Kind, items: [CanvasNoteMenuItem], pick: @escaping (CanvasNoteMenuItem) -> Void) {
        self.kind = kind
        self.items = items
        self.pick = pick
    }

    var selected: CanvasNoteMenuItem? {
        items.indices.contains(selection) ? items[selection] : nil
    }

    func show(_ items: [CanvasNoteMenuItem]) {
        guard items != self.items else { return }
        self.items = items
        isFromPointer = false
        selection = 0
    }

    /// Goes around at both ends.
    func step(_ count: Int) {
        guard !items.isEmpty else { return }
        isFromPointer = false
        selection = (selection + count + items.count) % items.count
    }

    func point(at index: Int) {
        guard index != selection, items.indices.contains(index) else { return }
        isFromPointer = true
        selection = index
    }
}

struct CanvasNoteMenuView: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.colorSchemeContrast) private var contrast
    let model: CanvasNoteMenuModel
    var maximumHeight: CGFloat = Self.maximumHeight

    static let width: CGFloat = 256
    static let maximumHeight: CGFloat = 292

    var body: some View {
        let palette = theme.palette
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.items.isEmpty {
                        Text(
                            model.kind == .mention
                                ? "No agent or card with this name" : "No block with this name"
                        )
                        .font(.rafu(12)).foregroundStyle(palette.textMuted).padding(8)
                    }
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || model.items[index - 1].group != item.group {
                            Text(item.group)
                                .font(.rafu(10.5)).kerning(0.2)
                                .foregroundStyle(palette.textMuted)
                                .padding(.horizontal, 8).padding(.top, 7).padding(.bottom, 3)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(item, index).id(index)
                    }
                }
                .padding(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: model.selection) { _, index in
                if !model.isFromPointer { proxy.scrollTo(index) }
            }
        }
        .frame(width: Self.width * min(typeScale, 1.31))
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: true, vertical: true)
        .background(palette.elevatedBackground)
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(
                contrast == .increased
                    ? AnyShapeStyle(palette.borderStrong)
                    : AnyShapeStyle(
                        LinearGradient(
                            stops: [
                                .init(
                                    color: palette.borderSubtle.mix(with: palette.accent, by: 0.7),
                                    location: 0),
                                .init(color: palette.borderSubtle, location: 0.4),
                                .init(
                                    color: palette.borderSubtle.mix(with: palette.violet, by: 0.55),
                                    location: 1),
                            ], startPoint: .topLeading, endPoint: .bottomTrailing)),
                lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.kind == .block ? "Block menu" : "Blocks")
    }

    private func row(_ item: CanvasNoteMenuItem, _ index: Int) -> some View {
        let palette = theme.palette
        let isSelected = index == model.selection
        return Button {
            model.pick(item)
        } label: {
            HStack(spacing: 8) {
                icon(item.icon, isSelected ? palette.accent : palette.textSecondary)
                    .foregroundStyle(isSelected ? palette.accent : palette.textSecondary)
                    .rafuFrame(width: 22, height: 22)
                    .background(palette.editorBackground, in: .rect(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(
                            isSelected
                                ? palette.borderSubtle.mix(with: palette.accent, by: 0.55)
                                : palette.borderSubtle, lineWidth: 1)
                    }
                Text(item.title)
                    .font(.rafu(13)).foregroundStyle(palette.textPrimary).lineLimit(1)
                Spacer(minLength: 4)
                Text(item.hint)
                    .font(.rafu(10.5, design: .monospaced)).foregroundStyle(palette.textMuted)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(isSelected ? palette.selection : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            if case .active = phase { model.point(at: index) }
        }
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func icon(_ icon: CanvasNoteMenuItem.Icon, _ tint: Color)
        -> some View
    {
        switch icon {
        case .drawn(let icon): CanvasNoteIconView(icon: icon)
        case .letters(let letters):
            Text(letters).font(.rafu(10, weight: .semibold, design: .serif))
        case .agent(let cli): AgentIconView(cli: cli, size: 13, tint: tint)
        }
    }
}

// MARK: - The format bar

@Observable
final class CanvasNoteBarModel {
    var isLink = false
    @ObservationIgnored let perform: (CanvasNoteFormatCommand) -> Void
    @ObservationIgnored let showTurnMenu: () -> Void
    @ObservationIgnored let beginLink: () -> Void
    /// Nil: the user stopped.
    @ObservationIgnored let endLink: (String?) -> Void

    init(
        perform: @escaping (CanvasNoteFormatCommand) -> Void, showTurnMenu: @escaping () -> Void,
        beginLink: @escaping () -> Void, endLink: @escaping (String?) -> Void
    ) {
        self.perform = perform
        self.showTurnMenu = showTurnMenu
        self.beginLink = beginLink
        self.endLink = endLink
    }
}

/// The bar over a selection in a note.
struct CanvasNoteSelectionBar: View {
    @Environment(\.rafuTheme) private var theme
    let model: CanvasNoteBarModel
    @State private var address = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 1) {
            if model.isLink {
                TextField("Paste a link, then Return", text: $address)
                    .textFieldStyle(.plain)
                    .font(.rafu(12))
                    .foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .rafuFrame(width: 190)
                    .background(palette.editorBackground, in: .rect(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(palette.accent, lineWidth: 1)
                    }
                    .focused($isFocused)
                    .onSubmit { model.endLink(address) }
                    .onExitCommand { model.endLink(nil) }
                    .onAppear { isFocused = true }
                    .accessibilityLabel("Link address")
            } else {
                button("Bold", "⌘B", .bold) { Text("B") }
                button("Italic", "⌘I", .italic) { Text("I").italic() }
                button("Strikethrough", nil, .strikethrough) { Text("S").strikethrough() }
                button("Code", "⌘E", .code) { CanvasNoteIconView(icon: .code, size: 15) }
                CanvasNoteBarButton(name: "Link", shortcut: "⌘K", action: model.beginLink) {
                    CanvasNoteIconView(icon: .link, size: 15)
                }
                Rectangle().fill(palette.borderSubtle).rafuFrame(width: 1, height: 16)
                    .padding(.horizontal, 3)
                CanvasNoteBarButton(
                    name: "Turn the block into…", shortcut: nil, action: model.showTurnMenu
                ) {
                    CanvasNoteIconView(icon: .text, size: 15)
                }
            }
        }
        .padding(3)
        .background(palette.elevatedBackground, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(palette.borderSubtle, lineWidth: 1)
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Format")
    }

    private func button(
        _ name: String, _ shortcut: String?, _ command: CanvasNoteFormatCommand,
        @ViewBuilder label: () -> some View
    ) -> some View {
        CanvasNoteBarButton(
            name: name, shortcut: shortcut, action: { model.perform(command) }, label: label)
    }
}

private struct CanvasNoteBarButton<Label: View>: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let name: String
    let shortcut: String?
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .font(.rafu(12.5, weight: .semibold, design: .serif))
                .foregroundStyle(
                    isHovering ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .rafuFrame(width: 24, height: 24)
                .background(isHovering ? theme.palette.hover : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(RafuIconButton.tooltipText(name, shortcut: shortcut))
        .accessibilityLabel(name)
    }
}

// MARK: - The panel

/// Holds the menu or the bar above the window, at the size of the interface
/// and not of the board. It takes no keys, except for the link field.
final class CanvasNotePanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    init(_ content: some View, theme: RafuTheme, title: String) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        setAccessibilityTitle(title)
        contentView = Host(
            rootView: content.rafuTheme(theme).rafuTypeScope().rafuMotionScope())
    }

    /// Puts the panel at `place(size)` in screen points, over `parent`.
    func show(over parent: NSWindow, at place: (CGSize) -> CGPoint) {
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? .zero
        setFrame(CGRect(origin: place(size), size: size), display: true)
        if self.parent !== parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        } else {
            orderFront(nil)
        }
        invalidateShadow()
    }

    func dismiss() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// Where the menu and the bar go. AppKit screen points: y goes up.
nonisolated enum CanvasNotePanelPlace {
    /// Below the text, or above it when there is no room.
    static func menu(_ size: CGSize, anchor: CGRect, screen: CGRect) -> CGPoint {
        var y = anchor.minY - 6 - size.height
        if y < screen.minY + 8 { y = min(anchor.maxY + 6, screen.maxY - 8 - size.height) }
        return CGPoint(x: clamped(anchor.minX, size.width, screen), y: y)
    }

    /// Above the selection and centred on it, or below it at the top.
    static func bar(_ size: CGSize, anchor: CGRect, screen: CGRect) -> CGPoint {
        var y = anchor.maxY + 6
        if y + size.height > screen.maxY - 6 { y = anchor.minY - 8 - size.height }
        return CGPoint(x: clamped(anchor.midX - size.width / 2, size.width, screen), y: y)
    }

    private static func clamped(_ x: CGFloat, _ width: CGFloat, _ screen: CGRect) -> CGFloat {
        max(screen.minX + 8, min(x, screen.maxX - width - 8))
    }
}
