import AppKit
import Foundation

@testable import RafuApp

/// A temporary folder with files for the attachment tests, and its own store.
@MainActor
struct ChatAttachmentTestFolder {
    let url: URL
    let files: ChatAttachmentFiles
    let queue = ChatSendQueue()

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "rafu-chat-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        files = ChatAttachmentFiles(
            root: url.appending(path: "Attachments", directoryHint: .isDirectory), queue: queue)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String, _ data: Data = Data("x".utf8)) throws -> URL {
        let file = url.appending(path: name, directoryHint: .notDirectory)
        try data.write(to: file)
        return file
    }

    static func picture(
        width: Int = 4, height: Int = 2, type: NSBitmapImageRep.FileType = .png,
        color: NSColor = .systemTeal
    ) -> Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: type, properties: [:])!
    }

    /// A pasteboard of the test, never the clipboard of the user.
    static func pasteboard(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("rafu-test-\(UUID().uuidString)"))
        pasteboard.clearContents()
        fill(pasteboard)
        return pasteboard
    }
}
