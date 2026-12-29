import AppKit
import JSONRenderCore
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The prototype beside the app, with the same spec and the same width. It runs
/// only with `RAFU_RICH_VIEW_PICS`, a folder that has `states.json` and the
/// pictures of the prototype from headless Chrome.
///
/// The specs go through the real tool call and the real store.
@Suite("Pictures of rich views in replies", .serialized)
@MainActor
struct ChatRichViewPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_RICH_VIEW_PICS"]

    private struct State: Decodable {
        let name: String
        /// Of `ChatRichSamples`; nil for a view that Rafu does not have.
        let spec: String?
        let reply: String
        let width: CGFloat
        let height: CGFloat
        let look: String
        let theme: String
        let patches: Int
        let isWorking: Bool
        let isEarlier: Bool
        let days: Int
        let values: [String: String]
        let sort: String?
        let showsSpec: Bool
    }

    /// 9:41 PM, the time of the prototype.
    private nonisolated static let now = Calendar.current.date(
        bySettingHour: 21, minute: 41, second: 0, of: Date(timeIntervalSince1970: 1_798_020_000))!

    @Test("Prototype at the left, app at the right", .enabled(if: folder != nil))
    func sheets() async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let states = try JSONDecoder().decode(
            [State].self, from: Data(contentsOf: folder.appending(path: "states.json")))
        for state in states { try await draw(state, folder) }
    }

    private func draw(_ state: State, _ folder: URL) async throws {
        let rig = try await ChatRichToolRig(now: { Self.now })
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        var reply = state.reply
        let models = ChatRichViewModels()
        let row = ChatRow.ID.event(.init(sessionID: "s1", line: 1))
        if let spec = state.spec {
            let name = try await rig.make(spec)
            for index in 0..<state.patches {
                let response = try await rig.call([
                    "name": name.rawValue, "patches": ChatRichSamples.patches[index],
                ])
                #expect(response.error == nil)
            }
            let lines = reply.split(separator: "\n", omittingEmptySubsequences: false)
            let place = try #require(lines.firstIndex { $0.hasPrefix("view: ") })
            reply = lines.enumerated().map { $0 == place + 1 ? name.rawValue : String($1) }
                .joined(separator: "\n")
            let view = try #require(await rig.source(name, session: "s1").newestView)
            let part = ChatReplySplitter.parts(of: reply).firstIndex {
                if case .view = $0 { true } else { false }
            }
            let model = models.model(
                for: .init(
                    reference: .init(place: rig.place(), session: "s1", name: name), row: row,
                    part: try #require(part)), view: view, on: rig.board)
            for (path, value) in state.values {
                model.render.write(try JSONPointer(path), .string(value))
            }
            if let sort = state.sort,
                let table = view.spec.spec.elements.first(where: { $0.value.type == "Table" })
            {
                model.sorts[table.key] = .init(column: sort, ascending: false)
            }
            // The last change can wait for its time to draw.
            let source = await rig.source(name, session: "s1")
            #expect(await waitUntil { source.content == .view(view) })
        }
        let look = try #require(["a": ChatViewLook.flat, "b": .card, "c": .tint][state.look])
        let place = rig.place()
        let parts = ChatReplyPartsView(
            parts: ChatReplySplitter.parts(of: reply), views: .tint, agentName: "Claude Code",
            program: .claudeCode, choice: { _ in .earlier },
            rich: { block, source, _, part in
                guard case .view(let name) = block.content else { return nil }
                return ChatRichViewRow(
                    reference: .init(place: place, session: "s1", name: name), title: block.title,
                    source: source, look: look, agentName: "Claude Code", program: .claudeCode,
                    row: row, part: part, board: rig.board,
                    turn: .init(
                        isEarlier: state.isEarlier, isWorking: state.isWorking,
                        date: Self.now.addingTimeInterval(-Double(state.days) * 86_400)),
                    showsSpec: state.showsSpec, openLink: { _ in }, openFile: { _ in },
                    draft: { _ in }, views: rig.views, models: models, now: Self.now)
            })
        let theme = RafuThemeCatalog.resolved(identifier: state.theme, systemScheme: .dark)
        let app = ChatViewRig(
            width: state.width + 20, height: max(state.height, 60) + 60, theme: theme,
            parts.padding(10).environment(\.rafuMotionAllowed, false))
        app.hosting.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        await PreviewRig.settle(app.hosting, 12)
        try sheet(
            left: try #require(
                NSImage(contentsOf: folder.appending(path: "proto/\(state.name).png"))),
            right: try app.image(), width: state.width + 20, height: max(state.height, 60) + 60,
            leftHeight: state.height + 20, theme: theme, title: state.name,
            to: folder.appending(path: "out/rich-view-\(state.name).png"))
    }

    private func sheet(
        left: NSImage, right: NSImage, width: CGFloat, height: CGFloat, leftHeight: CGFloat,
        theme: RafuTheme, title: String, to url: URL
    ) throws {
        let head: CGFloat = 28
        let gap: CGFloat = 16
        let size = CGSize(width: 2 * width + gap, height: height + head)
        let scale: CGFloat = 1.5
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(white: theme.isDark ? 0 : 0.75, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        left.draw(in: CGRect(x: 0, y: height - leftHeight, width: width, height: leftHeight))
        right.draw(in: CGRect(x: width + gap, y: 0, width: width, height: height))
        for (index, name) in ["Prototype", "App"].enumerated() {
            ("\(name)  ·  \(title)" as NSString).draw(
                at: CGPoint(x: CGFloat(index) * (width + gap) + 10, y: height + 7),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: theme.isDark ? NSColor.white : .black,
                ])
        }
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
