import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Views in replies: the view", .serialized)
@MainActor
struct ChatViewBlockViewTests {
    /// What the host got.
    private final class Host {
        var links: [URL] = []
        var files: [String] = []
        var answers: [String] = []
        var copies: [String] = []
        var count: Int { links.count + files.count + answers.count + copies.count }
    }

    private func view(
        _ sample: (block: ChatViewBlock, source: String), host: Host?,
        look: ChatViewLook = .tint, choice: ChatViewChoiceState = .open(marked: nil)
    ) -> ChatViewBlockView {
        guard let host else {
            return ChatViewBlockView(
                sample.block, source: sample.source, look: look, agentName: "Claude Code",
                program: .claudeCode, choice: choice)
        }
        return ChatViewBlockView(
            sample.block, source: sample.source, look: look, agentName: "Claude Code",
            program: .claudeCode, choice: choice, openLink: { host.links.append($0) },
            openFile: { host.files.append($0) }, choose: { host.answers.append($0.id) },
            copy: { host.copies.append($0) })
    }

    @Test(
        "Each kind draws at once in each look and width, inside its width",
        arguments: ChatViewCatalog.kinds)
    func draws(kind: ChatViewKind) throws {
        let sample = try ChatViewSamples.sample(kind)
        let host = Host()
        for (index, look) in ChatViewLook.allCases.enumerated() {
            for (place, width) in [CGFloat(700), 400, 240].enumerated() {
                let isEven = (index + place).isMultiple(of: 2)
                let rig = ChatViewRig(
                    width: width, theme: isEven ? RafuThemeCatalog.indigo : RafuThemeCatalog.khadi,
                    reading: isEven ? .large : .standard, view(sample, host: host, look: look))
                #expect(rig.size.height > 40, "\(look), \(width): \(rig.size)")
                #expect(rig.size.width <= width, "\(look), \(width): \(rig.size)")
                #expect(try rig.png().count > 1_000)
            }
        }
        // Drawing called nothing.
        #expect(host.count == 0)
    }

    @Test("Larger reading text makes the view larger")
    func readingSize() throws {
        let sample = try ChatViewSamples.sample(.files)
        let standard = ChatViewRig(width: 700, view(sample, host: nil)).size.height
        let large = ChatViewRig(width: 700, reading: .large, view(sample, host: nil)).size.height
        #expect(large > standard * 1.15)
    }

    @Test("Long words of an agent stay inside the view", arguments: ChatViewKind.allCases)
    func longText(kind: ChatViewKind) throws {
        let long = String(repeating: "abcdefghij", count: 14)
        let lines: [String] =
            switch kind {
            case .facts: ["facts: T", "+ \(long) | \(long)", "b | 2"]
            case .tests: ["tests: T", "1 passed | 1 failed", "x \(long) | \(long) | \(long)"]
            case .steps: ["steps: T", "+ \(long) | \(long)", "- b"]
            case .files:
                ["files: T", "~ \(long.prefix(90))/\(long.prefix(90)) | +999999 -999999 | \(long)"]
            case .compare:
                ["compare: T", "A | B | C", "> \(long) | \(long) | \(long)", "a | b | c"]
            case .chart: ["chart: T", "\(long) | 12", "b | 0"]
            case .timeline: ["timeline: T", "\(long) | \(long) | \(long)", "b | c"]
            case .choice: ["choice: \(long.prefix(80))", "a | \(long) | \(long)", "> b | c"]
            case .show: ["show: \(long.prefix(80))", "\(long).png | \(long)"]
            case .view: ["view: \(long.prefix(80))", "k7m2q-9xdp4"]
            case .link: ["link: T", "\(long) | https://\(long).example/ | \(long)"]
            }
        for width: CGFloat in [700, 400, 240] {
            let size = ChatViewRig(
                width: width, view(try ChatViewSamples.view(lines), host: Host())
            ).size
            #expect(size.width <= width, "\(width): \(size)")
        }
    }

    @Test("A press only calls the closure of the host")
    func presses() async throws {
        let host = Host()
        let choice = ChatViewRig(width: 700, view(try ChatViewSamples.sample(.choice), host: host))
        let words = await choice.words()
        #expect(
            words.contains("Choice from Claude Code: Which look do you want for views in replies?"),
            "\(words)")
        #expect(choice.press("b, Quiet card, thin line, small head, recommended by Claude Code"))
        #expect(host.answers == ["b"])
        #expect(choice.press("Copy as text"))
        #expect(host.copies == [try ChatViewSamples.sample(.choice).block.plainText])

