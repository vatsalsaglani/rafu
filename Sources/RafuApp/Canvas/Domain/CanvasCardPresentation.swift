import Foundation

/// Words shown in card headers and bodies (review 7.1, 7.3). Pure so the
/// glossary stays testable: "Running", "Not running", "Exited (code)".
nonisolated enum CanvasCardPresentation {
    /// `exitCode` is the controller's reported code when the shell has quit.
    static func terminalState(status: TerminalPaneStatus, exitCode: Int32?) -> String {
        switch status {
        case .live, .idle: return "Running"
        case .stopped: return "Not running"
        case .unavailable: return "Unavailable"
        case .exited:
            return exitCode.map { "Exited (\($0))" } ?? "Exited"
        }
    }

    /// A web card made from the default title shows `host:port`.
    static func displayTitle(title: String, content: CanvasCardContent) -> String {
        guard case .web(let destination) = content, title == destination.address else {
            return title
        }
        return destination.siteLabel
    }

    /// The name of a web card. A name that the user or an agent gave wins; else
    /// the title of the loaded page, else the site. The page title is never
    /// saved and never given to an agent.
    static func webTitle(
        cardTitle: String, destination: CanvasWebDestination, pageTitle: String?
    ) -> String {
        guard destination.isAutomaticTitle(cardTitle) else { return cardTitle }
        let words = (pageTitle ?? "").split(whereSeparator: \.isWhitespace)
        let title = String(words.joined(separator: " ").prefix(80))
        return title.isEmpty ? destination.siteLabel : title
    }

    static func shellName(_ shell: TerminalPaneShellChoice) -> String {
        switch shell {
        case .preferredShell: "Default shell"
        case .approvedShellPath(let path): URL(fileURLWithPath: path).lastPathComponent
        }
    }

    static func folderName(_ relativePath: String) -> String {
        relativePath.isEmpty || relativePath == "." ? "Workspace folder" : relativePath
    }

    /// The not-running terminal card's folder line: the folder Start Shell
    /// uses, or, when the saved folder is gone, the workspace-folder fallback
    /// (ADR 0023, 2026-11-15 amendment).
    static func terminalStartFolderLine(
        _ profile: TerminalPaneLaunchProfile, startsInWorkspaceFolder: Bool
    ) -> String {
        startsInWorkspaceFolder
            ? "Saved folder is gone. Starts in the workspace folder."
            : folderName(profile.preferredStartFolder.rawValue)
    }

    /// One line for the 25-50% summary face.
    static func summaryLine(for content: CanvasCardContent, terminalTitle: String?) -> String {
        switch content {
        case .note(let text):
            let tasks = CanvasCardSummaryText.taskCount(in: text)
            let first = CanvasCardSummaryText.firstLine(of: text, limit: 60)
            if let tasks {
                // A note that starts with its tasks has no other first line.
                let isTask = CanvasCardSummaryText.taskCount(in: first) != nil
                return first.isEmpty || isTask ? "\(tasks) tasks" : "\(tasks) tasks · \(first)"
            }
            return first
        case .file(let path), .image(let path):
            return URL(fileURLWithPath: path).lastPathComponent
        case .terminal:
            return terminalTitle ?? ""
        case .web(let destination):
            return displayTitle(title: destination.address, content: content)
        case .mermaid:
            return content.kindName
        case .shape(let shape):
            return shape.label.map { CanvasCardSummaryText.firstLine(of: $0, limit: 60) }
                ?? shape.kind.title
        case .stroke(let stroke):
            return stroke.kind.title
        case .text(let text):
            return CanvasCardSummaryText.firstLine(of: text.text, limit: 60)
        case .frame(let frame):
            return frame.title
        case .serviceIcon(let icon):
            return icon.label
        case .generatedView:
            return "View"
        }
    }

    /// The one line below the title on the 25-50% face. `line` is
    /// `summaryLine`, or the start of a note. A line that repeats the title
    /// gives the kind of the card; for an agent it gives nothing. `state` is the
    /// word of a card that is not an agent ("Not running", "3/5").
    static func compactLine(
        _ line: String, title: String, kind: String, state: String?, isAgent: Bool
    ) -> String {
        let repeats = line == title
        if isAgent { return repeats ? "" : line }
        let parts = [state ?? "", repeats || line.isEmpty ? "" : line].filter { !$0.isEmpty }
        return parts.isEmpty ? kind : parts.joined(separator: " · ")
    }
}
