import AppKit
import SwiftUI

/// A small button of a note with one of its own icons, as in the prototype.
struct CanvasNoteIconButton: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let name: String
    let icon: CanvasNoteIcon
    var size: CGFloat = 24
    var iconSize: CGFloat = 15
    var isOn: Bool?
    /// Over a cover: the button needs its own ground.
    var isOnCover = false
    let action: () -> Void

    var body: some View {
        let palette = theme.palette
        Button(action: action) {
            CanvasNoteIconView(icon: icon, size: iconSize)
                .foregroundStyle(
                    isOn == true
                        ? palette.accent
                        : (isHovering || isOnCover ? palette.textPrimary : palette.textSecondary)
                )
                .frame(width: size, height: size)
                .background(
                    isOn == true
                        ? palette.selection
                        : (isHovering
                            ? palette.hover
                            : (isOnCover ? palette.editorBackground.opacity(0.82) : .clear)),
                    in: .rect(cornerRadius: 6)
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }
}

/// Gives its one child a part of the width.
nonisolated private struct CanvasNoteShareLayout: Layout {
    var share: CGFloat

    private func size(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { max(20, $0 * share) }, height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(size(proposal)) ?? .zero
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        subviews.first?.place(at: bounds.origin, proposal: size(proposal))
    }
}

/// A picture in Read mode: its width, its caption, and its tools on hover.
struct CanvasNoteFigure: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motion
    let picture: CanvasNotePicture
    let images: CanvasNotePictureImages
    let layout: CanvasNoteLayout
    let change: (CanvasNotePictureEdits.Change) -> Void
    @State private var isHovering = false
    @State private var dragShare: CGFloat?
    @State private var width: CGFloat = 0
    @State private var caption = ""
    @State private var isShown = true
    @FocusState private var isWriting: Bool

    var body: some View {
        CanvasNoteShareLayout(
            share: layout.isCard ? 1 : dragShare ?? picture.width.share
        ) {
            VStack(alignment: .leading, spacing: 0) {
                image
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
                    }
                    .opacity(isShown ? 1 : 0)
                    .scaleEffect(isShown || motion != .full ? 1 : 0.985)
                    .overlay {
                        if !layout.isCard, isHovering || dragShare != nil {
                            CanvasNotePictureTools(
                                picture: picture, container: width, dragShare: $dragShare,
                                change: change)
                        }
                    }
                captionField
            }
            .contentShape(.rect)
            .onHover { isHovering = $0 }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .padding(.vertical, 6)
        .onAppear {
            _ = images.image(for: picture, isNeeded: true)
            caption = picture.caption
            guard images.fresh.remove(picture.path) != nil else { return }
            isShown = false
            withAnimation(motion.once(.easeOut(duration: 0.2))) { isShown = true }
        }
        .onChange(of: picture) { _, new in
            _ = images.image(for: new, isNeeded: true)
            if !isWriting { caption = new.caption }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(picture.caption.isEmpty ? "Picture" : picture.caption)
    }

    @ViewBuilder private var image: some View {
        if let image = images.image(for: picture), image.size.width > 0 {
            let ratio = image.size.width / max(1, image.size.height)
            if layout.isCard {
                // The card cuts a high picture at its top and bottom.
                Image(nsImage: image).resizable().aspectRatio(ratio, contentMode: .fill)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: 92)
                    .fixedSize(horizontal: false, vertical: true)
                    .clipped()
            } else {
                Image(nsImage: image).resizable().aspectRatio(ratio, contentMode: .fit)
            }
        } else {
            CanvasNoteIconView(icon: .image, size: 16)
                .foregroundStyle(theme.palette.textMuted)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(theme.palette.elevatedBackground)
                .help(
                    images.failed.contains(picture.path)
                        ? "Rafu cannot show this picture: \(picture.path)" : "")
        }
    }

    @ViewBuilder private var captionField: some View {
        let font = Font(NSFont.systemFont(ofSize: layout.body * 0.84))
        if layout.isCard {
            if !picture.caption.isEmpty {
                Text(picture.caption).font(font).foregroundStyle(theme.palette.textSecondary)
                    .padding(.horizontal, 2).padding(.top, 4)
            }
        } else {
            TextField(
                "", text: $caption,
                prompt: Text("Caption")
                    .foregroundStyle(
                        isHovering || isWriting ? theme.palette.textMuted : .clear),
                axis: .vertical
            )
            .lineLimit(1...3)
            .textFieldStyle(.plain).labelsHidden()
            .font(font).foregroundStyle(theme.palette.textSecondary)
            .focused($isWriting)
            .onSubmit(commit)
            .onExitCommand {
                caption = picture.caption
                isWriting = false
            }
            .onChange(of: isWriting) { _, writes in if !writes { commit() } }
            .padding(.horizontal, 2).padding(.top, 4)
            .frame(minHeight: layout.body * 0.84 * 1.4)
            .accessibilityLabel("Caption")
        }
    }

    private func commit() {
        guard caption != picture.caption else { return }
        change(.caption(caption))
    }
}

/// The size buttons, the bin and the handle over a picture. Read mode and Edit
/// mode use the same view.
struct CanvasNotePictureTools: View {
    @Environment(\.rafuTheme) private var theme
    let picture: CanvasNotePicture
    /// The width of the text.
    let container: CGFloat
    @Binding var dragShare: CGFloat?
    let change: (CanvasNotePictureEdits.Change) -> Void
    @GestureState private var start: CGFloat?

