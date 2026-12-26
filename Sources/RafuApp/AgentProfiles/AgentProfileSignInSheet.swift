import RafuCore
import SwiftUI

/// What the sign-in sheet runs, for which row.
struct AgentProfileSignInRequest: Identifiable, Equatable {
    let id = UUID()
    let row: AgentProfilesModel.Row
    let action: AgentProfileSignInTerminal.Action
}

/// The phase of the sign-in sheet, with its state line (section 14.7).
enum AgentProfileSignInPhase: Equatable {
    case starting
    case running
    case checking
    case ended(AgentProfileStatus)
    case couldNotStart
    /// A flow Rafu does not start (a Codex API key): the sheet gives the
    /// command for the user's own terminal.
    case notStartedByRafu

    var hasEnded: Bool {
        switch self {
        case .ended, .couldNotStart, .notStartedByRafu: true
        case .starting, .running, .checking: false
        }
    }

    func stateLine(kind: AgentProfileKind, isSignOut: Bool) -> String {
        switch self {
        case .starting:
            return "Starting \(kind.displayName)…"
        case .running:
            return isSignOut
                ? "Follow the steps in the terminal."
                : "Follow the steps in the terminal. A browser window can open."
        case .checking:
            return "Checking the status…"
        case .couldNotStart:
            return "Rafu could not start \(kind.displayName)."
        case .notStartedByRafu:
            return "Rafu does not start this sign-in. Run the command in your own terminal."
        case .ended(let status):
            switch (isSignOut, status.state) {
            case (false, .signedIn):
                return "Signed in. You can close this sheet."
            case (false, _):
                return "The sign-in did not complete. Select Sign In Again or Done."
            case (true, .signedOut):
                return "Signed out. You can close this sheet."
            case (true, .signedIn):
                return "The agent still reports a sign-in. Select Done."
            case (true, let state):
                return
                    "Rafu could not confirm the sign-out (\(AgentProfileStatusPresentation.word(state))). Select Done."
            }
        }
    }
}

/// The exit status line under the state line, so a process that ends at once
/// still shows why. Pure.
nonisolated enum AgentProfileSignInExit {
    /// `nil` while the process has not ended. A stop by the user has no code.
    ///
    /// SwiftTerm reports the raw `waitpid` status, not the exit code: a
    /// process that runs `exit 3` arrives as 768 (verified 2026-11-29 with a
    /// pty child). The low seven bits are a signal number; the next byte is
    /// the exit code.
    static func line(for status: TerminalSessionStatus) -> String? {
        guard case .exited(let raw) = status else { return nil }
        guard let raw else { return "The process was stopped." }
        let signal = raw & 0x7f
        if signal != 0 { return "The process ended with signal \(signal)." }
        return "The process ended with status \((raw >> 8) & 0xff)."
    }
}

