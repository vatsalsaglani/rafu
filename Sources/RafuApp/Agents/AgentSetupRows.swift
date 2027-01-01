import AppKit
import RafuCore
import SwiftUI

/// Pure words, glyphs and button titles of the Setup rows. Each state has a
/// word and a glyph; colour is only a second signal.
nonisolated enum AgentSetupPresentation {
    static func word(_ state: AgentSetupState) -> String {
        switch state {
        case .checking: "Checking"
        case .notConnected: "Not connected"
        case .needsUpdate: "Needs update"
        case .connected: "Connected"
        case .receiving: "Receiving activity"
        }
    }

    static func symbol(_ state: AgentSetupState) -> String {
        switch state {
        case .checking: "ellipsis.circle"
        case .notConnected: "circle.dashed"
        case .needsUpdate: "exclamationmark.triangle"
        case .connected: "checkmark.circle"
        case .receiving: "dot.radiowaves.left.and.right"
        }
    }

    /// The one button of the Connect row; `nil` while Rafu reads the files.
    static func buttonTitle(_ state: AgentSetupState) -> String? {
        switch state {
        case .checking: nil
        case .notConnected: "Connect…"
        case .needsUpdate: "Update…"
        case .connected, .receiving: "Disconnect…"
        }
    }

    /// True when the row's button removes Rafu's entries.
    static func buttonRemoves(_ state: AgentSetupState) -> Bool {
        state == .connected || state == .receiving
    }

    /// One piece, for the line under a row that needs an update.
    static func pieceWord(_ piece: AgentSetupPiece, _ state: AgentSetupPieceState) -> String {
        switch state {
        case .checking: "Checking"
        case .missing: piece == .skills ? "Not installed" : "Not connected"
        case .inPlace: piece == .skills ? "Installed" : "Connected"
        case .outdated: "Needs update"
        }
    }

    /// "Activity: Connected · Skills: Needs update".
    static func piecesLine(_ pieces: [(AgentSetupPiece, AgentSetupPieceState)]) -> String {
        pieces.map { "\($0.0.title): \(pieceWord($0.0, $0.1))" }.joined(separator: " · ")
    }

    /// The label of the Connect row: the pieces it covers.
    static func connectLabel(_ target: AgentSetupTarget) -> String {
        let names = target.pieceNames
        switch names.count {
        case 0: return "Connect"
        case 1: return names[0]
        default:
            return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
        }
    }

    // MARK: Activity and tool entry words (the former Settings rows)

    static func activityWord(_ status: AgentHookSetupModel.Status) -> String {
        switch status {
        case .unknown: "Checking"
        case .notConnected: "Not connected"
        case .connected: "Connected"
        case .receiving: "Receiving activity"
        }
    }

    static func activitySymbol(_ status: AgentHookSetupModel.Status) -> String {
        switch status {
        case .unknown: "ellipsis.circle"
        case .notConnected: "circle.dashed"
        case .connected: "checkmark.circle"
        case .receiving: "dot.radiowaves.left.and.right"
        }
    }

    static func toolsWord(_ status: AntigravityToolServerSetupModel.Status) -> String {
        switch status {
        case .unknown: "Checking"
        case .notConnected: "Not connected"
        case .connected: "Connected"
        case .stale: "Needs update"
        }
    }

    static func toolsSymbol(_ status: AntigravityToolServerSetupModel.Status) -> String {
        switch status {
        case .unknown: "ellipsis.circle"
        case .notConnected: "circle.dashed"
        case .connected: "checkmark.circle"
        case .stale: "exclamationmark.triangle"
        }
    }

    // MARK: Answers from Up next (Claude Code, Antigravity)

    static func answersWord(enabled: Bool, status: AgentHookSetupModel.Status) -> String {
        switch (enabled, status) {
        case (_, .unknown): "Checking"
        case (false, .notConnected): "Off"
        case (true, .notConnected): "On, not connected"
        case (false, .connected), (false, .receiving): "Off, connected"
        case (true, .connected), (true, .receiving): "On, connected"
        }
    }

    static func answersSymbol(_ status: AgentHookSetupModel.Status) -> String {
        switch status {
        case .unknown: "ellipsis.circle"
        case .notConnected: "circle.dashed"
        case .connected, .receiving: "checkmark.circle"
        }
    }

    /// Under the answers row of Antigravity, which answers with no hook too.
    static func hookIsOptionalLine(
        provider: AgentHookProvider, enabled: Bool, status: AgentHookSetupModel.Status
    ) -> String? {
        guard AntigravityAnswerPolicy.allowsTwoSignals, provider == .agy, enabled,
            case .notConnected = status
        else { return nil }
        return
            "Answer hook not connected. Rafu compares the terminal status and the screen. Connect adds another check."
    }

    static let answersNeedsActivity = "Connect Activity first."

    // MARK: Rafu tools for Claude Code and Codex

    static let ensembleToolsWord = "On each Ensemble start"
    static let ensembleToolsHelp =
        "Rafu gives its tools when this agent starts in an Ensemble terminal. Nothing to connect."

    // MARK: Help (the former Settings footers, word for word)

    static let activityHelp =
        "Hooks tell Rafu when an agent works, waits for approval, asks a question, or finishes, also for sessions you run outside Rafu. Rafu keeps session ids, folder paths, tool names, and up to 600 characters of each final reply, on this Mac only. Prompts, tool inputs, and transcripts are discarded. Rafu changes a configuration file only after you review the change, and keeps a backup."

    static let answersHelp =
        "When this is on and the answer hook is connected, Rafu can allow or deny a tool for Claude Code from Up next. Claude Code still shows its own dialog in the terminal, and an answer there works as before. The hook waits for your answer only while Rafu runs and this switch is on."

    /// The signals that Rafu needs decide the words.
    static let antigravityAnswersHelp =
        AntigravityAnswerPolicy.allowsTwoSignals
        ? antigravityTwoSignalHelp : antigravityHookHelp

    private static let antigravityTwoSignalHelp =
        "When this is on, Rafu can allow or deny a command for Antigravity from Up next and the chat. Rafu then presses one number key in that terminal, only when the terminal status and the screen show the same command. Antigravity shortens a long command in its status: the card then shows the text from the screen and says so. Options that save a rule are never offered."

    private static let antigravityHookHelp =
        "When this is on and the answer hook is connected, Rafu can allow or deny a tool for Antigravity from Up next. Rafu then presses one number key in that terminal, only when the terminal, the hook and the screen show the same request. Antigravity has no other way to take an answer. Options that save a rule are never offered."

    static let grokAnswersHelp =
        "When this is on and the answer hook is connected, Rafu can answer a Grok Build permission request or a single-choice question from Up next. Rafu then presses one number key in that terminal, only when the terminal, the hook and the screen show the same request. A Grok Build hook cannot approve a tool, so Grok Build has no other way to take an answer. \"Deny and stop\" also ends the Grok Build turn. Options that save a rule or turn on always-approve mode are never offered. A tool server tool and every other prompt show \"Open terminal\"."

    /// The help text of the answers row of `provider`.
    static func answersHelp(for provider: AgentHookProvider) -> String {
        switch provider {
        case .agy: antigravityAnswersHelp
        case .grok: grokAnswersHelp
        case .claude, .codex: answersHelp
        }
    }

    /// The hook provider whose answers row the Setup group of `cli` shows,
    /// or `nil` for an agent without one.
    static func answersProvider(for cli: ConductorCLIID) -> AgentHookProvider? {
        switch cli {
        case .claudeCode: .claude
        case .antigravity: .agy
        case .grokBuild: .grok
        default: nil
        }
    }

    static let skillsHelp =
        "Connect also installs Rafu's skills (rafu-ensemble, rafu-view, json-render-swift-use and rafu-meetings) in the agent's own skills folder. They teach the agent to use an Ensemble and Rafu's views. Disconnect leaves the skill files in place."

    static let enabledHelp =
        "Off hides this agent from the start lists. It changes nothing in the agent."

    /// The full text of the Setup group's "?" popover for one agent.
    static func helpText(_ target: AgentSetupTarget?) -> String {
        var parts: [String] = []
        if target?.hookProvider != nil { parts.append(activityHelp) }
        if target?.hasToolEntry == true {
            parts.append(
                target?.cli == .grokBuild
                    ? GrokToolServerCopy.footer : EnsembleAntigravityToolsCopy.footer)
        }
        if let target, target.cli == .claudeCode || target.cli == .codex {
            parts.append(ensembleToolsHelp)
        }
        if target?.skillDestination != nil { parts.append(skillsHelp) }
        if target?.cli == .claudeCode { parts.append(answersHelp) }
        if target?.cli == .antigravity { parts.append(antigravityAnswersHelp) }
        if target?.cli == .grokBuild { parts.append(grokAnswersHelp) }
        parts.append(
            "Rafu runs the agent CLIs you already have installed, under your own subscriptions. It never stores, reads, or forwards a sign-in token — log in inside each CLI."
        )
        return parts.joined(separator: "\n\n")
    }
}

