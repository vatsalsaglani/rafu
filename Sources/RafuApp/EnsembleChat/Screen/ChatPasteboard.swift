import AppKit

/// Reads files and pictures from a pasteboard, for a paste and for a drop.
enum ChatPasteboard {
    enum Item: Equatable {
        case files([URL])
        case picture(Data)
    }

    /// Nil when the pasteboard has text or nothing for a message. It reads no
    /// picture data and no item provider, so it is safe while a drag hovers.
    static func content(of pasteboard: NSPasteboard) -> ChatAttachmentIntake.Content {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        let urls =
            types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
            ? pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] : nil
        let hasPicture = !types.isDisjoint(
            with: MarkdownImagePastePolicy.imageDataTypeIdentifiers)
        guard hasPicture || urls?.isEmpty == false else { return .other }
        return ChatAttachmentIntake.content(
            typeIdentifiers: types, fileURLs: urls ?? [],
            plainText: urls?.isEmpty == false ? nil : pasteboard.string(forType: .string))
    }

    static func item(in pasteboard: NSPasteboard) -> Item? {
        switch content(of: pasteboard) {
        case .files(let urls): .files(urls)
        case .picture(let type):
            pasteboard.data(forType: NSPasteboard.PasteboardType(type)).map(Item.picture)
        case .other: nil
        }
    }
}
