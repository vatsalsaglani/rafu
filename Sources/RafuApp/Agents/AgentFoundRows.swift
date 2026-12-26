import RafuCore
import SwiftUI

/// Plain rows (no `Form` section) for account folders and launcher scripts
/// that Rafu found and that are not profiles yet. The Agents pane lists
/// them under "Found on this Mac".
nonisolated enum AgentFoundPresentation {
    /// What Rafu reads to find folders. Shown as help, word for word from the
    /// former Settings footers.
    static let foldersHelp = "Rafu reads folder names only. It opens no file."
    static let launchersHelp =
        "Rafu reads at most 4 KiB of each claude- or codex- file in ~/.local/bin to find the folder. It keeps and shows nothing else from the file, and changes no file."

    /// The notes under one launcher script.
    static func launcherNotes(
        folderUnderstood: Bool, extraUnsetNames: [String], execsByPath: Bool,
        agent: String
    ) -> [String] {
        var result: [String] = []
        if !folderUnderstood {
            result.append(
                "Rafu could not read the folder from this script. Add the profile by hand.")
        }
        for name in extraUnsetNames {
            result.append("This script also removes \(name). Rafu does not remove it.")
        }
        if execsByPath {
            result.append(
                "This script starts \(agent) by a full path. In an Ensemble terminal it starts with no Rafu tools. Use the node's profile menu there."
            )
        }
        return result
    }
}

/// One folder next to a default one, found by name only.
struct AgentFoundFolderRow: View {
    @Environment(\.rafuTheme) private var theme
    let candidate: AgentProfileDiscovery.Candidate
    let add: () -> Void

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            AgentIconView(cli: candidate.kind.cli, size: 14)
                .rafuFrame(width: 18, height: 18)
                .accessibilityHidden(true)
            Text("~/\(candidate.folderName)")
                .font(.rafu(.callout).monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: RafuMetrics.space1)
            Button("Add as Profile…", action: add)
                .controlSize(.small)
                .accessibilityLabel("Add ~/\(candidate.folderName) as a profile")
        }
        .help("\(candidate.kind.displayName) folder. \(AgentFoundPresentation.foldersHelp)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("~/\(candidate.folderName), \(candidate.kind.displayName) folder")
        .accessibilityAction(named: "Add as Profile") { add() }
    }
}

/// One launcher script in `~/.local/bin`.
struct AgentLauncherScriptRow: View {
    @Environment(\.rafuTheme) private var theme
    let launcher: AgentProfilesModel.FoundLauncher
    let home: String
    let isAdded: Bool
    let add: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
            AgentIconView(cli: launcher.kind.cli, size: 14)
                .rafuFrame(width: 18, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.rafu(.callout).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                ForEach(notes, id: \.self) { note in
                    Text(note)
                        .font(.rafu(.caption))
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: RafuMetrics.space1)
            if isAdded {
                Text("Added")
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
            } else {
                Button("Add as Profile…", action: add)
                    .controlSize(.small)
                    .disabled(launcher.folder == nil)
                    .accessibilityLabel("Add \(launcher.fileName) as a profile")
            }
        }
        .help(AgentFoundPresentation.launchersHelp)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        guard let folder = launcher.folder else { return launcher.fileName }
        return "\(launcher.fileName) → \(AgentProfileSignIn.abbreviated(folder, home: home))"
    }

    private var notes: [String] {
        AgentFoundPresentation.launcherNotes(
            folderUnderstood: launcher.folder != nil,
            extraUnsetNames: launcher.extraUnsetNames,
            execsByPath: launcher.scan.execsByPath,
            agent: launcher.kind.displayName)
    }
}
