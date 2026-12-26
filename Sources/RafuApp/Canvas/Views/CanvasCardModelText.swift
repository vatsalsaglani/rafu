import RafuCore
import SwiftUI

/// "Opus 5.6 · High" in the header of an agent card. A leaf view: the terminal
/// signal it reads does not draw the header again.
struct CanvasCardModelText: View {
    @Environment(\.rafuTheme) private var theme
    let card: CanvasCard
    let board: CanvasBoardState
    let controller: WorkspaceTerminalController?
    let session: WorkspaceSession
    /// The live preview gives the text; then nothing is read.
    var standIn: String?
    let isShown: Bool
    private let models = CanvasCardModels.shared

    var body: some View {
        if let standIn {
            label(standIn)
        } else if let controller {
            let key = CanvasCardModels.Key(ChatTerminalSignal(controller))
            ZStack {
                if let key, let text = models.text(of: card.id, program: key.program) {
                    label(text)
                }
            }
            .task(id: key) {
                guard let key else { return }
                await models.refresh(
                    key, at: CanvasAgentProfilePlace(board: board, card: card.id, session: session))
            }
        }
    }

    /// The model and the effort, else the model alone, else nothing: a cut
    /// name ("S…") says nothing.
    private func label(_ text: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text)
            Text(Self.short(text))
            Color.clear.frame(width: 0, height: 0)
        }
        .font(.rafu(11))
        .foregroundStyle(theme.palette.textSecondary)
        .lineLimit(1)
        .help("Model and effort: \(text)")
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityHidden(!isShown)
    }

    nonisolated static func short(_ text: String) -> String {
        text.components(separatedBy: " · ").first ?? text
    }
}

/// The model of the agent on each card, in memory only. A card asks one time
/// for a session and again when a turn starts or ends.
@Observable
@MainActor
final class CanvasCardModels {
    static let shared = CanvasCardModels()

    /// The part of a terminal's state that can change the model.
    nonisolated struct Key: Hashable, Sendable {
        let controllerID: UUID
        let generation: Int
        let program: ChatProgram
        let sessionID: String?
        let shellProcessID: Int32
        let state: AgentSessionState?

        init?(_ signal: ChatTerminalSignal) {
            guard let program = signal.program, let shell = signal.shellProcessID else {
                return nil
            }
            switch program {
            case .claudeCode, .codex: guard signal.knownSessionID != nil else { return nil }
            case .antigravity, .grokBuild: break
            }
            controllerID = signal.controllerID
            generation = signal.generation
            self.program = program
            sessionID = signal.knownSessionID
            shellProcessID = shell
            state = signal.hookState
        }
    }

    private var settings: [CanvasCardID: ChatAgentSettings] = [:]

    func text(of card: CanvasCardID, program: ChatProgram) -> String? {
        guard let settings = settings[card], settings.program == program else { return nil }
        return Self.text(settings)
    }

    nonisolated static func text(_ settings: ChatAgentSettings) -> String {
        [
            ChatAgentSettingsText.modelName(settings.model),
            settings.effort.map(ChatStartForm.effortName),
        ].compactMap(\.self).joined(separator: " · ")
    }

    func refresh(_ key: Key, at place: CanvasAgentProfilePlace) async {
        let resumes = CanvasAgentResumes.current
        let locations = resumes.locations(
            key.program, account: resumes.accountInUse(at: place, program: key.program))
        let found = await Self.read(key, locations: locations)
        // An unknown model keeps the last one of the same program.
        guard !Task.isCancelled, let found, settings[place.card] != found else { return }
        settings[place.card] = found
    }

    @concurrent
    private nonisolated static func read(_ key: Key, locations: AgentHistoryLocations) async
        -> ChatAgentSettings?
    {
        var processes: [Int32] = []
        if key.sessionID == nil {
            processes = await ChatAgentProcesses.find(
                shellProcessID: key.shellProcessID, program: key.program)
        }
        let lookup = await ChatSessionFinder(locations: locations).find(
            key.program, agentProcessIDs: processes, sessionID: key.sessionID)
        guard case .found(let session) = lookup, !Task.isCancelled else { return nil }
        if key.program == .grokBuild {
            return await GrokSessionFacts.current(
                sessionID: session.sessionID, locations: locations)?.settings
        }
        return await ChatSessionSettings.newest(in: session)
    }
}
