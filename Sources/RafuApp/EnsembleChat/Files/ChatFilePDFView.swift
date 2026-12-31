import PDFKit
import SwiftUI

/// A PDF file, read only. The bytes are the ones that Rafu examined: PDFKit gets no
/// path, and it opens no link and no other file by itself.
struct ChatFilePDFView: NSViewRepresentable {
    let data: Data
    /// Goes up with each new `data`.
    let revision: Int
    let name: String
    let id: ChatOpenFile.ID
    let places: ChatFilePlaces
    let keys: ChatFileKeys
    let background: Color
    /// Escape.
    let leave: () -> Void
    @Environment(\.openURL) private var openURL

    func makeNSView(context: Context) -> ChatFilePDFKitView {
        let view = ChatFilePDFKitView()
        view.id = id
        view.keepPage = { [places] page, id in places.setLine(page, for: id) }
        view.setAccessibilityLabel(name)
        keys.view = view
        update(view)
        if let page = places[id]?.line { view.go(toPage: page) }
        return view
    }

    func updateNSView(_ view: ChatFilePDFKitView, context: Context) { update(view) }

    static func dismantleNSView(_ view: ChatFilePDFKitView, coordinator: ()) { view.close() }

    private func update(_ view: ChatFilePDFKitView) {
        view.leave = leave
        view.links.open = { [openURL] in openURL($0) }
        view.backgroundColor = NSColor(background)
        view.show(data, revision: revision)
    }
}

final class ChatFilePDFKitView: PDFView {
    var id: ChatOpenFile.ID?
    var leave: (() -> Void)?
    var keepPage: ((Int, ChatOpenFile.ID) -> Void)?
    /// Not the view itself: PDFView would then ask itself without an end.
    let links = ChatFilePDFLinks()
    private var revision: Int?

    init() {
        super.init(frame: .zero)
        delegate = links
        displayMode = .singlePageContinuous
        autoScales = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// The page and the zoom stay when the file changes.
    func show(_ data: Data, revision: Int) {
        guard revision != self.revision else { return }
        let isFirst = self.revision == nil
        self.revision = revision
        let page = page
        let scale = autoScales ? nil : scaleFactor
        document = PDFDocument(data: data)
        guard !isFirst else { return }
        if let scale { scaleFactor = scale } else { autoScales = true }
        go(toPage: page)
    }

    /// Starting at 1.
    var page: Int {
        guard let document, let currentPage else { return 1 }
        return document.index(for: currentPage) + 1
    }

    func go(toPage number: Int) {
        guard let document, document.pageCount > 0, number > 1,
            let page = document.page(at: min(number, document.pageCount) - 1)
        else { return }
        layoutDocumentView()
        go(to: page)
    }

    func close() {
        if let id { keepPage?(page, id) }
        document = nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { leave?() } else { super.keyDown(with: event) }
    }
}

/// What a click on a link of the PDF does.
final class ChatFilePDFLinks: NSObject, PDFViewDelegate {
    var open: ((URL) -> Void)?

    /// Only a web address, and only as a link of the chat does.
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        if CanvasWebDestination.isWebAddress(url) { open?(url) }
    }

    /// Another file on this Mac that the PDF names: it does not open.
    func pdfViewOpenPDF(_ sender: PDFView, forRemoteGoToAction action: PDFActionRemoteGoTo) {}
}
