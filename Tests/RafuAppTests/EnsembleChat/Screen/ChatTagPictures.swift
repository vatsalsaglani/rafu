import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of the tags for the comparison with the prototype. Set
/// `RAFU_CHAT_PICTURES` to a folder.
@Suite(
    "Pictures of the tags in a message", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] != nil))
@MainActor
struct ChatTagPictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] ?? "/nonexistent")
    private static let themes = [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi]
    private static let text =
        "The badge in [Image 3] is not clear. Make it like [Image 1], and keep the row of [Image 2]."

    /// The invented pictures of the prototype.
    private static let drawings = [
        ##"<rect width="300" height="180" fill="#181D29"/><rect x="16" y="30" width="268" height="70" rx="10" fill="#1E2432" stroke="#E3A857" stroke-width="2"/><rect x="30" y="46" width="150" height="8" rx="4" fill="#E7EAF2"/><circle cx="262" cy="80" r="10" fill="#E3A857"/><rect x="16" y="150" width="120" height="8" rx="4" fill="#9AA3B8" opacity=".5"/>"##,
        ##"<rect width="300" height="180" fill="#FAF7F0"/><rect x="16" y="24" width="44" height="120" rx="8" fill="#E4DCCB"/><circle cx="38" cy="48" r="10" fill="#B5532F"/><circle cx="38" cy="80" r="10" fill="#0B7D61"/><rect x="76" y="30" width="190" height="10" rx="5" fill="#2B2F3A"/><rect x="76" y="52" width="140" height="8" rx="4" fill="#565C6A"/><rect x="16" y="150" width="120" height="8" rx="4" fill="#565C6A" opacity=".5"/>"##,
        ##"<rect width="300" height="180" fill="#0C1210"/><rect x="20" y="40" width="260" height="34" rx="8" fill="#1C2621"/><circle cx="44" cy="57" r="9" fill="#E08A63"/><rect x="62" y="52" width="110" height="9" rx="4" fill="#E6ECE4"/><rect x="238" y="47" width="26" height="20" rx="10" fill="#C8D96A"/><rect x="20" y="86" width="260" height="34" rx="8" fill="#1C2621" opacity=".6"/><rect x="16" y="150" width="120" height="8" rx="4" fill="#A3B3A6" opacity=".5"/>"##,
    ]
    private static let names = [
        "pasted-20261229-213252-c7c31777.png", "pasted-20261229-213320-5893ad09.png",
        "pasted-20261229-213418-6e82d212.png",
    ]

    private func pictures(in folder: ChatAttachmentTestFolder) throws -> [URL] {
        try zip(Self.drawings, Self.names).map { drawing, name in
            let svg =
                "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"900\" height=\"540\" viewBox=\"0 0 300 180\">\(drawing)</svg>"
            let image = try #require(NSImage(data: Data(svg.utf8)))
            let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init))
            return try folder.file(
                name, try #require(bitmap.representation(using: .png, properties: [:])))
        }
    }

    private struct Scene {
        let name: String
        var width: CGFloat = 852
        var height: CGFloat = 520
        var isSent = false
        var isLarge = false
        var isFocused = true
        var hasFiles = false
        var isOld = false
    }

    private static let scenes = [
        Scene(name: "field"),
        Scene(name: "field-no-keyboard", isFocused: false),
        Scene(name: "field-420", width: 420),
        Scene(name: "field-large", isLarge: true),
        Scene(name: "field-420-large", width: 420, height: 640, isLarge: true),
        Scene(name: "files", hasFiles: true),
        Scene(name: "sent", isSent: true),
        Scene(name: "sent-420", width: 420, height: 600, isSent: true),
        Scene(name: "sent-420-large", width: 420, height: 760, isSent: true, isLarge: true),
        Scene(name: "sent-old", isSent: true, isOld: true),
    ]

    @Test("The chat")
    func chat() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let urls = try pictures(in: folder)
        let extra = [
            try folder.file("report.pdf"), folder.url.appending(path: "gone.png"),
        ]
        for theme in Self.themes {
            for scene in Self.scenes {
                try await draw(scene, theme: theme, folder: folder, urls: urls, extra: extra)
            }
        }
    }

    private func draw(
        _ scene: Scene, theme: RafuTheme, folder: ChatAttachmentTestFolder, urls: [URL],
        extra: [URL]
    ) async throws {
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)
        let refs = try urls.enumerated().map { index, url in
            try #require(
                ChatAttachmentRef(
                    path: url.path, kind: .image, number: scene.isOld ? nil : index + 1))
        }
        var events: [ChatEvent.Kind] = [
            .agentReply(
                text:
                    "The parser test fails on an empty input. I can correct it when you tell me to."
            ),
            .userMessage(text: "/effort high", attachments: []),
        ]
        if scene.isSent {
            let text = scene.isOld ? "Make the badge clear." : Self.text
            events.append(
                .userMessage(
                    text: ChatAttachmentLine.make(text: text, attachments: refs), attachments: []))
        }
        let conversation = ChatFixtureConversation(
            events: ChatFixtures.events(events), capabilities: .verified(for: .claudeCode))
        let model = ChatScreenModel(files: folder.files)
        if !scene.isSent {
            await model.addFiles(urls).value
            model.draft = Self.text
            if scene.hasFiles {
                await model.addFiles([extra[0]]).value
                try ChatAttachmentTestFolder.picture().write(to: extra[1])
                await model.addFiles([extra[1]]).value
                try FileManager.default.removeItem(at: extra[1])
            }
        }
        var sizes = RafuTextSizes()
        if scene.isLarge { sizes = RafuTextSizes(reading: .large) }
        let view = NSHostingView(
            rootView: EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory([agent]),
                    conversations: ChatFixtureConversations([agent.id: conversation])),
                keptModel: model
            )
            .environment(\.rafuTextSizes, sizes)
            .rafuTypeScope(scene.isLarge ? RafuInterfaceTextSize.larger.scale : 1)
            .environment(\.rafuMotionAllowed, false)
            .environment(\.rafuTheme, theme)
            .environment(\.colorScheme, theme.colorScheme))
        try await save(
            view, size: CGSize(width: scene.width, height: scene.height), theme: theme,
            name: scene.name, focuses: scene.isFocused && !scene.isSent)
    }

    @Test("The field on the board")
    func board() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let urls = try pictures(in: folder)
        for theme in ["indigo", "khadi"] {
            for width in [900.0, 420] {
                let mounted = MountedFieldBoard(
                    .init(showsMessageField: true),
                    [
                        .init(
                            name: "Claude Code", cli: .claudeCode, status: .done,
                            rect: .init(x: 20, y: 40, width: 360, height: 180))
                    ], theme: theme, size: CGSize(width: width, height: 520))
                defer { mounted.close() }
                await mounted.rest()
                await mounted.model.addFiles(urls).value
                mounted.model.draft = Self.text
                mounted.field.requestKeys()
                await mounted.rest()
                await mounted.rest()
                let data = try #require(
                    mounted.bitmap().representation(using: .png, properties: [:]))
                try data.write(
                    to: Self.folder.appending(
                        path: "board\(width == 420 ? "-420" : "")-\(theme).png"))
            }
        }
    }

    @Test("The large view")
    func largeView() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let url = try pictures(in: folder)[2]
        let ref = try #require(ChatAttachmentRef(path: url.path, kind: .image, number: 3))
        guard
            case .new(let preview, let stamp) = await ChatAttachmentThumbnails.load(
                path: ref.path, isPicture: true, known: nil, side: ChatAttachmentPopover.side)
        else { return }
        for theme in Self.themes {
            let view = NSHostingView(
                rootView: ChatAttachmentLargeView(
                    attachment: ref, preview: preview, byteCount: stamp?.byteCount
                )
                .environment(\.rafuTheme, theme))
            try await save(view, size: view.fittingSize, theme: theme, name: "large-view")
        }
    }

    private func save(
        _ view: NSView, size: CGSize, theme: RafuTheme, name: String, focuses: Bool = false
    ) async throws {
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        func find(_ view: NSView) -> ChatMessageTextField? {
            (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
        }
        // The small pictures are read in later turns.
        for turn in 0..<30 {
            view.layoutSubtreeIfNeeded()
            if turn == 10, focuses, let field = find(view) {
                window.makeFirstResponder(field)
                field.editor?.setSelectedRange(NSRange(location: 0, length: 0))
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let scale = 2.0
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: "\(name)-\(theme.isDark ? "indigo" : "khadi").png"))
    }
}
