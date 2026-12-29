import AppKit
import RafuCore
import SwiftUI

/// Shows the large view of a file in a popover, for the pointer and for a key.
/// It reads the file first, so that the popover has its final size.
@MainActor
final class ChatAttachmentPopover {
    static let side: CGFloat = 300
    private static let pointDelay: Duration = .milliseconds(300)

    /// The file that shows now, or shows after its picture is read.
    private(set) var shown: ChatAttachmentRef?
    private var popover: NSPopover?
    private var task: Task<Void, Never>?

    func show(
        _ ref: ChatAttachmentRef, at box: CGRect, of view: NSView,
        environment: EnvironmentValues, isPointed: Bool, onClose: (() -> Void)? = nil
    ) {
        close()
        shown = ref
        task = Task { [weak self, weak view] in
            if isPointed { try? await Task.sleep(for: Self.pointDelay) }
            guard !Task.isCancelled else { return }
            let loaded = await ChatAttachmentThumbnails.load(
                path: ref.path, isPicture: ref.kind == .image, known: nil, side: Self.side)
            guard !Task.isCancelled, let self, let view, view.window != nil,
                case .new(let preview, let stamp) = loaded
            else { return }
            let controller = NSHostingController(
                rootView: ChatAttachmentLargeView(
                    attachment: ref, preview: preview, byteCount: stamp?.byteCount
                )
                .rafuTypeScope()
                .environment(\.self, environment))
            controller.sizingOptions = .preferredContentSize
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = !environment.rafuReduceMotion
            popover.contentViewController = controller
            popover.show(relativeTo: box, of: view, preferredEdge: .minY)
            self.popover = popover
        }
    }

    func close() {
        task?.cancel()
        task = nil
        popover?.close()
        popover = nil
        shown = nil
    }

    var isOpen: Bool { popover?.isShown == true }
}

/// The picture, and under it the number, the size and the name.
struct ChatAttachmentLargeView: View {
    let attachment: ChatAttachmentRef
    let preview: ChatAttachmentPreview
    let byteCount: Int64?
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if case .picture(let picture) = preview {
                ChatThumbnailImage(picture: picture, side: ChatAttachmentPopover.side)
            }
            HStack(spacing: 5) {
                if !isPicture {
                    Image(systemName: isMissing ? "questionmark.folder" : "doc")
                        .foregroundStyle(theme.palette.textMuted)
                }
                Text(line).lineLimit(1).truncationMode(.middle)
            }
            if isMissing {
                Text("File not found").foregroundStyle(theme.palette.textPrimary)
            } else if (byteCount ?? 0) > ChatAttachmentIntake.largeByteCount {
                Label(
                    "The agent can need much time and many tokens to read this file.",
                    systemImage: "exclamationmark.triangle"
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.rafu(11))
        .foregroundStyle(theme.palette.textSecondary)
        .frame(maxWidth: ChatAttachmentPopover.side, alignment: .leading)
        .padding(6)
        .background(theme.palette.elevatedBackground)
        .accessibilityElement(children: .combine)
    }

    private var isPicture: Bool { if case .picture = preview { true } else { false } }
    private var isMissing: Bool { if case .missing = preview { true } else { false } }

    /// "Image 1 · 205 KB · pasted-….png", with the number in the text colour.
    private var line: AttributedString {
        var name = AttributedString(attachment.token?.name ?? "")
        name.inlinePresentationIntent = .stronglyEmphasized
        name.foregroundColor = theme.palette.textPrimary
        let rest = [
            byteCount.map { $0.formatted(.byteCount(style: .file)) }, attachment.name,
        ].compactMap(\.self).joined(separator: " · ")
        return attachment.token == nil
            ? AttributedString(rest) : name + " · " + AttributedString(rest)
    }
}

/// A place in a SwiftUI view for the popover.
struct ChatAttachmentPopoverAnchor: NSViewRepresentable {
    enum Reason: Equatable { case pointer, action }

    let attachment: ChatAttachmentRef
    /// Nil closes the popover.
    let reason: Reason?

    final class Anchor: NSView {
        let popover = ChatAttachmentPopover()
        var reason: Reason?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        guard reason != view.reason || (reason != nil && view.popover.shown != attachment) else {
            return
        }
        view.reason = reason
        guard let reason else { return view.popover.close() }
        view.popover.show(
            attachment, at: view.bounds, of: view, environment: context.environment,
            isPointed: reason == .pointer)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.popover.close() }
}