/// One line of a Setup group: label, glyph and word, then one trailing
/// control, with an optional muted line below. One accessibility element
/// with the control as its child.
struct AgentSetupRow<Trailing: View>: View {
    let label: String
    var symbol: String?
    var word: String?
    var message: String?
    var help: String?
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            RafuRowOrTwoLines {
                Text(label)
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            } trailing: {
                if let word {
                    HStack(spacing: 4) {
                        if let symbol {
                            Image(systemName: symbol).accessibilityHidden(true)
                        }
                        Text(word).lineLimit(1)
                    }
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize()
                }
                trailing()
            }
            if let message {
                // Selectable: a message can hold a command to copy (the Grok
                // Build tool entry by hand).
                Text(message)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .font(.rafu(.callout))
        .rafuFrame(minHeight: 22)
        .rafuListRow()
        .help(help ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel([label, word].compactMap { $0 }.joined(separator: ", "))
    }
}

/// The rows inside one agent's Setup group, in the order of the plan:
/// Connect (activity, Rafu tools and skills in one reviewed change), Rafu
/// tools for Claude Code and Codex (nothing to connect), Answers from Up
/// next (Claude Code), Default model, Enabled, About.
struct AgentSetupRows: View {
    let cli: ConductorCLIID
    let option: AgentTerminalOption?
    let owner: ObjectIdentifier
    let integration: AgentIntegrationStatusStore
    let conductor: ConductorSettingsModel

