import AppKit
import RafuCore
import SwiftUI

/// What the user can do with a shared file, in a menu.
struct ChatSharedFileMenu: View {
    let request: ChatSharedFileRequest
    let notify: (String) -> Void

    var body: some View {
        Button("Show in Finder", systemImage: "folder") {
            ChatSharedFileActions.showInFinder(request, notify: notify)
        }
        .disabled(request.place == .remote)
        if request.file.kind == .image {
            Button("Copy Picture", systemImage: "doc.on.doc") {
                ChatSharedFileActions.copyPicture(request, to: .general, notify: notify)
            }
            .disabled(request.refusal != nil)
        }
        Button("Copy Path", systemImage: "link") {
            ChatSharedFileActions.copyPath(request.file, to: .general)
        }
    }
}

/// Each action comes from a click of the user, and looks at the file first.
@MainActor
enum ChatSharedFileActions {
    @discardableResult
    static func showInFinder(
        _ request: ChatSharedFileRequest, notify: @escaping (String) -> Void,
        reveal: @escaping (URL) -> Void = {
            NSWorkspace.shared.activateFileViewerSelecting([$0])
        }
    ) -> Task<Void, Never>? {
        guard request.place != .remote else { return nil }
        return Task {
            // Finder shows the place of a file that Rafu does not open too.
            guard await exists(request.file.path) else { return notify(message(.gone)) }
            reveal(URL(filePath: request.file.path, directoryHint: .notDirectory))
        }
    }

    static func copyPath(_ file: ChatSharedFile, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(file.path, forType: .string)
    }

    /// One item with the file and with the picture, so that Finder gets the file
    /// and a text program the picture.
    @discardableResult
    static func copyPicture(
        _ request: ChatSharedFileRequest, to pasteboard: NSPasteboard,
        notify: @escaping (String) -> Void
    ) -> Task<Void, Never> {
        Task {
            do {
                let png = try await png(request)
                let item = NSPasteboardItem()
                let url = URL(filePath: request.file.path, directoryHint: .notDirectory)
                item.setString(url.absoluteString, forType: .fileURL)
                item.setData(png, forType: .png)
                pasteboard.clearContents()
                pasteboard.writeObjects([item])
            } catch let refusal as ChatSharedRefusal {
                notify(message(refusal))
            } catch {}
        }
    }

    /// One sentence for a notice. Never the path.
    static func message(_ refusal: ChatSharedRefusal) -> String {
        switch refusal {
        case .needsClick: "Show the picture first."
        case .tooLarge: "This file is larger than 25 MB."
        case .tooManyPixels: "This picture has more than 40 million pixels."
        default: refusal.sentence
        }
    }

    @concurrent private nonisolated static func exists(_ path: String) async -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    @concurrent private nonisolated static func png(_ request: ChatSharedFileRequest) async throws
        -> Data
    {
        guard let png = ChatSharedDecoder.png(try ChatSharedFileAccess.open(request).data()) else {
            throw ChatSharedRefusal.notAPicture
        }
        return png
    }
}
