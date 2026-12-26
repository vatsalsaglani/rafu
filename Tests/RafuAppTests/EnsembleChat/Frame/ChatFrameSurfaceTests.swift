import AppKit
import RafuCore
import Testing

@testable import RafuApp

/// Real mouse and key events on the real side panel.
@Suite("A frame in the side panel: mouse and keyboard", .serialized)
@MainActor
struct ChatFrameSurfaceTests {
    private func mounted() async throws -> (MountedFramePanel, CanvasCardID, CanvasRect) {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let frame = try fixture.board.addFrameForPanel()
        let mounted = MountedFramePanel(
            fixture.board, session: fixture.session, item: .frame(frame), takesMouse: true)
        #expect(await mounted.settle { mounted.state.visibleSize.width > 0 })
        await mounted.rest()
        return (mounted, frame, try #require(mounted.state.extent))
    }

    @Test("Draw with the pen, then Undo and Redo with the keyboard; the view stays in its place")
    func drawAndRedo() async throws {
        let (mounted, frame, area) = try await mounted()
        defer { mounted.close() }
        let (board, state) = (mounted.board, mounted.state)
        func members() -> Set<CanvasCardID> {
            ChatFrameScene.members(of: frame, in: board.cards) ?? []
        }
        state.tool.kind = .pen
        await mounted.rest()
        let viewport = state.viewport
        for index in 0..<2 {
            let x = area.x + 100 + Double(index) * 200
            await mounted.drag(
                [(x, area.y + 100), (x + 40, area.y + 160), (x + 90, area.y + 120)])
        }
        #expect(members().count == 2)
        #expect(state.viewport == viewport)
        #expect(state.extent == area)
        #expect(state.tool.kind == .pen)
        #expect(mounted.window.firstResponder is ChatFrameKeys.Host)
        let drawn = members()

        mounted.press("z", code: 6, .command)
        #expect(members().count == 1)
        mounted.press("Z", code: 6, [.command, .shift])
        #expect(members() == drawn)
        // The letters of the board do nothing here, and V gives Select.
        for (letter, code) in [("n", 45), ("t", 17)] { mounted.press(letter, code: UInt16(code)) }
        #expect(members() == drawn)
        mounted.press("v", code: 9)
        #expect(state.tool.kind == .select)
        mounted.press("a", code: 0, .command)
        mounted.press("\u{7F}", code: 51)
        #expect(members().isEmpty)
        mounted.press("z", code: 6, .command)
        #expect(members() == drawn)
    }

    @Test("Select, move in one step, edit the text of a shape, and drag over items")
    func selectAndMove() async throws {
        let (mounted, frame, area) = try await mounted()
        defer { mounted.close() }
        let (board, state) = (mounted.board, mounted.state)
        let shape = CanvasCard(
            title: "Rectangle",
            rect: CanvasRect(x: area.x + 100, y: area.y + 100, width: 160, height: 80),
            content: .shape(CanvasShape(kind: .rectangle)))
        try board.appendToFrame(frame, cards: [shape])
        await mounted.rest()
        func rect() -> CanvasRect? { board.cards.first { $0.id == shape.id }?.rect }
        let (x, y) = (shape.rect.x + 80, shape.rect.y + 40)
        await mounted.drag([(x, y), (x + 40, y + 20), (x + 80, y + 40)])
        #expect(state.selection == [shape.id])
        let moved = try #require(rect())
        #expect(abs(moved.x - shape.rect.x - 80) <= 8 && abs(moved.y - shape.rect.y - 40) <= 8)
        #expect(board.selection.isEmpty)
        mounted.press("z", code: 6, .command)
        #expect(rect() == shape.rect)

        // A click on the free area ends the selection; a drag there selects.
        await mounted.drag([(area.x + 40, area.y + 340)])
        #expect(state.selection.isEmpty)
        await mounted.drag(
            [(area.x + 40, area.y + 340), (area.x + 90, area.y + 200), (x, y)])
        #expect(state.selection == [shape.id])
        #expect(rect() == shape.rect)

        state.editing = shape.id
        #expect(
            await mounted.settle { mounted.window.firstResponder is NSTextView })
        let editor = try #require(mounted.window.firstResponder as? NSTextView)
        editor.insertText("API", replacementRange: NSRange(location: 0, length: 0))
        mounted.press("\u{1B}", code: 53)
        #expect(await mounted.settle { state.editing == nil })
    }

    @Test("A new frame opens with its name selected, and Return gives the keys to the drawing")
    func name() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let frame = try fixture.board.addFrameForPanel()
        EnsembleChatViewStates.shared.state(for: fixture.board).frames.state(for: frame)
            .wantsName = true
        let mounted = MountedFramePanel(
            fixture.board, session: fixture.session, item: .frame(frame))
        defer { mounted.close() }
        #expect(await mounted.settle { mounted.window.firstResponder is NSTextView })
        let editor = try #require(mounted.window.firstResponder as? NSTextView)
        #expect(editor.string == "Untitled frame")
        #expect(editor.selectedRange() == NSRange(location: 0, length: 14))
        editor.insertText("Sign-in flow", replacementRange: editor.selectedRange())
        mounted.press("\r", code: 36)
        #expect(
            await mounted.settle {
                fixture.board.cards.first { $0.id == frame }?.title == "Sign-in flow"
            })
        #expect(
            await mounted.settle { mounted.window.firstResponder is ChatFrameKeys.Host })
    }
}
