import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The real Ensemble tab in a window that never shows: a click on a tile, the
/// line between two pictures, and the keys of the panel.
@Suite("Ensemble Chat: shared files with the pointer and the keys", .serialized) @MainActor
struct ChatSharedMountedTests {
    private func stage(_ count: Int) async throws -> (WhatsNewChatStills.Stage, ChatSharedFiles) {
        var shared: ChatSharedFiles?
        let stage = try await WhatsNewChatStills.Stage(
            RafuThemeCatalog.indigo,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                )
            ],
            events: { folder in
                let sample = ChatSharedSample(folder: folder)
                let files = ChatSharedFiles(
                    callID: "share", caption: nil,
                    files: try (0..<count).map {
                        try sample.picture("\($0).png", 300, 200, variant: $0 % 2)
                    })
                shared = files
                return [.sharedFiles(files)]
            })
        try stage.mount(CGSize(width: 1_000, height: 600))
        try await stage.rest(8)
        return (stage, try #require(shared))
    }

    private func mouse(
        _ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow
    ) throws {
        // From the top left corner.
        let event = try #require(
            NSEvent.mouseEvent(
                with: type,
                location: CGPoint(
                    x: point.x, y: (window.contentView?.bounds.height ?? 0) - point.y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        window.sendEvent(event)
    }

    private func press(_ code: UInt16, _ stage: WhatsNewChatStills.Stage) throws {
        func find(_ view: NSView) -> ChatFrameKeys.Host? {
            (view as? ChatFrameKeys.Host) ?? view.subviews.lazy.compactMap(find).first
        }
        let host = try #require(find(stage.view))
        host.keyDown(
            with: try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: code)))
    }

    private func open(_ stage: WhatsNewChatStills.Stage, _ shared: ChatSharedFiles) async throws {
        stage.panel.openShared(
            .init(
                shared: shared, index: 0, card: stage.agents[0].id,
                row: .event(ChatFixtures.events([.sharedFiles(shared)])[0].id),
                sessionID: "fixture"))
        try await stage.rest(12)
    }

    @Test("The arrow keys go to the next file and stop at the end, and Escape goes back")
    func keys() async throws {
        let (stage, shared) = try await stage(3)
        defer { stage.close() }
        try await open(stage, shared)
        #expect(stage.window.firstResponder is ChatFrameKeys.Host)
        try press(124, stage)
        #expect(stage.panel.shared?.index == 1)
        try press(124, stage)
        try press(124, stage)
        #expect(stage.panel.shared?.index == 2)
        try press(123, stage)
        #expect(stage.panel.shared?.index == 1)
        try await stage.rest(10)
        try press(53, stage)
        try await stage.rest(10)
        // The tile took the request.
        #expect(stage.panel.sharedFocus == nil)
        #expect(!(stage.window.firstResponder is ChatFrameKeys.Host))
    }

    @Test("With two pictures, the arrow keys move the line")
    func line() async throws {
        let (stage, shared) = try await stage(2)
        defer { stage.close() }
        try await open(stage, shared)
        stage.panel.sharedStage.compare(true)
        try await stage.rest(8)
        try press(124, stage)
        #expect(abs(stage.panel.sharedStage.split - 0.55) < 0.001)
        #expect(stage.panel.shared?.index == 0)
        for _ in 0..<20 { try press(123, stage) }
        #expect(stage.panel.sharedStage.split == 0)
    }

    @Test("A click on a tile opens the panel, and a drag moves the line")
    func pointer() async throws {
        let (stage, _) = try await stage(2)
        defer { stage.close() }
        // SwiftUI gives a drag only to a window that is ordered in. This one is far
        // outside of each display.
        stage.window.styleMask = [.borderless]
        stage.window.setFrame(CGRect(x: -20_000, y: 0, width: 1_000, height: 600), display: false)
        stage.window.orderBack(nil)
        try await stage.rest(10)
        // The first tile: below the header of the chat, at its left.
        try mouse(.leftMouseDown, CGPoint(x: 260, y: 230), in: stage.window)
        try await stage.rest(2)
        try mouse(.leftMouseUp, CGPoint(x: 260, y: 230), in: stage.window)
        try await stage.rest(12)
        #expect(stage.panel.item == .shared && stage.panel.shared?.index == 0)
        stage.panel.sharedStage.compare(true)
        try await stage.rest(8)
        func find(_ view: NSView) -> ChatFrameKeys.Host? {
            (view as? ChatFrameKeys.Host) ?? view.subviews.lazy.compactMap(find).first
        }
        let host = try #require(find(stage.view))
        let pane = host.convert(host.bounds, to: nil)
        let middle = CGPoint(x: pane.midX, y: 600 - pane.midY)
        let start = stage.panel.sharedStage.surface.viewport
        try mouse(.leftMouseDown, middle, in: stage.window)
        for step in 1...5 {
            try mouse(
                .leftMouseDragged, CGPoint(x: middle.x + Double(step) * 12, y: middle.y),
                in: stage.window)
            try await stage.rest(2)
        }
        try mouse(
            .leftMouseUp, CGPoint(x: middle.x + 60, y: middle.y), in: stage.window)
        try await stage.rest(5)
        #expect(stage.panel.sharedStage.split > 0.55)
        // The picture did not move with the line.
        #expect(stage.panel.sharedStage.surface.viewport == start)
        // A drag beside the line moves the picture.
        let split = stage.panel.sharedStage.split
        let side = CGPoint(x: pane.minX + 60, y: middle.y)
        try mouse(.leftMouseDown, side, in: stage.window)
        for step in 1...4 {
            try mouse(
                .leftMouseDragged, CGPoint(x: side.x + Double(step) * 10, y: side.y),
                in: stage.window)
            try await stage.rest(2)
        }
        try mouse(.leftMouseUp, CGPoint(x: side.x + 40, y: side.y), in: stage.window)
        #expect(stage.panel.sharedStage.surface.viewport.x > start.x + 20)
        #expect(stage.panel.sharedStage.split == split)
    }
}