    static let toolsSize = CGSize(width: 97, height: 28)

    var body: some View {
        let palette = theme.palette
        Color.clear
            .overlay {
                if dragShare != nil {
                    RoundedRectangle(cornerRadius: 10).stroke(palette.accent, lineWidth: 2)
                        .padding(-2)
                }
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 1) {
                    ForEach(CanvasNotePicture.Width.allCases, id: \.self) { width in
                        CanvasNoteIconButton(
                            name: width.title, icon: width.icon, size: 22,
                            isOn: picture.width == width
                        ) { change(.width(width)) }
                    }
                    CanvasNoteIconButton(name: "Remove the image", icon: .delete, size: 22) {
                        change(.remove)
                    }
                }
                .padding(2)
                .background(palette.elevatedBackground, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(palette.borderSubtle, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
                .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if let dragShare {
                    Text(CanvasNotePicture.Width.nearest(to: dragShare).title)
                        .font(.rafu(10.5, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(palette.accent, in: .rect(cornerRadius: 5))
                        .padding(8)
                }
            }
            .overlay(alignment: .trailing) { handle }
    }

    private var handle: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 3)
                .fill(theme.palette.accent)
                .stroke(theme.palette.editorBackground, lineWidth: 1.5)
                .frame(width: 5.5, height: proxy.size.height * 0.4 + 1.5)
                .frame(width: 10)
                .contentShape(.rect)
                .pointerStyle(.frameResize(position: .trailing))
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating($start) { _, start, _ in
                            start = start ?? picture.width.share
                        }
                        .onChanged { value in
                            guard container > 0 else { return }
                            let share =
                                (start ?? picture.width.share)
                                + value.translation.width / container
                            dragShare = min(1, max(0.2, share))
                        }
                        .onEnded { _ in
                            let width = dragShare.map(CanvasNotePicture.Width.nearest)
                            dragShare = nil
                            if let width, width != picture.width { change(.width(width)) }
                        }
                )
                .help("Drag to change the width")
                .offset(y: proxy.size.height * 0.3)
        }
        .frame(width: 10).offset(x: 5)
        .accessibilityHidden(true)
    }
}

/// `![]()`: the frame that asks for a picture.
struct CanvasNoteEmptyFrame: View {
    @Environment(\.rafuTheme) private var theme
    let layout: CanvasNoteLayout
    let choose: () -> Void

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 8) {
            CanvasNoteIconView(icon: .image, size: 15)
            Text("Paste, drop or choose an image")
                .font(Font(NSFont.systemFont(ofSize: layout.body * 0.88)))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            CanvasNoteIconButton(name: "Choose a file", icon: .file, action: choose)
        }
        .foregroundStyle(palette.textSecondary)
        .padding(.horizontal, 14)
        .frame(height: CanvasNoteDecoration.frameHeight)
        .overlay {
            ForEach([true, false], id: \.self) { isFirst in
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    isFirst ? palette.accent : palette.violet,
                    style: StrokeStyle(
                        lineWidth: 1, dash: [7, 17], dashPhase: isFirst ? 24 : 12))
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Edit mode

/// The tools over a picture in the text view. The rest of the picture lets a
/// click through to the text.
final class CanvasNotePictureToolsHost: NSView {
    private struct Tools: View {
        let picture: CanvasNotePicture
        let container: CGFloat
        let change: (CanvasNotePictureEdits.Change) -> Void
        let dragged: (Bool) -> Void
        @State private var share: CGFloat?

        var body: some View {
            CanvasNotePictureTools(
                picture: picture, container: container, dragShare: $share, change: change
            )
            .onChange(of: share == nil) { _, ended in dragged(!ended) }
            .padding(CanvasNotePictureToolsHost.margin)
        }
    }

    private var host: NSHostingView<AnyView>?
    private(set) var isDragging = false
    private var shown: (picture: CanvasNotePicture, offset: Int, frame: CGRect)?

    fileprivate static let margin: CGFloat = 8

    override var isFlipped: Bool { true }

    func show(
        _ picture: CanvasNotePicture, frame: CGRect, offset: Int, width: CGFloat,
        theme: RafuTheme, change: @escaping (CanvasNotePictureEdits.Change) -> Void
    ) {
        if let shown, shown == (picture, offset, frame) { return }
        shown = (picture, offset, frame)
        self.frame = frame.insetBy(dx: -Self.margin, dy: -Self.margin)
        let view = AnyView(
            Tools(
                picture: picture, container: width, change: change,
                dragged: { [weak self] in self?.isDragging = $0 }
            )
            .id(offset).rafuTheme(theme).rafuTypeScope().rafuMotionScope())
        if let host {
            host.rootView = view
        } else {
            let made = NSHostingView(rootView: view)
            made.sizingOptions = []
            made.autoresizingMask = [.width, .height]
            addSubview(made)
            host = made
        }
        host?.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        let area = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let tools = CanvasNotePictureTools.toolsSize
        let buttons = CGRect(
            x: area.maxX - 6 - tools.width, y: area.minY + 6, width: tools.width,
            height: tools.height)
        let handle = CGRect(
            x: area.maxX - 5, y: area.minY + area.height * 0.3, width: 10,
            height: area.height * 0.4)
        guard buttons.contains(local) || handle.contains(local) else { return nil }
        return super.hitTest(point)
    }
}
