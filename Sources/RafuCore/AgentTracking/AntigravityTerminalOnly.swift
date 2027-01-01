import Foundation

/// Why only the terminal can answer an Antigravity question, and the sentence
/// that tells the person. Pure.
public nonisolated enum AntigravityTerminalOnly: Equatable, Sendable {
    /// A command question whose signals do not agree.
    case cannotCheck
    /// The status does not hold the whole command, and the screen did not help.
    case tooLong
    /// Not a command question: Rafu does not know its screen.
    case otherQuestion

    public init(status: AntigravityTerminalStatus) {
        guard status.isPermission, let message = status.message else {
            self = .otherQuestion
            return
        }
        if let command = AntigravityPermissionMatch.command(inStatusMessage: message) {
            let isCut = AntigravityPermissionMatch.isCut(command)
            self = isCut || !status.messageIsExact ? .tooLong : .cannotCheck
        } else {
            self =
                message == AntigravityPermissionMatch.briefMessage ? .cannotCheck : .otherQuestion
        }
    }

    public var sentence: String {
        switch self {
        case .cannotCheck: "Rafu cannot check this request, so you answer it in the terminal."
        case .tooLong: "This command is too long to check here. Answer it in the terminal."
        case .otherQuestion:
            "This kind of question has no buttons in Rafu yet. Answer it in the terminal."
        }
    }
}
