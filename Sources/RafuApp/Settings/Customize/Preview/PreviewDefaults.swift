import Foundation

/// The defaults of the preview: nothing is stored, and a write does nothing.
/// `@AppStorage` in the hosted views reads it, so no option that the user
/// changed in a real window gets into the preview.
nonisolated final class PreviewDefaults: UserDefaults {
    /// The board that shows its chat.
    private let chatBoard: UUID
    private let modesKey: String

    @MainActor
    init(chatBoard: UUID) {
        self.chatBoard = chatBoard
        modesKey = CanvasViewModeStore.defaultsKey
        // Nil is only for the name of the app or the global domain.
        super.init(suiteName: "dev.rafu.appearance-preview")!
    }

    override func object(forKey defaultName: String) -> Any? {
        guard defaultName == modesKey else { return nil }
        let id = chatBoard.uuidString
        return ["modes": [id: CanvasViewMode.chat.rawValue], "order": [id]] as [String: Any]
    }

    override func dictionary(forKey defaultName: String) -> [String: Any]? {
        object(forKey: defaultName) as? [String: Any]
    }

    override func string(forKey defaultName: String) -> String? { nil }
    override func bool(forKey defaultName: String) -> Bool { false }
    override func set(_ value: Any?, forKey defaultName: String) {}
    override func set(_ value: Bool, forKey defaultName: String) {}
    override func removeObject(forKey defaultName: String) {}
}
