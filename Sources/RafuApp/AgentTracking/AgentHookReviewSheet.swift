import RafuCore
import SwiftUI

/// The review: the exact file, the exact entries, and what is collected.
struct AgentHookReviewSheet: View {
    let change: AgentHookChange
    let isBusy: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RafuSheetHeader(
                icon: "point.3.connected.trianglepath.dotted",
                title: (change.removing ? "Disconnect " : "Connect ")
                    + change.provider.displayName
                    + (change.scope == .answers ? " answers" : ""),
                subtitle: Self.summary(change))
            LabeledContent("File") {
                Text(change.destination.path)
                    .font(.rafu(.callout).monospaced())
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Text(change.removing ? "Rafu removes only these entries:" : "Rafu adds these entries:")
                .font(.rafu(.callout).weight(.semibold))
            ScrollView {
                Text(change.isNoOp ? "No entries to change." : change.preview)
                    .font(.rafu(.caption).monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 240)
            Text(Self.detail(change))
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                    .buttonStyle(RafuSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(change.removing ? "Disconnect" : "Connect") { onConfirm() }
                    .buttonStyle(RafuProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(isBusy)
            }
        }
        .padding(RafuMetrics.sheetPadding)
        .rafuFrame(minWidth: 520)
    }

    static func summary(_ change: AgentHookChange) -> String {
        if change.isNoOp {
            return change.removing
                ? "Rafu's hooks are not in this file." : "Rafu's hooks are already in this file."
        }
        return "\(change.changedEvents.count) hook events change. Other hooks stay as they are."
    }

    /// What the Antigravity `Stop` entry with the message note flag does.
    static let antigravityMessageNoteDetail =
        "At the end of a turn, Rafu can tell Antigravity that Ensemble messages wait. Only in a Rafu Ensemble terminal, and only once for each new message, the Stop hook asks Antigravity to continue and read its messages with Rafu's receive_messages tool. The note is a fixed text: it never holds message text."

    /// What the `Stop` entry does for a view in the last reply (`ReplyViewCheck`).
    static let viewCheckDetail =
        "At the end of a turn in a Rafu Ensemble terminal, it can ask the agent one time to write a view of its reply again, when Rafu cannot draw that view. It says only which block and which line is wrong, and why. Settings, Ensemble, Views in replies turns this off."

    /// What Grok Build's answer entry does, in plain words.
    static let grokAnswersDetail =
        "The hook runs Rafu's helper before every Grok Build tool. The helper prints nothing, so Grok Build decides as it would without the hook, and it never waits. While Rafu runs and the switch is on, the helper writes the tool name and the command, file or question for Rafu, so Up next can show the request. If you choose there, Rafu presses one number key in that terminal, only when the terminal, the hook and the screen show the same request. Rafu reads the number from the screen each time, because Grok Build numbers its options differently in each dialog. Options that save a rule or turn on always-approve mode are never offered."

    /// What Grok Build's activity file does, in plain words.
    static func grokActivityDetail(_ change: AgentHookChange) -> [String] {
        let file = (change.destination.path as NSString).abbreviatingWithTildeInPath
        return [
            "Rafu writes its own file \(file). It reports when a Grok Build session starts, works, asks and ends. At the end of a turn it can tell Grok Build that Ensemble messages wait. It never sends a prompt, a file or a command to Rafu's servers.",
            viewCheckDetail,
            "Grok Build also runs the hooks of your Claude Code settings. That is a Grok Build setting ([compat.claude] hooks), not a Rafu setting.",
        ]
    }

    static func detail(_ change: AgentHookChange) -> String {
        var parts: [String] = []
        if change.before != nil, !change.isNoOp {
            parts.append(
                "Rafu first saves a copy of the file next to it, named \(change.destination.lastPathComponent).rafu-backup-<date>."
            )
        }
        if !change.removing, change.scope == .answers, change.provider == .agy {
            parts.append(
                "The hook runs Rafu's helper before every tool, also in auto mode. The helper answers at once with \"allow\", which leaves Antigravity's own rules in charge: Antigravity still asks when it would ask without the hook. It never waits. While Rafu runs and the switch is on, the helper writes the tool name and the command for Rafu, so Up next can show the request. If you choose Allow or Deny there, Rafu presses one number key in that terminal, only when the terminal, the hook and the screen show the same request. Options that save a rule are never offered. The Antigravity desktop app and editor read the same hooks file, so the hook also runs there and answers \"allow\" there too; their normal questions still appear. If you remove Rafu without Disconnect, Antigravity may block every tool until this entry is removed from the file. Disconnect first."
            )
        } else if !change.removing, change.scope == .answers, change.provider == .grok {
            parts.append(Self.grokAnswersDetail)
        } else if !change.removing, change.scope == .answers {
            parts.append(
                "For each permission request, the hook runs Rafu's helper. While Rafu runs and the switch is on, the helper shows the request in Up next and waits up to five minutes. If you answer there, Rafu tells Claude Code to allow or deny the tool. Claude Code still shows its own dialog in the terminal, and an answer there works as before. When Rafu is not running, the helper exits at once without output."
            )
        } else if change.removing, change.scope == .activity,
            change.provider == .claude || change.provider == .agy || change.provider == .grok,
            change.preview.contains(AgentHookConfiguration.answerFlag)
        {
            parts.append("This also removes the answer hook, which needs activity tracking.")
        }
        if !change.removing, change.scope == .activity, change.provider == .agy {
            parts.append(
                "The hook runs Rafu's helper from Rafu's Application Support folder. It reads the event, writes one small private file for Rafu, and always exits within one second. This file is read by each Antigravity product on this Mac. Rafu ignores events that are not from the command line program. For most events the helper prints an empty JSON object, so it does not change what Antigravity does."
            )
            parts.append(Self.antigravityMessageNoteDetail)
        } else if !change.removing, change.scope == .activity, change.provider == .grok {
            parts.append(contentsOf: Self.grokActivityDetail(change))
        } else if !change.removing, change.scope == .activity {
            parts.append(
                "The hook runs Rafu's helper from Rafu's Application Support folder. It reads the event, writes one small private file for Rafu, and always exits within one second. It prints nothing, with one exception."
            )
            parts.append(Self.viewCheckDetail)
            if change.provider == .codex {
                parts.append("Codex may ask you to trust the new hooks the next time it starts.")
            }
        }
        return parts.joined(separator: " ")
    }
}
