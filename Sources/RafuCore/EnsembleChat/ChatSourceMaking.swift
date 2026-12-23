import Foundation

/// Makes the live feed of one session.
public protocol ChatSourceMaking: Sendable {
    /// - Parameter startOffset: The byte to read from. It must be zero, or the
    ///   byte after a complete line (`ChatIndexSession.readOffset`). The line
    ///   numbers in `ChatEvent.ID` count from the start of the file in both cases.
    func source(for session: ChatSessionRef, startOffset: Int64) -> any ChatSource
}
