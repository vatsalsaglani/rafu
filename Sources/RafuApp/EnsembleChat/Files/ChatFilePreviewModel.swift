import Foundation
import Observation
import RafuCore

/// The one file that a view of the side panel shows. The view owns it, so the text
/// and the pictures leave the memory with the view.
@Observable
@MainActor
final class ChatFilePreviewModel {
    enum State: Equatable {
        case empty
        /// The number goes up with each new content.
        case shown(Int)
        case refused(ChatSharedRefusal)
    }

    private(set) var state = State.empty
    /// The text and not the drawing, for a file that has both.
    private(set) var isSource = false
    /// Not observed: a view reads it after `state`.
    @ObservationIgnored private(set) var content: ChatFileContent?
    @ObservationIgnored private var path: String?
    @ObservationIgnored private var count = 0

    /// The lines that the user sees. The face that shows sets it.
    @ObservationIgnored var visibleLines: (@MainActor () -> VisibleLines?)?

    struct VisibleLines: Equatable {
        /// The line at the top of the view, starting at 1.
        let top: Int
        /// The line of the link while it is in view, else the one at the top.
        let best: Int
    }

    /// Shows the file, and then follows it until the task ends. The old content of the
    /// same file stays until the new one is there.
    ///
    /// - Parameter isEdited: The user can type in the editor now. The next key press ends
    ///   this task, so a short wait reads the text one time and not for each key.
    /// - Parameter buffer: See `ChatFileReader.read`.
    func follow(
        _ request: ChatSharedFileRequest, isSource: Bool, isEdited: Bool = false,
        buffer: (@MainActor () -> String?)? = nil
    ) async {
        if path != request.file.path {
            path = request.file.path
            content = nil
            visibleLines = nil
            state = .empty
        }
        self.isSource = isSource
        if let refusal = request.refusal { return refuse(refusal) }
        if isEdited, content != nil { try? await Task.sleep(for: .milliseconds(200)) }
        let changes = ChatFileChanges(path: request.file.path)
        while await changes.next() {
            let answer = await ChatFileReader.read(
                request, buffer: buffer?(), known: content?.checksum)
            guard !Task.isCancelled else { return }
            switch answer {
            case .content(let new):
                content = new
                count += 1
                state = .shown(count)
            case .refused(let refusal): refuse(refusal)
            case .unchanged, .cancelled: break
            }
        }
    }

    private func refuse(_ refusal: ChatSharedRefusal) {
        content = nil
        state = .refused(refusal)
    }

    /// Nil while the model still has another file.
    func content(of file: ChatSharedFile) -> ChatFileContent? {
        guard case .shown = state(of: file) else { return nil }
        return content
    }

    /// Empty while the model still has another file: `follow` starts one step after the
    /// view has the new one.
    func state(of file: ChatSharedFile) -> State {
        // First, so that a view that asks too early still gets the change.
        let state = state
        return path == file.path ? state : .empty
    }

    func showSource(_ isOn: Bool) { isSource = isOn }
}
