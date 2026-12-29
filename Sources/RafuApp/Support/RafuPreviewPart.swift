import SwiftUI

/// A part of the window that an option on the Customize page can change. The
/// live preview on that page finds the part by this name.
nonisolated enum RafuPreviewPart: Hashable, CaseIterable, Sendable {
    case rail, sidebar, titleRow, editor
    /// The terminal card in focus. Each other card but a note is `otherCard`.
    case terminalCard
    case otherCard, noteCard, links, boardBar, emptyBoard, messageField
    case chatRows, composer, modelPicker
    /// The preview reports these itself (`PreviewChatAgentsArea`,
    /// `PreviewBoard`).
    case chatAgents, replies
}

/// The place of each part in the preview window. Only the preview puts it in
/// the environment. In the app it is absent, and `previewPart` adds no view.
@Observable
final class RafuPreviewPartFrames {
    /// The coordinate space that the preview names on its window.
    nonisolated static let space = "rafuPreviewWindow"

    private struct Report: Equatable {
        let owner: UUID
        var frame: CGRect
    }

    /// More than one view can have the same part, such as two cards. The
    /// oldest one counts.
    private var reports: [RafuPreviewPart: [Report]] = [:]

    subscript(part: RafuPreviewPart) -> CGRect? { reports[part]?.first?.frame }

    fileprivate func report(_ frame: CGRect, for part: RafuPreviewPart, by owner: UUID) {
        var list = reports[part] ?? []
        if let index = list.firstIndex(where: { $0.owner == owner }) {
            guard list[index].frame != frame else { return }
            list[index].frame = frame
        } else {
            list.append(Report(owner: owner, frame: frame))
        }
        reports[part] = list
    }

    fileprivate func remove(_ part: RafuPreviewPart, by owner: UUID) {
        reports[part]?.removeAll { $0.owner == owner }
    }
}

extension View {
    /// Names this view for the live preview on the Customize page.
    func previewPart(_ part: RafuPreviewPart) -> some View {
        modifier(RafuPreviewPartMark(part: part, area: nil))
    }

    /// The same for a view that draws in a small area of its own frame. `area`
    /// is in the points of this view, and runs only in a preview.
    func previewPart(_ part: RafuPreviewPart, area: @escaping () -> CGRect) -> some View {
        modifier(RafuPreviewPartMark(part: part, area: area))
    }
}

private struct RafuPreviewPartMark: ViewModifier {
    let part: RafuPreviewPart
    let area: (() -> CGRect)?
    @Environment(RafuPreviewPartFrames.self) private var frames: RafuPreviewPartFrames?

    func body(content: Content) -> some View {
        content.background(alignment: .topLeading) {
            if let frames {
                // A card changes its part when it gets the focus: a new
                // identity reports the new part and removes the old one.
                let reporter = RafuPreviewPartReporter(part: part, frames: frames).id(part)
                if let area {
                    let rect = area()
                    if !rect.isEmpty {
                        reporter
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                } else {
                    reporter
                }
            }
        }
    }
}

private struct RafuPreviewPartReporter: View {
    let part: RafuPreviewPart
    let frames: RafuPreviewPartFrames
    @State private var owner = UUID()

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(RafuPreviewPartFrames.space))
            } action: {
                frames.report($0, for: part, by: owner)
            }
            .onDisappear { frames.remove(part, by: owner) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
