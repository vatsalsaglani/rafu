import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_ADDRESS_PICS=<folder>` draws the questions of the
/// board tools: an address of 256 bytes, and many names. No window is on a screen.
@Suite("Pictures of the questions of the board tools", .serialized)
@MainActor
struct CanvasAgentAddressPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_ADDRESS_PICS"]

    @Test("The address shows whole in both places", .enabled(if: folder != nil))
    func draw() throws {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let start = "https://docs.example.com/"
        let long =
            start + String(repeating: "guide-", count: 38) + "END"
        func web(_ address: String) -> CanvasAgentToolCall {
            var call = CanvasAgentToolCall(tool: .nodeCreate)
            call.kind = "web"
            call.title = "Guide"
            call.url = address
            call.outsideAddress = address
            return call
        }
        #expect(long.utf8.count == CanvasAgentWebAddress.maximumBytes)
        var stop = CanvasAgentToolCall(tool: .agentsStop)
        stop.all = true
        stop.nameLines = CanvasAgentActions.nameLines(
            (1...10).map { "Agent \($0) (Codex)" }, prefix: "Agents: ")
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let name = theme.isDark ? "indigo" : "khadi"
            for (title, call) in [
                ("long", web(long)), ("short", web("https://example.com/rules")), ("stop", stop),
            ] {
                let approval = CanvasAgentApproval(
                    boardID: CanvasID(), agentName: "Claude in \"Lead\"", call: call,
                    created: Date(), controllerID: UUID(),
                    perform: { CanvasBridgeResponse(error: "no") })
                try EffortPictureTests.write(
                    CanvasAgentApprovalRow(approval: approval).padding(14)
                        .frame(width: 360, alignment: .topLeading)
                        .background(theme.palette.elevatedBackground),
                    theme: theme, to: folder.appending(path: "\(name)-\(title)-row.png"))
                try EffortPictureTests.write(
                    ChatBoardApprovalCard(approval: approval, moreCount: 0) { _ in }
                        .padding(14).frame(width: 560)
                        .background(theme.palette.editorBackground),
                    theme: theme, to: folder.appending(path: "\(name)-\(title)-chat.png"))
            }
        }
    }
}
