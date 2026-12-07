import AppKit
import Foundation
import OSLog
import RafuCore
import UniformTypeIdentifiers

/// One log entry of this run, as written to the diagnostics file.
nonisolated struct RafuDiagnosticsEntry: Equatable, Sendable {
    var date: Date
    var level: String
    var category: String
    var message: String
}

/// "Export Diagnostics…" (Help menu): Rafu's own log for this run, as a
/// plain text file. The pure parts (header, line format, limit) are here
/// so tests can check them; `RafuDiagnosticsExporter` does the I/O.
///
/// The log comes from `OSLogStore(scope: .currentProcessIdentifier)`. A
/// `.private` value (and a string with no privacy mark) reads back as
/// `<private>`, so the file has only what Rafu logged as public. Nothing is
/// sent anywhere. See `docs/references/diagnostics-export.md`.
nonisolated enum RafuDiagnosticsLog {
    /// The most entries one file holds: the newest ones are kept.
    static let maximumEntries = 5_000

    /// The subsystems of this run: the bundle id, and the fixed release id
    /// that many Rafu loggers use in every variant.
    static func subsystems(bundleIdentifier: String) -> [String] {
        let fixed = "dev.vatsalsaglani.rafu"
        return bundleIdentifier == fixed ? [fixed] : [bundleIdentifier, fixed]
    }

    /// The text at the top of the file.
    static func header(
        appName: String, bundleIdentifier: String, facts: MeetingDiagnosticsHeader, date: Date
    ) -> String {
        """
        \(appName) Diagnostics
        App: \(appName)
        Version: \(facts.rafuVersion)
        Build: \(facts.rafuBuild)
        Bundle ID: \(bundleIdentifier)
        macOS: \(facts.macOSVersion) (\(facts.macOSBuild))
        Hardware: \(facts.macModel)
        Date: \(timestamp(date))
        This file has Rafu's log for this run. It has no file contents or messages.

        """
    }

    /// One line: time, level, category, message. A line break in a message
    /// becomes a space, so each entry is one line.
    static func format(_ entry: RafuDiagnosticsEntry) -> String {
        let message = entry.message.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return "\(timestamp(entry.date)) [\(entry.level)] [\(entry.category)] \(message)"
    }

    /// The whole file: the header, a count line, and the newest `limit`
    /// entries in time order. `totalSeen` counts every matching entry,
    /// also the ones left out.
    static func render(
        header: String, entries: [RafuDiagnosticsEntry], totalSeen: Int,
        limit: Int = maximumEntries
    ) -> String {
        let kept = entries.suffix(max(0, limit))
        var lines = [header]
        if totalSeen > kept.count {
            lines.append("Entries: \(kept.count) of \(totalSeen) (the newest are kept)")
        } else {
            lines.append("Entries: \(kept.count)")
        }
        lines.append("")
        lines.append(contentsOf: kept.map(format))
        return lines.joined(separator: "\n") + "\n"
    }

    /// The default file name, for example
    /// `Rafu Diagnostics 2026-12-07 15.45.10.txt`. No colon: Finder shows a
    /// colon in a name as a slash.
    static func suggestedFileName(appName: String, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(appName) Diagnostics \(formatter.string(from: date)).txt"
    }

    static func levelName(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        case .undefined: "undefined"
        @unknown default: "unknown"
        }
    }

    /// A bounded tail: keeps the newest `limit` values with amortized O(1)
    /// appends.
    struct Tail<Element> {
        let limit: Int
        private(set) var values: [Element] = []
        private(set) var totalSeen = 0

        init(limit: Int) { self.limit = max(0, limit) }

        mutating func append(_ value: Element) {
            totalSeen += 1
            guard limit > 0 else { return }
            values.append(value)
            if values.count >= limit * 2 { values.removeFirst(values.count - limit) }
        }

        var newest: [Element] { Array(values.suffix(limit)) }
    }

    /// Reads this process's log entries of `subsystems`, off the main actor.
    /// Throws `CancellationError` when the task is cancelled.
    @concurrent
    static func readEntries(subsystems: [String], limit: Int = maximumEntries) async throws -> (
        entries: [RafuDiagnosticsEntry], totalSeen: Int
    ) {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let position = store.position(timeIntervalSinceLatestBoot: 0)
        let predicate = NSCompoundPredicate(
            orPredicateWithSubpredicates: subsystems.map {
                NSPredicate(format: "subsystem == %@", $0)
            })
        let sequence = try store.getEntries(at: position, matching: predicate)
        var tail = Tail<RafuDiagnosticsEntry>(limit: limit)
        var checked = 0
        for case let entry as OSLogEntryLog in sequence {
            checked += 1
            if checked % 512 == 0 { try Task.checkCancellation() }
            tail.append(
                RafuDiagnosticsEntry(
                    date: entry.date, level: levelName(entry.level), category: entry.category,
                    message: entry.composedMessage))
        }
        try Task.checkCancellation()
        return (tail.newest, tail.totalSeen)
    }

    /// ISO 8601 in UTC with milliseconds, for example
    /// `2026-12-07T15:45:10.123Z`.
    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

/// Runs "Export Diagnostics…": reads the log off the main actor, asks for a
/// place with a save panel, and writes the text file. Nothing is written
/// without the save panel, and nothing is sent.
@MainActor
final class RafuDiagnosticsExporter {
    static let shared = RafuDiagnosticsExporter()

    /// The text of the save panel.
    nonisolated static let panelMessage =
        "This file has Rafu's log for this run. It has no file contents or messages. Review it before you share it."

    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    /// Starts one export. A second call while one runs does nothing.
    func run() {
        guard task == nil else { return }
        task = Task(name: "Export diagnostics") {
            await self.export()
            self.task = nil
        }
    }

    /// Stops a running export. Nothing is written.
    func cancel() {
        task?.cancel()
    }

    private func export() async {
        let date = Date()
        let appName = RafuBuildInformation.appName
        let bundleIdentifier =
            Bundle.main.bundleIdentifier ?? RafuBuildInformation.provisionalBundleIdentifier
        let header = RafuDiagnosticsLog.header(
            appName: appName, bundleIdentifier: bundleIdentifier, facts: .current(), date: date)
        let text: String
        do {
            let read = try await RafuDiagnosticsLog.readEntries(
                subsystems: RafuDiagnosticsLog.subsystems(bundleIdentifier: bundleIdentifier))
            text = RafuDiagnosticsLog.render(
                header: header, entries: read.entries, totalSeen: read.totalSeen)
        } catch is CancellationError {
            return
        } catch {
            RafuPopupPresenter.presentMessage(
                title: "Export Diagnostics",
                message: "Rafu could not read its log. No file was written.")
            return
        }
        guard !Task.isCancelled,
            let url = await chooseDestination(
                suggestedName: RafuDiagnosticsLog.suggestedFileName(appName: appName, date: date))
        else { return }
        // A cancel while the save panel was open writes nothing.
        guard !Task.isCancelled else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            RafuPopupPresenter.presentMessage(
                title: "Export Diagnostics", message: "Rafu could not save the diagnostics file.")
        }
    }

    private func chooseDestination(suggestedName: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.message = Self.panelMessage
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.plainText]
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }
}
