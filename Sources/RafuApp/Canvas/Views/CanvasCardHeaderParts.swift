import RafuCore
import SwiftUI

/// The state of an agent in a card header: glyph, word and time. State edge
/// drops the word when nothing asks for the user; the glyph, the tooltip and
/// VoiceOver keep the state.
struct CanvasCardStatePill: View {
    @Environment(\.rafuTheme) private var theme
    let status: AgentCardStatus
    let elapsed: String?
    let look: CanvasCardLook
    let palette: CanvasCardPalette

    var body: some View {
        let isAlert = status.needsUser || status == .failed
        HStack(spacing: 4) {
            AgentActivityGlyph(status: status, size: 9, tint: palette.state(status))
            if look.showsStateWord {
                Text(status.word)
                    .font(
                        .rafu(11, weight: isAlert || status == .doneUnread ? .semibold : .regular)
                    )
                    .foregroundStyle(theme.palette.textPrimary)
            }
            if let elapsed {
                Text(elapsed)
                    .font(.rafu(11))
                    .monospacedDigit()
                    .foregroundStyle(
                        look.tintsHeader ? theme.palette.textPrimary : theme.palette.textSecondary)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 7)
        .rafuFrame(height: 18)
        .background(Capsule().fill(background))
        .fixedSize()
        .help([status.word, elapsed].compactMap(\.self).joined(separator: ", "))
        // The value of the card says the state.
        .accessibilityHidden(true)
    }

    private var background: Color {
        if status.needsUser { return palette.attentionFill }
        if status == .failed { return palette.state(status).opacity(0.18) }
        return look.showsStateEdge
            ? palette.state(status).opacity(0.14) : theme.palette.chipBackground
    }
}

/// The state of a plain shell as a glyph, with the number of an exit. A shell
/// that runs shows nothing: its text is on the card.
struct CanvasShellStateMark: View {
    @Environment(\.rafuTheme) private var theme
    let word: String
    let mark: Mark

    nonisolated struct Mark: Equatable, Sendable {
        let symbol: String
        /// The number of an exit that is not zero.
        var code: String?

        static func resolve(status: TerminalPaneStatus, exitCode: Int32?) -> Mark? {
            switch status {
            case .live, .idle: nil
            case .stopped: Mark(symbol: "stop.circle")
            case .unavailable: Mark(symbol: "exclamationmark.triangle")
            case .exited:
                Mark(
                    symbol: "xmark.circle",
                    code: exitCode.flatMap { $0 == 0 ? nil : String($0) })
            }
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: mark.symbol).font(.rafu(10, weight: .semibold))
            if let code = mark.code { Text(code).font(.rafu(11)).monospacedDigit() }
        }
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize()
        .help(word)
        .accessibilityHidden(true)
    }
}

/// A dot after the title of a file card: the file has changes that are not saved.
struct CanvasModifiedDot: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Circle().fill(theme.palette.textSecondary).rafuFrame(width: 7, height: 7)
            .padding(3)
            .contentShape(.rect)
            .help("Modified")
            .accessibilityLabel("Modified")
    }
}

/// A tray with a number while Ensemble messages wait for the agent of this
/// terminal. One click delivers them; after a Deliver that failed a check the
/// icon opens the terminal.
struct CanvasWaitingMessagesButton: View {
    @Environment(\.rafuTheme) private var theme
    let commands: CanvasCardCommands

    var body: some View {
        let count = commands.antigravityWaitingCount
        let nudge = AntigravityMessageNudge.shared
        if count > 0, let action = commands.deliverMessages, let id = commands.terminalControllerID
        {
            let agent = nudge.agentName(for: id)
            let fails = nudge.deliverFails(id)
            RafuIconButton(
                fails
                    ? "Open the \(agent) terminal"
                    : AntigravityMessageNudge.deliverAccessibilityLabel(agentName: agent),
                icon: fails ? "terminal" : "tray.and.arrow.down",
                tooltip: Self.tooltip(count: count, agent: agent, fails: fails),
                size: 22, iconSize: 12, action: action.perform
            )
            .overlay(alignment: .topTrailing) {
                Text(verbatim: "\(count)")
                    .font(.rafu(9, weight: .bold))
                    .foregroundStyle(theme.palette.onAccent)
                    .padding(.horizontal, 3)
                    .rafuFrame(minWidth: 12, minHeight: 12)
                    .background(Capsule().fill(theme.palette.accent))
                    .allowsHitTesting(false)
            }
            .accessibilityValue(AntigravityMessageNudge.badgeText(count: count))
            .fixedSize()
        }
    }

    static func tooltip(count: Int, agent: String, fails: Bool) -> String {
        let waits = AntigravityMessageNudge.badgeText(count: count)
        return fails
            ? "\(waits). Open the terminal: \(agent) does not wait at an empty prompt."
            : "\(waits). Deliver: type one line in this terminal that tells \(agent) to read its Ensemble messages. Rafu types it only when \(agent) waits at an empty prompt."
    }
}

extension WorkspaceTerminalController {
    /// The code that the shell gave to `exit`. SwiftTerm reports the raw
    /// `waitpid` status: 768 for `exit 3`.
    var shellExitCode: Int32? {
        guard case .exited(let status?) = status else { return nil }
        return Self.exitCode(waitStatus: status)
    }

    /// A signal gives 128 and its number, as a shell shows it.
    nonisolated static func exitCode(waitStatus: Int32) -> Int32 {
        let signal = waitStatus & 0x7f
        return signal == 0 ? (waitStatus >> 8) & 0xff : 128 + signal
    }
}
