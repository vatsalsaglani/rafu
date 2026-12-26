import Foundation
import RafuCore

/// What an explicit Start of an agent node does: continue its last
/// conversation, start a new one, or nothing. Pure, so each reason has a test.
nonisolated enum CanvasAgentResumePlan: Equatable, Sendable {
    /// Type this one line. It has only the model, the effort and the speed that
    /// the user chose for this start, or the Fast speed that a Codex conversation
    /// had. Else the program keeps the values of its conversation. It never has a
    /// mode: a Codex permission option on a resume ends the Ensemble link.
    case resume(ChatResumePointer, line: String)
    /// Rafu knows no conversation of this program in this node.
    case newConversation
    /// Rafu knows the conversation and cannot continue it. Nothing starts.
    case blocked(Reason)

    enum Reason: CaseIterable, Sendable {
        case unsafeID
        case folderMissing
        case otherFolder
        case otherAccount
        case openElsewhere
        case fileMissing

        /// Each text ends with what the user can do.
        var text: String {
            switch self {
            case .unsafeID: CanvasAgentResumePlan.failed
            case .folderMissing:
                "The folder of the last conversation is not in this workspace. Select Start New Conversation."
            case .otherFolder:
                "The last conversation was in another folder. Select Start New Conversation."
            case .otherAccount:
                "The last conversation used another agent profile. Select that profile, or select Start New Conversation."
            case .openElsewhere:
                "The last conversation is open in another terminal. Select Start New Conversation."
            case .fileMissing:
                "The last conversation is not on this Mac. Select Start New Conversation."
            }
        }
    }

    struct Facts: Sendable {
        var pointer: ChatResumePointer?
        /// The account that the program would use now.
        var account = ChatResumePointer.defaultAccount
        /// The saved folder is a folder of this workspace now.
        var folderIsUsable = true
        /// The folder that the shell starts in.
        var startFolder: String?
        var isOpenElsewhere = false
        var hasFile = true
        /// The choice of the user for this start.
        var request = CanvasAgentConfigureRequest()
    }

    static let failed =
        "Rafu could not resume the last conversation. Select Start New Conversation."

    static func make(_ facts: Facts) -> CanvasAgentResumePlan {
        guard let pointer = facts.pointer else { return .newConversation }
        let key = AgentHistorySessionKey(
            provider: pointer.program.historyProvider, sessionID: pointer.sessionID)
        guard let plain = AgentHistoryResumeCommand.arguments(for: key) else {
            return .blocked(.unsafeID)
        }
        guard facts.folderIsUsable else { return .blocked(.folderMissing) }
        guard let start = facts.startFolder, resolved(start) == resolved(pointer.folder) else {
            return .blocked(.otherFolder)
        }
        guard facts.account == pointer.account else { return .blocked(.otherAccount) }
        guard !facts.isOpenElsewhere else { return .blocked(.openElsewhere) }
        guard facts.hasFile else { return .blocked(.fileMissing) }
        // A choice that the program cannot take never stops the resume.
        let arguments =
            AgentHistoryResumeCommand.arguments(
                for: key, model: facts.request.model, effort: facts.request.effort, mode: nil,
                speed: facts.request.speed)
            ?? plain
        return .resume(pointer, line: AgentHistoryResumeCommand.shellLine(arguments))
    }

    /// True for a resume line of `program`, for any conversation and any option.
    static func isResumeLine(_ line: String, of program: ChatProgram) -> Bool {
        let key = AgentHistorySessionKey(provider: program.historyProvider, sessionID: "x")
        guard let arguments = AgentHistoryResumeCommand.arguments(for: key) else { return false }
        return line.hasPrefix(AgentHistoryResumeCommand.shellLine(arguments).dropLast())
    }

    /// The process reports a folder with its links resolved.
    private static func resolved(_ path: String) -> String {
        URL(filePath: path, directoryHint: .isDirectory).resolvingSymlinksInPath()
            .path(percentEncoded: false)
    }
}