        let link = ChatViewRig(width: 700, view(try ChatViewSamples.sample(.link), host: host))
        _ = await link.words()
        #expect(
            link.press(
                "Rafu 0.1.40-beta, github.com/example/rafu/releases/tag/v0.1.40-beta, Disk image, 48 MB"
            ))
        #expect(
            host.links.map(\.absoluteString) == [
                "https://github.com/example/rafu/releases/tag/v0.1.40-beta"
            ])

        let file = ChatViewRig(
            width: 700,
            view(
                try ChatViewSamples.view([
                    "link: Read", "Decision | docs/a.md", "Page | https://a.example/",
                ]), host: host))
        _ = await file.words()
        #expect(file.press("Decision, file, docs/a.md"))
        #expect(host.files == ["docs/a.md"])
        #expect(host.count == 4)
    }

    @Test("With no closure, no row is a button, and an old question has none")
    func noButtons() async throws {
        let answer = "a, Flat, no box, part of the text"
        let bare = ChatViewRig(width: 700, view(try ChatViewSamples.sample(.choice), host: nil))
        #expect(await bare.words().contains(answer))
        #expect(!bare.press(answer))

        let host = Host()
        for state in [ChatViewChoiceState.earlier, .answered("b")] {
            let rig = ChatViewRig(
                width: 700, view(try ChatViewSamples.sample(.choice), host: host, choice: state))
            let words = await rig.words()
            #expect(words.contains(answer))
            #expect(!rig.press(answer))
            #expect(!words.contains { $0.contains("Your answer goes") })
            #expect(
                words.contains {
                    $0.hasPrefix(state == .earlier ? "An earlier question." : "You answered: b")
                })
        }
        #expect(host.count == 0)

        for kind in [ChatViewKind.files, .link] {
            let rig = ChatViewRig(width: 700, view(try ChatViewSamples.sample(kind), host: nil))
            let words = await rig.words()
            #expect(words.contains("Copy as text"))
            #expect(!words.filter { !$0.contains("text") }.contains { rig.press($0) }, "\(words)")
        }
    }

    @Test("Each mark has its word for VoiceOver")
    func markWords() async throws {
        func words(_ kind: ChatViewKind) async throws -> [String] {
            await ChatViewRig(width: 700, view(try ChatViewSamples.sample(kind), host: nil)).words()
        }
        #expect(try await words(.facts).contains("Signed: Developer ID, good"))
        #expect(try await words(.steps).contains("Choice drafts, now, tests run now"))
        #expect(
            try await words(.files).contains(
                "Sources/RafuApp/EnsembleChat/Screen/ChatOldDraft.swift, removed, 58 lines removed"
            ))
        #expect(
            try await words(.tests).contains {
                $0.hasPrefix("ChatRestoreTests.restoreAfterRestart, failed")
            })
        #expect(
            try await words(.compare).contains(
                "Quiet card, recommended, Weight light, Colour none, Best for most replies"))
        #expect(try await words(.chart).contains("Views: 118"))
        #expect(
            try await words(.timeline).contains(
                "20:40, GitHub check waits, attention, no Mac was free"))
    }

    @Test("The source button shows the text of the agent")
    func source() async throws {
        let sample = try ChatViewSamples.sample(.facts)
        let rig = ChatViewRig(width: 700, view(sample, host: nil))
        _ = await rig.words()
        #expect(rig.press("Show the text that Claude Code wrote"))
        var words: [String] = []
        for _ in 0..<60 where !words.contains(sample.source) { words = await rig.words() }
        #expect(words.contains(sample.source), "\(words)")
        #expect(rig.press("Show the view"))
    }

    @Test("With motion off, a new view is there at once")
    func noMotion() throws {
        let sample = try ChatViewSamples.sample(.chart)
        func picture(isNew: Bool) throws -> Data {
            try ChatViewRig(
                width: 460,
                ChatViewBlockView(
                    sample.block, source: sample.source, look: .card, agentName: "Codex",
                    program: .codex, isNew: isNew
                ).environment(\.rafuMotionLevel, .off)
            ).png()
        }
        #expect(try picture(isNew: true) == picture(isNew: false))
    }

    @Test("The container holds other content too")
    func otherContent() async throws {
        let words = await ChatViewRig(
            width: 500,
            ChatViewContainer(
                heading: .init(title: "Dashboard", icon: .system("square.grid.2x2"), kind: "View"),
                look: .tint, agentName: "Codex", program: .codex
            ) {
                ChatViewChip(text: "3 tabs")
            } content: {
                Text("Other content")
            }
        ).words()
        #expect(words.contains("View from Codex: Dashboard"))
        #expect(words.contains("Other content"))
        #expect(!words.contains("Copy as text"))
    }
}
