import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Export Diagnostics file")
struct RafuDiagnosticsExportTests {
    private let facts = MeetingDiagnosticsHeader(
        macOSVersion: "27.2.1", macOSBuild: "26B8132", macModel: "Mac17,13",
        rafuVersion: "0.4.0", rafuBuild: "412", rafuVariant: "release",
        timeZoneOffsetSeconds: 0)
    private let date = Date(timeIntervalSince1970: 1_796_000_000)

    @Test("The header names the app, version, build, bundle id, macOS, hardware and date")
    func header() {
        let text = RafuDiagnosticsLog.header(
            appName: "Rafu", bundleIdentifier: "dev.vatsalsaglani.rafu", facts: facts, date: date)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "Rafu Diagnostics")
        #expect(lines.contains("App: Rafu"))
        #expect(lines.contains("Version: 0.4.0"))
        #expect(lines.contains("Build: 412"))
        #expect(lines.contains("Bundle ID: dev.vatsalsaglani.rafu"))
        #expect(lines.contains("macOS: 27.2.1 (26B8132)"))
        #expect(lines.contains("Hardware: Mac17,13"))
        #expect(lines.contains("Date: \(RafuDiagnosticsLog.timestamp(date))"))
        #expect(RafuDiagnosticsLog.timestamp(date).hasSuffix("Z"))
    }

    @Test("An entry is one line: time, level, category, message")
    func entryFormat() {
        let entry = RafuDiagnosticsEntry(
            date: date, level: "notice", category: "ensemble-drop",
            message: "first\nsecond\r\nthird")
        let line = RafuDiagnosticsLog.format(entry)
        #expect(
            line
                == "\(RafuDiagnosticsLog.timestamp(date)) [notice] [ensemble-drop] first second third"
        )
        #expect(!line.contains("\n"))
    }

    @Test("The file keeps the newest entries up to the limit and says how many it left out")
    func limit() {
        let entries = (0..<10).map {
            RafuDiagnosticsEntry(
                date: date.addingTimeInterval(Double($0)), level: "info", category: "c",
                message: "m\($0)")
        }
        let text = RafuDiagnosticsLog.render(
            header: "H\n", entries: entries, totalSeen: 10, limit: 3)
        #expect(text.contains("Entries: 3 of 10 (the newest are kept)"))
        #expect(text.contains("] m7"))
        #expect(text.contains("] m9"))
        #expect(!text.contains("] m6"))

        let all = RafuDiagnosticsLog.render(header: "H\n", entries: entries, totalSeen: 10)
        #expect(all.contains("Entries: 10\n"))
    }

    @Test("The bounded tail keeps the newest values and counts every value")
    func tail() {
        var tail = RafuDiagnosticsLog.Tail<Int>(limit: 4)
        for value in 0..<103 { tail.append(value) }
        #expect(tail.newest == [99, 100, 101, 102])
        #expect(tail.totalSeen == 103)
        #expect(tail.values.count < 8)

        var empty = RafuDiagnosticsLog.Tail<Int>(limit: 0)
        empty.append(1)
        #expect(empty.newest.isEmpty)
        #expect(empty.totalSeen == 1)
    }

    @Test("The default file name has the date and no colon")
    func fileName() {
        let name = RafuDiagnosticsLog.suggestedFileName(appName: "Rafu", date: date)
        #expect(name.hasPrefix("Rafu Diagnostics "))
        #expect(name.hasSuffix(".txt"))
        #expect(!name.contains(":"))
    }

    @Test("The log includes the fixed release subsystem in every variant")
    func subsystems() {
        #expect(
            RafuDiagnosticsLog.subsystems(bundleIdentifier: "dev.vatsalsaglani.rafu")
                == ["dev.vatsalsaglani.rafu"])
        #expect(
            RafuDiagnosticsLog.subsystems(bundleIdentifier: "dev.vatsalsaglani.rafu.lightning")
                == ["dev.vatsalsaglani.rafu.lightning", "dev.vatsalsaglani.rafu"])
    }

    @Test("The save panel text tells the person what the file holds")
    func panelMessage() {
        #expect(
            RafuDiagnosticsExporter.panelMessage
                == "This file has Rafu's log for this run. It has no file contents or messages. Review it before you share it."
        )
    }
}
