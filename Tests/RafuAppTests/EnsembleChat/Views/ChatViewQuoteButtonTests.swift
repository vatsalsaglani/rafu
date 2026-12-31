import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Selecting a whole native view, or one of its rows, by its quote icon: the
/// bar, the marks, and the row's own click still working. The icon, the number
/// and the flash are the same components as a drag of text uses
/// (`ChatSelectionBar`, `ChatCommentCard`, `ChatQuoteNumberButton`).
@Suite("Quoting a whole native view, or one of its rows", .serialized)
@MainActor
struct ChatViewQuoteButtonTests {
    @MainActor
    private final class Rig {
        let folder: ChatAttachmentTestFolder
        let model: ChatScreenModel
        let spot: ChatReplySpot

        init() throws {
            folder = try ChatAttachmentTestFolder()
            model = ChatScreenModel(files: folder.files)
            spot = ChatReplySpot(card: CanvasCardID(), row: .pending(UUID()))
        }

        func close() { folder.remove() }

        var quoting: ChatReplyQuoting { ChatReplyQuoting(model: model, spot: spot) }

        func block(
            _ sample: (block: ChatViewBlock, source: String), openFile: ((String) -> Void)? = nil
        ) -> some View {
            ChatViewBlockView(
                sample.block, source: sample.source, look: .card, agentName: "Claude Code",
                program: .claudeCode, openFile: openFile
            )
            .environment(\.chatReplyQuoting, quoting)
        }

        func rig(_ sample: (block: ChatViewBlock, source: String)) -> ChatViewRig {
            ChatViewRig(width: 700, block(sample))
        }
    }

    @Test(
        "Each kind has a quote icon in its head, with the text that Copy gives",
        arguments: ChatViewCatalog.kinds)
    func wholeView(kind: ChatViewKind) async throws {
        let rig = try Rig()
        defer { rig.close() }
        let sample = try ChatViewSamples.sample(kind)
        let view = rig.rig(sample)
        let words = await view.words()
        #expect(words.contains("Quote This View"), "\(kind): \(words)")
        #expect(view.press("Quote This View"))
        #expect(rig.model.canQuote)
        rig.model.perform(.add)
        let quote = try #require(rig.model.quotes.quotes.first)
        #expect(quote.text == sample.block.plainText)
        #expect(rig.model.draft.contains(quote.tag))
        // The number of the mark shows in the place of the icon, and reopens the
        // comment.
        let marked = await view.words()
        #expect(marked.contains("Quote 1 in the message"), "\(marked)")
        #expect(view.press("Quote 1 in the message"))
        #expect(rig.model.selection.card?.number == 1)
    }

    @Test(
        "A view with rows has a quote icon on each row, with the view's title before the row",
        arguments: [ChatViewKind.tests, .steps, .files, .facts, .timeline])
    func oneRow(kind: ChatViewKind) async throws {
        let rig = try Rig()
        defer { rig.close() }
        let sample = try ChatViewSamples.sample(kind)
        let view = rig.rig(sample)
        let words = await view.words()
        #expect(words.contains("Quote Row 1"), "\(kind): \(words)")
        #expect(view.press("Quote Row 1"))
        #expect(rig.model.canQuote)
        rig.model.perform(.ask)
        let quote = try #require(rig.model.quotes.quotes.first)
        let expected = try #require(sample.block.plainText(ofRow: 0))
        #expect(quote.text == expected)
        #expect(expected.hasPrefix(sample.block.title ?? sample.block.kind.name))
    }

    @Test("Comparison has the row icon too, in its narrow card layout")
    func compareNarrowRow() async throws {
        let rig = try Rig()
        defer { rig.close() }
        let sample = try ChatViewSamples.sample(.compare)
        // Narrower than the table needs, so the view falls back to one card a row.
        let view = ChatViewRig(width: 300, rig.block(sample))
        let words = await view.words()
        #expect(words.contains("Quote Row 1"), "\(words)")
        #expect(view.press("Quote Row 1"))
        rig.model.perform(.add)
        let quote = try #require(rig.model.quotes.quotes.first)
        #expect(quote.text == sample.block.plainText(ofRow: 0))
    }

    @Test("A press of a file row still opens the file, not the quote bar")
    func fileRowOpens() async throws {
        let rig = try Rig()
        defer { rig.close() }
        let sample = try ChatViewSamples.sample(.files)
        var opened: [String] = []
        let view = ChatViewRig(width: 700, rig.block(sample, openFile: { opened.append($0) }))
        let words = await view.words()
        let path = "Sources/RafuApp/EnsembleChat/Screen/ChatOldDraft.swift"
        #expect(words.contains { $0.hasPrefix(path) })
        #expect(view.press(try #require(words.first { $0.hasPrefix(path) })))
        #expect(opened == [path])
        #expect(rig.model.selection.viewBar == nil)
        #expect(!rig.model.canQuote)
    }

    @Test("A long view goes to a file, as a long run of text does")
    func longViewToFile() async throws {
        let rig = try Rig()
        defer { rig.close() }
        let rows = (0..<40).map {
            "+ Row \($0) | a fact long enough to add up past the inline limit"
        }
        let sample = try ChatViewSamples.view(["facts: A very long view"] + rows)
        let view = rig.rig(sample)
        _ = await view.words()
        #expect(view.press("Quote This View"))
        rig.model.perform(.add)
        let number = try #require(rig.model.quotes.quotes.first?.number)
        var saved = false
        for _ in 0..<100 {
            if rig.model.quotes.quotes.first(where: { $0.number == number })?.filePath != nil {
                saved = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(saved)
    }

    @Test(
        "The icon reserves its place: a row's height does not change when it appears",
        arguments: [ChatViewKind.tests, .steps, .files, .facts, .timeline, .compare])
    func rowHeightSteady(kind: ChatViewKind) throws {
        let rig = try Rig()
        defer { rig.close() }
        let sample = try ChatViewSamples.sample(kind)
        func height(withIcon: Bool) -> CGFloat {
            let plain = ChatViewBlockView(
                sample.block, source: sample.source, look: .card, agentName: "Claude Code",
                program: .claudeCode)
            return withIcon
                ? ChatViewRig(width: 500, plain.environment(\.chatReplyQuoting, rig.quoting)).size
                    .height
                : ChatViewRig(width: 500, plain).size.height
        }
        #expect(height(withIcon: true) == height(withIcon: false), "\(kind)")
    }
}
