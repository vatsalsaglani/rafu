import Foundation
import Testing

@testable import RafuCore

/// The kinds with the example blocks of the prototype.
@Suite("The plain text of a view")
struct ChatViewPlainTextTests {
    struct Sample: Sendable, CustomTestStringConvertible {
        let kind: ChatViewKind
        let block: [String]
        let text: [String]
        var testDescription: String { kind.rawValue }
    }

    static let samples: [Sample] = [
        .init(
            kind: .facts,
            block: [
                "facts: The published file", "+ Signed | Developer ID", "+ Apple | approved",
                "! What's New | does not open: only corrections", "x Feed | old", "Size | 48 MB",
            ],
            text: [
                "The published file", "Signed: Developer ID", "Apple: approved",
                "What's New: does not open: only corrections (attention)", "Feed: old (failed)",
                "Size: 48 MB",
            ]),
        .init(
            kind: .tests,
            block: [
                "tests: Release build, serial", "8609 passed | 2 failed | 3 skipped | 107 s",
                "x A.restore | expected 2 rows, got 1 | Tests/ATests.swift:187",
                "! B.hold | slow",
            ],
            text: [
                "Release build, serial", "2 failed, 8,609 passed, 3 skipped, 107 s",
                "Failed: A.restore - expected 2 rows, got 1 (Tests/ATests.swift:187)",
                "Check: B.hold - slow",
            ]),
        .init(
            kind: .steps,
            block: [
                "steps: Release", "+ Build | 6 min 12 s", "x Tests | 2 failed", "> Sign",
                "- Publish", "! Examine",
            ],
            text: [
                "Release", "1. [done] Build - 6 min 12 s", "2. [failed] Tests - 2 failed",
                "3. [now] Sign", "4. [not yet] Publish", "5. [attention] Examine",
            ]),
        .init(
            kind: .files,
            block: [
                "files: Branch chat-draft", "~ Sources/A.swift | +42 -7 | the fault is here",
                "+ Sources/B.swift | +164", "- Sources/C.swift | -58", "~ D.swift | +0 -0",
            ],
            text: [
                "Branch chat-draft", "changed Sources/A.swift +42 -7 - the fault is here",
                "added Sources/B.swift +164", "removed Sources/C.swift -58", "changed D.swift",
            ]),
        .init(
            kind: .compare,
            block: [
                "compare: The three looks", "Look | Weight | Colour", "Flat | lightest | none",
                "> Quiet card | light | none",
            ],
            text: [
                "The three looks", "Flat: Weight lightest; Colour none",
                "Quiet card (recommended): Weight light; Colour none",
            ]),
        .init(
            kind: .chart,
            block: ["chart: New tests in each lane", "Parser | 64", "Views | 118"],
            text: ["New tests in each lane", "Parser: 64", "Views: 118"]),
        .init(
            kind: .timeline,
            block: [
                "timeline: Release", "+ 20:14 | Build passed | 8,611 tests",
                "! 20:40 | GitHub check waits | no Mac was free", "x 20:45 | Stopped",
                "> 21:25 | GitHub check ends",
            ],
            text: [
                "Release", "20:14  Build passed - 8,611 tests",
                "20:40  GitHub check waits - no Mac was free (attention)",
                "20:45  Stopped (failed)", "21:25  GitHub check ends",
            ]),
        .init(
            kind: .choice,
            block: [
                "choice card: Which look?", "a | Flat | no box", "> b | Quiet card",
                "c | Agent colour",
            ],
            text: [
                "Which look?", "a) Flat - no box", "b) Quiet card (recommended)",
                "c) Agent colour",
            ]),
        .init(
            kind: .link,
            block: [
                "link", "Rafu 0.1.40-beta | https://github.com/example/rafu | Disk image, 48 MB",
                "Decision record | docs/decisions/0079.md",
            ],
            text: [
                "Rafu 0.1.40-beta: https://github.com/example/rafu - Disk image, 48 MB",
                "Decision record: docs/decisions/0079.md",
            ]),
        .init(
            kind: .show,
            block: [
                "show: Toolbar", "~ shots/a.png | Before", "~ /tmp/b.png", "cedar.wav", "tour.mp4",
            ],
            text: ["Shown: Toolbar, 1 sound, 1 video, 2 files"]),
        .init(
            kind: .view, block: ["view: Release state", "k7m2q-9xdp4"],
            text: ["View: Release state"]),
    ]

    @Test("Each kind is read, and gives its plain lines", arguments: samples)
    func plain(_ sample: Sample) throws {
        let block = try ChatViewParser.parse(sample.block)
        #expect(block.kind == sample.kind)
        #expect(block.plainText == sample.text.joined(separator: "\n"))
    }

    @Test("There is an example of each kind")
    func allKinds() {
        #expect(Self.samples.map(\.kind) == ChatViewKind.allCases)
    }

    @Test("The text of one row has the title before it, for the quote of a row", arguments: samples)
    func rowText(_ sample: Sample) throws {
        let block = try ChatViewParser.parse(sample.block)
        var offset = block.title == nil ? 0 : 1
        if case .tests(let result) = block.content {
            offset = sample.text.count - result.failures.count
        }
        let rows = sample.text.dropFirst(offset)
        for (index, line) in rows.enumerated() {
            #expect(block.plainText(ofRow: index) == "\(block.title ?? block.kind.name): \(line)")
        }
        #expect(block.plainText(ofRow: rows.count) == nil)
    }

    @Test("The first row of a test run is the first failed test, not the counts")
    func testRowText() throws {
        let sample = try #require(Self.samples.first { $0.kind == .tests })
        let block = try ChatViewParser.parse(sample.block)
        guard case .tests(let result) = block.content else {
            Issue.record("not a test run")
            return
        }
        for (index, failure) in result.failures.enumerated() {
            let text = try #require(block.plainText(ofRow: index))
            #expect(text.contains(failure.name), "\(text)")
        }
    }

    @Test("Each mark has a word")
    func markWords() {
        for kind in ChatViewKind.allCases {
            for mark in kind.rules.marks { #expect(!mark.word(in: kind).isEmpty) }
        }
    }

    @Test("A whole reply is its text, its views and its wrong blocks in order")
    func reply() {
        let reply =
            "\n Result first. \n\n```rafu\nchart\na | 1\nb | 2\n```\n\n```rafu\ngantt\n```\nEnd.\n"
        #expect(
            ChatReplySplitter.parts(of: reply).plainText
                == "Result first.\n\na: 1\nb: 2\n\n```rafu\ngantt\n```\n\nEnd.")
    }
}
