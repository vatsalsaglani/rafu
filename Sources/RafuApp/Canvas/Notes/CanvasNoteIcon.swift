import AppKit
import SwiftUI

/// The line icons of the note menus, drawn as in the prototype
/// (`docs/plans/look-and-feel/notes.html`): 16 units, line width 1.4.
nonisolated enum CanvasNoteIcon: String, CaseIterable, Sendable {
    case text, task, bullets, numbers, quote, note, tip, warning, code, rule, table, diagram
    case mention, link, up, down, duplicate, delete, card, frame, web, terminal
    case image, small, medium, wide, cover, smile, close, eye, file

    fileprivate var paths: String {
        switch self {
        case .text: #"<path d="M3 4h10M8 4v9"/>"#
        case .task:
            #"<rect x="2.5" y="2.5" width="11" height="11" rx="3"/><path d="M5.3 8.2l1.9 1.9 3.5-3.9"/>"#
        case .bullets:
            #"<path d="M6.5 4.5h7M6.5 8h7M6.5 11.5h7"/><path d="M3 4.5h.01M3 8h.01M3 11.5h.01" stroke-width="2.2"/>"#
        case .numbers:
            #"<path d="M6.5 4.5h7M6.5 8h7M6.5 11.5h7M2.4 3.6l.9-.5v3M2.2 10h1.5l-1.5 2.2h1.7"/>"#
        case .quote: #"<path d="M3.5 3v10" stroke-width="2"/><path d="M7 5h6M7 8h6M7 11h4"/>"#
        case .note: #"<circle cx="8" cy="8" r="5.6"/><path d="M8 7.4v3.3M8 5.2v.3"/>"#
        case .tip:
            #"<path d="M5.6 9.7A3.9 3.9 0 1 1 8 10.9M6.4 12.6h3.2M6.9 14h2.2M8 10.9v1.7"/>"#
        case .warning: #"<path d="M8 2.6l5.8 10.2H2.2z"/><path d="M8 6.6v3M8 11.3v.2"/>"#
        case .code: #"<path d="M6 4.5L2.5 8 6 11.5M10 4.5L13.5 8 10 11.5"/>"#
        case .rule: #"<path d="M2 8h12"/>"#
        case .table:
            #"<rect x="2" y="3" width="12" height="10" rx="1.8"/><path d="M2 6.5h12M2 9.8h12M6.4 3v10"/>"#
        case .diagram:
            #"<rect x="2" y="2.5" width="5" height="3.6" rx="1"/><rect x="9" y="9.9" width="5" height="3.6" rx="1"/><path d="M4.5 6.1v2h7v1.8"/>"#
        case .mention:
            #"<circle cx="8" cy="8" r="2.4"/><path d="M10.4 6v2.9a1.5 1.5 0 0 0 3 0V8a5.4 5.4 0 1 0-2.3 4.4"/>"#
        case .link:
            #"<path d="M6.9 9.1a2.5 2.5 0 0 0 3.6 0l1.9-1.9a2.5 2.5 0 0 0-3.6-3.6l-.7.7M9.1 6.9a2.5 2.5 0 0 0-3.6 0L3.6 8.8a2.5 2.5 0 0 0 3.6 3.6l.7-.7"/>"#
        case .up: #"<path d="M8 12.5v-9M4.5 7L8 3.5 11.5 7"/>"#
        case .down: #"<path d="M8 3.5v9M4.5 9L8 12.5 11.5 9"/>"#
        case .duplicate:
            #"<rect x="5.5" y="5.5" width="8" height="8" rx="1.8"/><path d="M3 10.5V4a1.5 1.5 0 0 1 1.5-1.5H11"/>"#
        case .delete:
            #"<path d="M3 4.5h10M6.2 4.5V3h3.6v1.5M4.5 4.5l.6 8.5h5.8l.6-8.5"/>"#
        case .card:
            #"<rect x="2.5" y="3" width="11" height="10" rx="2"/><path d="M5 6.5h6M5 9.2h4"/>"#
        case .frame:
            #"<rect x="2.5" y="3" width="11" height="10" rx="2" stroke-dasharray="2.4 1.8"/>"#
        case .web:
            #"<circle cx="8" cy="8" r="5.6"/><path d="M2.4 8h11.2M8 2.4c2 2 2 9.2 0 11.2M8 2.4c-2 2-2 9.2 0 11.2"/>"#
        case .image:
            #"<rect x="2" y="3" width="12" height="10" rx="2"/><circle cx="5.6" cy="6.4" r="1.1"/><path d="M2.4 11.6l3.4-3 2.4 2 2.1-1.8 3.2 2.8"/>"#
        case .small:
            #"<rect x="2" y="5" width="5" height="6" rx="1.2"/><path d="M10 8h4" opacity=".4"/>"#
        case .medium:
            #"<rect x="2" y="4.5" width="8" height="7" rx="1.2"/><path d="M12.5 8H14" opacity=".4"/>"#
        case .wide: #"<rect x="2" y="4" width="12" height="8" rx="1.2"/>"#
        case .cover:
            #"<rect x="2" y="2.5" width="12" height="5" rx="1.6"/><path d="M3 10.5h10M3 13h6"/>"#
        case .smile:
            #"<circle cx="8" cy="8" r="5.6"/><path d="M5.8 9.4a2.7 2.7 0 0 0 4.4 0M6.2 6.6v.2M9.8 6.6v.2"/>"#
        case .close: #"<path d="M4.2 4.2l7.6 7.6M11.8 4.2l-7.6 7.6"/>"#
        case .eye:
            #"<path d="M1.8 8S4 3.9 8 3.9 14.2 8 14.2 8 12 12.1 8 12.1 1.8 8 1.8 8z"/><circle cx="8" cy="8" r="1.8"/>"#
        case .file: #"<path d="M4 2.5h4.8L12 5.7v7.8H4zM8.8 2.5v3.2H12"/>"#
        case .terminal:
            #"<rect x="2" y="3" width="12" height="10" rx="2"/><path d="M4.8 6.2L6.6 8 4.8 9.8M8.4 10h2.8"/>"#
        }
    }
}

extension CanvasNoteIcon {
    private static var images: [CanvasNoteIcon: NSImage] = [:]

    /// A template image. Each one is made one time, from text in the app.
    var image: NSImage {
        if let image = Self.images[self] { return image }
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 16 16" \
            fill="none" stroke="#000" stroke-width="1.4" stroke-linecap="round" \
            stroke-linejoin="round">\(paths)</svg>
            """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.isTemplate = true
        Self.images[self] = image
        return image
    }
}

/// One icon at a size in points.
struct CanvasNoteIconView: View {
    let icon: CanvasNoteIcon
    var size: CGFloat = 13

    var body: some View {
        Image(nsImage: icon.image).resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
