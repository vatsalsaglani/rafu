import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of quotes and comments for the comparison with the prototype. Set
/// `RAFU_CHAT_PICTURES` to a folder.
@Suite(
    "Pictures of quotes and comments", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] != nil))
@MainActor
struct ChatQuotePictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] ?? "/nonexistent")

    private enum Scene: String, CaseIterable {
        case bar, code, card, two, sent, long, keys

        var size: CGSize {
            switch self {
            case .two, .long: CGSize(width: 860, height: 860)
            default: CGSize(width: 860, height: 800)
            }
        }
    }

    @Test("The chat")
    func chat() async throws {
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for scene in Scene.allCases {
                try await draw(scene, theme: theme, width: nil)
            }
            for scene in [Scene.bar, .card, .two, .sent] {
                try await draw(scene, theme: theme, width: 420)
            }
            try await draw(.two, theme: theme, width: 420, reading: .large)
        }
    }

    private func draw(
        _ scene: Scene, theme: RafuTheme, width: CGFloat?,
        reading: AppearanceReadingTextSize = .standard
    ) async throws {
        let narrow = width != nil
        let size = width.map { CGSize(width: $0, height: 900) } ?? scene.size
        let rig = try ChatQuoteRig(size: size, theme: theme, reading: reading)
        defer { rig.close() }
        rig.window.looksActive = true
        _ = try await rig.text()
        try await rig.settle(20)
        switch scene {
        case .bar:
            try await rig.select("so a wrong thread count", to: "warning.")
        case .code:
            try await rig.select("// Each dent", to: "reed.perDent")
        case .card:
            try await rig.select("A larger difference", to: "sees reed.half")
            rig.model.perform(.comment)
            _ = try await rig.wait { rig.card?.editor != nil }
            rig.card?.editor?.insertText(
                "Say which half is wrong, and write it to the log too.",
                replacementRange: NSRange(location: 0, length: 0))
        case .two, .sent:
            try await rig.comment(
                "This must stop the run too.", on: "A difference of one is a warning.")
            try await rig.comment(
                "Write a value in the old plans, so that there is one source.",
                on: "The old plans have no reed entry", to: "last run.")
            if scene == .sent {
                rig.send()
                rig.conversation.pending = []
                let line = ChatMessageSender.typedLine(
                    rig.sender.sent[0].text, quotes: rig.sender.quotes[0], frame: nil, target: "",
                    agents: [])
                rig.conversation.events = ChatFixtures.events([
                    .userMessage(text: "Make the loom check the plan.", attachments: []),
                    .agentReply(text: ChatQuoteRig.reply),
                    .userMessage(text: line, attachments: []),
                ])
            }
        case .long:
            try await rig.select("func check(plan", to: "guard plan.threads")
            rig.model.perform(.add)
            try await rig.select("The loom now reads", to: "stops the run, and the operator")
            rig.model.perform(.comment)
            rig.model.putComment("Make this shorter.")
            rig.model.saveQuote(1)
            _ = try await rig.wait { rig.model.addingCount == 0 }
        case .keys:
            rig.model.selectInNewestReply()
            let text = try await rig.text()
            text.keyDown(with: try rig.key("", code: 126))
        }
        try await rig.settle(40)
        let bitmap = try rig.picture()
        let name =
            "\(scene.rawValue)\(narrow ? "-420" : "")\(reading == .large ? "-large" : "")"
        try #require(bitmap.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: "\(name)-\(theme.isDark ? "indigo" : "khadi").png"))
    }
}