    var body: some View {
        if let target = AgentSetupTarget.target(for: cli),
            let state = integration.state(for: cli)
        {
            connectRow(target: target, state: state)
        }
        if cli == .claudeCode || cli == .codex {
            AgentSetupRow(
                label: "Rafu tools", word: AgentSetupPresentation.ensembleToolsWord,
                help: AgentSetupPresentation.ensembleToolsHelp
            ) { EmptyView() }
        }
        if let provider = AgentSetupPresentation.answersProvider(for: cli) {
            AgentAnswersSetupRow(integration: integration, owner: owner, provider: provider)
        }
        if let row = conductor.rows.first(where: { $0.id == cli }) {
            AgentSetupRow(label: "Default model") {
                AgentDefaultModelMenu(row: row, model: conductor)
            }
            AgentSetupRow(label: "Show in start lists", help: AgentSetupPresentation.enabledHelp) {
                Toggle("Show \(row.displayName) in start lists", isOn: conductor.binding(for: cli))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
        aboutRow
    }

    private func connectRow(target: AgentSetupTarget, state: AgentSetupState) -> some View {
        let pieces: [(AgentSetupPiece, AgentSetupPieceState)] = [
            AgentSetupPiece.activity, .tools, .skills,
        ].compactMap { piece in integration.pieceState(piece, for: cli).map { (piece, $0) } }
        let detail =
            state == .needsUpdate ? AgentSetupPresentation.piecesLine(pieces) : nil
        let message = [detail, integration.message(for: cli)].compactMap { $0 }
            .joined(separator: "\n")
        return AgentSetupRow(
            label: AgentSetupPresentation.connectLabel(target),
            symbol: AgentSetupPresentation.symbol(state),
            word: AgentSetupPresentation.word(state),
            message: message.isEmpty ? nil : message,
            help: AgentSetupPresentation.helpText(target)
        ) {
            if let title = AgentSetupPresentation.buttonTitle(state) {
                Button(title) {
                    integration.prepare(
                        cli, removing: AgentSetupPresentation.buttonRemoves(state), owner: owner)
                }
                .controlSize(.small)
                .disabled(integration.isBusy)
                .help(
                    AgentSetupPresentation.buttonRemoves(state)
                        ? "Review and remove Rafu's entries from \(cli.displayName)"
                        : "Review Rafu's changes for \(cli.displayName) before anything is written"
                )
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .contextMenu {
            if state == .needsUpdate {
                Button("Disconnect…") { integration.prepare(cli, removing: true, owner: owner) }
                    .disabled(integration.isBusy)
            }
        }
        .accessibilityActions {
            if state == .needsUpdate {
                Button("Disconnect") { integration.prepare(cli, removing: true, owner: owner) }
            }
        }
    }

    @ViewBuilder
    private var aboutRow: some View {
        let path = option?.installedExecutableURL?.path
        let version = option?.version
        if let path {
            let text = [version.map { "v\($0)" }, ConductorAgentDisplay.abbreviated(path)]
                .compactMap { $0 }.joined(separator: " · ")
            AgentSetupRow(label: "About", word: text, help: path) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Show \(ConductorAgentDisplay.abbreviated(path)) in Finder")
                .accessibilityLabel("Show \(cli.displayName) in Finder")
            }
        }
    }
}

/// Claude Code, Antigravity or Grok Build ▸ Setup ▸ Answers from Up next: the opt-in
/// switch, then the separate, reviewed Connect of the answer hook entry.
private struct AgentAnswersSetupRow: View {
    let integration: AgentIntegrationStatusStore
    let owner: ObjectIdentifier
    let provider: AgentHookProvider

    var body: some View {
        let hooks = integration.hooks
        let name = provider.displayName
        let enabled = hooks.answersEnabled(for: provider)
        let status = hooks.answerStatus(for: provider)
        let canConnect = hooks.canConnectAnswers(for: provider)
        let showsConnect = enabled || status == .connected
        let needsActivity = !canConnect && status != .connected
        let lines = [
            AgentSetupPresentation.hookIsOptionalLine(
                provider: provider, enabled: enabled, status: status),
            showsConnect && needsActivity ? AgentSetupPresentation.answersNeedsActivity : nil,
            integration.answersMessage(for: provider),
        ].compactMap { $0 }
        AgentSetupRow(
            label: "Answers from Up next",
            symbol: AgentSetupPresentation.answersSymbol(status),
            word: AgentSetupPresentation.answersWord(enabled: enabled, status: status),
            message: lines.isEmpty ? nil : lines.joined(separator: "\n"),
            help: AgentSetupPresentation.answersHelp(for: provider)
        ) {
            Toggle(
                "Answer \(name) permission requests from Up next",
                isOn: Binding(
                    get: { hooks.answersEnabled(for: provider) },
                    set: { hooks.setAnswersEnabled($0, for: provider) })
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            if showsConnect {
                if status == .connected {
                    Button("Disconnect…") {
                        integration.prepareAnswers(
                            removing: true, owner: owner, provider: provider)
                    }
                    .controlSize(.small)
                    .disabled(integration.isBusy)
                    .help("Review and remove Rafu's answer hook from \(name)")
                } else {
                    Button("Connect…") {
                        integration.prepareAnswers(
                            removing: false, owner: owner, provider: provider)
                    }
                    .controlSize(.small)
                    .disabled(integration.isBusy || !canConnect)
                    .help("Review and add Rafu's answer hook to \(name)")
                }
            }
        }
    }
}

/// The "?" button of a Setup group: the full text of what Rafu changes and
/// collects, in a popover.
struct AgentSetupHelpButton: View {
    let cli: ConductorCLIID
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label("About \(cli.displayName) setup", systemImage: "questionmark.circle")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .help("What \(cli.displayName) setup changes")
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            ScrollView {
                Text(AgentSetupPresentation.helpText(AgentSetupTarget.target(for: cli)))
                    .font(.rafu(.callout))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(RafuMetrics.space3)
            }
            .rafuFrame(width: 340)
            .rafuFrame(maxHeight: 420)
        }
    }
}