/// A sheet with a visible terminal that runs the CLI's own sign-in or
/// sign-out for one profile. The process starts when the sheet opens (the
/// user's button opened it), ends with Stop or when the sheet closes, and is
/// never restored. After it ends, Rafu runs the status check once.
struct AgentProfileSignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rafuTheme) private var theme
    let model: AgentProfilesModel
    let request: AgentProfileSignInRequest
    /// Called once when the sheet closes.
    let onFinished: (AgentProfileSignInPhase) -> Void

    @State private var terminal: AgentProfileSignInTerminal?
    @State private var phase: AgentProfileSignInPhase = .starting
    /// Set when the sheet closes, so a start that was waiting for the
    /// executable makes no terminal after the close.
    @State private var isClosed = false
    @FocusState private var doneFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            header
            pane
            footer
        }
        .padding(RafuMetrics.space5)
        .rafuFrame(width: 640, height: 500, alignment: .top)
        .task { await start() }
        .onChange(of: processHasExited) { _, exited in
            if exited { processEnded() }
        }
        .onChange(of: phase.hasEnded) { _, ended in
            if ended { doneFocused = true }
        }
        .onDisappear {
            isClosed = true
            terminal?.close()
            terminal = nil
            onFinished(phase)
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            AgentProfileIconView(request.row.icon, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rafu(.headline))
                Text(AgentProfileSignIn.abbreviated(folderPath, home: model.home))
                    .font(.rafu(.caption).monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folderPath)
                Text(commandWords + ". Rafu does not read this terminal and does not type in it.")
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var pane: some View {
        if let terminal {
            AgentProfileSignInPane(controller: terminal.controller, theme: theme)
                .equatable()
                .id(terminal.controller.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8).strokeBorder(theme.palette.borderSubtle)
                )
                .accessibilityLabel("Sign-in terminal")
        } else if phase == .notStartedByRafu {
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                Text("Run this command in your own terminal. Rafu has no field for a key.")
                Text(
                    AgentProfileSignIn.apiKeyCommand(
                        folder: request.row.folder, home: model.home)
                )
                .font(.rafu(.body).monospaced())
                .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(theme.palette.editorBackground)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: RafuMetrics.space2) {
            if phase == .checking || phase == .starting {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(phase.stateLine(kind: request.row.kind, isSignOut: isSignOut))
                    .font(.rafu(.callout))
                    .fixedSize(horizontal: false, vertical: true)
                if let exitLine {
                    Text(exitLine)
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Spacer()
            Button {
                terminal?.controller.shutdown()
            } label: {
                RafuButtonText("Stop")
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(phase != .running)
            .help("End the process")
            if canSignInAgain {
                Button {
                    Task { await start() }
                } label: {
                    RafuButtonText("Sign In Again")
                }
            }
            if phase.hasEnded {
                Button {
                    dismiss()
                } label: {
                    RafuButtonText("Done")
                }
                .keyboardShortcut(.defaultAction)
                .focused($doneFocused)
            } else {
                Button {
                    dismiss()
                } label: {
                    RafuButtonText("Done")
                }
                .disabled(true)
            }
        }
    }

    // MARK: State

    private var isSignOut: Bool { request.action == .signOut }

    private var title: String {
        isSignOut ? "Sign out of \(request.row.name)" : "Sign in to \(request.row.name)"
    }

    private var folderPath: String {
        request.row.folder ?? (model.home + "/" + request.row.kind.defaultFolderName)
    }

    private var commandWords: String {
        guard
            let arguments = AgentProfileSignInTerminal.arguments(
                kind: request.row.kind, action: request.action)
        else { return "Rafu does not start this sign-in" }
        return AgentProfileSignIn.commandWords(
            kind: request.row.kind, arguments: arguments, folder: request.row.folder,
            home: model.home)
    }

    private var processHasExited: Bool {
        terminal?.controller.showsShellExitedOverlay ?? false
    }

    /// Read from the controller's own status, so it stays after the view of
    /// the process is gone.
    private var exitLine: String? {
        guard let terminal else { return nil }
        return AgentProfileSignInExit.line(for: terminal.controller.status)
    }

    private var canSignInAgain: Bool {
        guard !isSignOut, case .ended(let status) = phase else { return false }
        return status.state != .signedIn
    }

    private func start() async {
        terminal?.close()
        terminal = nil
        phase = .starting
        let kind = request.row.kind
        let url = await model.executableURL(for: kind)
        guard !isClosed else { return }
        do {
            terminal = try AgentProfileSignInTerminal.make(
                kind: kind, folder: request.row.folder, action: request.action,
                executableURL: url)
            phase = .running
        } catch .flowNotStarted {
            phase = .notStartedByRafu
        } catch {
            phase = .couldNotStart
        }
    }

    private func processEnded() {
        guard phase == .running else { return }
        phase = .checking
        Task {
            let status = await model.checkNow(request.row.target)
            if phase == .checking { phase = .ended(status) }
        }
    }
}

/// The terminal view of the sheet. Equatable on the controller, so a change
/// of the sheet's state line does not update the terminal view, and the last
/// text of the CLI stays readable after it ends. The mount permission turns
/// false once the process has ended, so a later update (a theme change)
/// removes the view rather than starting a second process.
private struct AgentProfileSignInPane: View, Equatable {
    let controller: WorkspaceTerminalController
    let theme: RafuTheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.controller === rhs.controller && lhs.theme.name == rhs.theme.name
    }

    var body: some View {
        TerminalHostView(controller: controller, theme: theme, keepsExitedContent: true)
            .environment(
                \.terminalSurfaceCanMount,
                { [weak controller] in
                    guard let controller else { return false }
                    return !controller.showsShellExitedOverlay
                })
    }
}
