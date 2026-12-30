import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// One block for each kind, with the example data of the prototype
/// (`docs/plans/look-and-feel/intelligent-ui/index.html`).
enum ChatViewSamples {
    static let lines: [ChatViewKind: [String]] = [
        .facts: [
            "facts: The published file", "+ Signed | Developer ID", "+ Apple | approved",
            "+ Update feed | offers 0.1.40-beta", "+ Tests | 8,611 passed in the release build",
            "! What's New | does not open: only corrections",
        ],
        .tests: [
            "tests: Release build, serial", "8609 passed | 2 failed | 3 skipped | 107 s",
            "x ChatRestoreTests.restoreAfterRestart | expected 2 rows, got 1 | Tests/RafuAppTests/EnsembleChat/ChatRestoreTests.swift:187",
            "x ChatSendQueueTests.heldLineIsNotTyped | timed out after 10 s | Tests/RafuAppTests/EnsembleChat/ChatSendQueueTests.swift:64",
        ],
        .steps: [
            "steps: Build of the views", "+ Parser and limits | merged",
            "+ Views for the nine kinds | merged", "+ Copy as text | merged",
            "> Choice drafts | tests run now", "- Agent instructions and skills",
        ],
        .files: [
            "files: Branch chat-draft",
            "~ Sources/RafuApp/EnsembleChat/Messaging/ChatSendQueue.swift | +42 -7 | the fault is here, line 118",
            "~ Sources/RafuApp/EnsembleChat/Screen/ChatScreenModel.swift | +18 -3",
            "+ Sources/RafuCore/EnsembleChat/ChatViewBlock.swift | +164",
            "+ Tests/RafuCoreTests/EnsembleChat/ChatViewBlockTests.swift | +212",
            "- Sources/RafuApp/EnsembleChat/Screen/ChatOldDraft.swift | -58",
        ],
        .compare: [
            "compare: The three looks", "Look | Weight | Colour | Best for",
            "Flat | lightest | none | long replies", "> Quiet card | light | none | most replies",
            "Agent colour | medium | of the agent | two agents in one chat",
        ],
        .chart: [
            "chart: New tests in each lane", "Parser | 64", "Views | 118", "Copy as text | 22",
            "Choice drafts | 41",
        ],
        .timeline: [
            "timeline: Release 0.1.40-beta", "+ 20:14 | Build passed | 8,611 tests",
            "+ 20:31 | Apple approved the app", "! 20:40 | GitHub check waits | no Mac was free",
            "+ 20:52 | Published", "> 21:25 | GitHub check ends",
        ],
        .choice: [
            "choice: Which look do you want for views in replies?",
            "a | Flat | no box, part of the text", "> b | Quiet card | thin line, small head",
            "c | Agent colour | tint and stripe",
        ],
        .link: [
            "link",
            "Rafu 0.1.40-beta | https://github.com/example/rafu/releases/tag/v0.1.40-beta | Disk image, 48 MB",
        ],
        .show: ["show: Toolbar", "~ shots/before.png | Before", "~ shots/after.png | After"],
        .view: ["view: Release state", "k7m2q-9xdp4"],
    ]

    static func sample(_ kind: ChatViewKind) throws -> (block: ChatViewBlock, source: String) {
        try view(try #require(lines[kind]))
    }

    /// Goes through the splitter and the parser, as a reply does.
    static func view(_ lines: [String]) throws -> (block: ChatViewBlock, source: String) {
        let parts = ChatReplySplitter.parts(
            of: (["```rafu"] + lines + ["```"]).joined(separator: "\n"))
        guard case .view(let block, let source)? = parts.first, parts.count == 1 else {
            Issue.record("\(parts)")
            throw CocoaError(.coderInvalidValue)
        }
        return (block, source)
    }
}

/// A view in a window that never shows.
@MainActor
final class ChatViewRig {
    let hosting: NSHostingView<AnyView>
    private let window: NSWindow

    init(
        width: CGFloat, height: CGFloat? = nil, theme: RafuTheme = RafuThemeCatalog.indigo,
        reading: AppearanceReadingTextSize = .standard, _ content: some View
    ) {
        HostedMac.simulateIfAsked()
        var sizes = RafuTextSizes()
        sizes.reading = reading
        hosting = NSHostingView(
            rootView: AnyView(
                content.frame(width: width, height: height, alignment: .topLeading)
                    .chatStyled()
                    .rafuTheme(theme)
                    .environment(\.rafuTextSizes, sizes)
                    .environment(\.colorScheme, theme.colorScheme)
                    .background(theme.palette.editorBackground)))
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: height ?? 100)
        window = NSWindow(
            contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        if height == nil {
            let size = CGSize(width: width, height: hosting.fittingSize.height)
            window.setContentSize(size)
            hosting.layoutSubtreeIfNeeded()
        }
    }

    var size: CGSize { hosting.fittingSize }

    /// For content that came after the first layout.
    func fitHeight() {
        window.setContentSize(CGSize(width: hosting.frame.width, height: size.height))
        hosting.layoutSubtreeIfNeeded()
    }

    func png() throws -> Data {
        let bitmap = try #require(PreviewRig.draw(hosting))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    /// What VoiceOver gets. SwiftUI makes its elements only for an assistive
    /// client.
    func words() async -> [String] {
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true),
            with: "AXEnhancedUserInterface")
        for _ in 0..<60 {
            await PreviewRig.settle(hosting, 2)
            let words = elements().flatMap(\.words)
            if words.count > 2 { return words }
        }
        return []
    }

    /// A press of VoiceOver. First `words()`.
    func press(_ name: String) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        for element in elements() where element.words.contains(name) {
            guard element.isButton, element.object.responds(to: selector) else { continue }
            _ = element.object.perform(selector)
            return true
        }
        return false
    }

    private typealias Element = (object: AnyObject, words: [String], isButton: Bool)

    private func elements() -> [Element] {
        func all(_ object: AnyObject, _ depth: Int) -> [Element] {
            func ask(_ name: String) -> Any? {
                let selector = NSSelectorFromString(name)
                guard object.responds(to: selector) else { return nil }
                return object.perform(selector)?.takeUnretainedValue()
            }
            guard depth < 40,
                (object as? any NSAccessibilityProtocol)?.isAccessibilityHidden() != true
            else { return [] }
            let words = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"]
                .compactMap {
                    let answer = ask($0)
                    return (answer as? NSAttributedString)?.string ?? answer as? String
                }.filter { !$0.isEmpty }
            let role = ask("accessibilityRole") as? String
            let children = ask("accessibilityChildren") as? [Any] ?? []
            let isButton = role == "AXButton" || role == "AXLink"
            return [(object, words, isButton)]
                + children.flatMap { all($0 as AnyObject, depth + 1) }
        }
        return all(hosting, 0)
    }

    func image() throws -> NSImage { try #require(NSImage(data: png())) }
}
