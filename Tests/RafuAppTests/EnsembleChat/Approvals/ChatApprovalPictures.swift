import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of the cards for an Antigravity question. Set `RAFU_CHAT_PICTURES`
/// to a folder.
@Suite(
    "Pictures of an Antigravity question", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] != nil))
@MainActor
struct ChatApprovalPictures {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] ?? "/nonexistent")

    private static func status(_ message: String) -> AntigravityTerminalStatus {
        AntigravityTerminalStatus(state: .blocked, kind: .permission, message: message)
    }

    private static func command(
        _ command: String, reason: String, isFromScreen: Bool = false
    ) -> CanvasAgentRequest {
        var request = CanvasAgentRequest(
            kind: .command, command: command,
            reason: AntigravityRequestCoordinator.reasonLabel + "\n" + reason,
            offersSessionAllow: false, offersCancel: false)
        request.isCommandFromScreen = isFromScreen
        return request
    }

    @Test func requests() async throws {
        let fixture = try await CanvasAgentProfileBoard()
        let controller = try #require(fixture.session.terminal.sessions.first)
        controller.markRunningForTesting()
        controller.updateTitle("agy")
        let long =
            "rafu-capture-check "
            + (0..<75).map { "word" + String(format: "%03d", $0) }.joined(separator: " ")
        for (name, request) in [
            (
                "allow-reason",
                Self.command(
                    "rafu-wait-messages",
                    reason:
                        "The script invokes \"$RAFU_CANVAS_BRIDGE_CLI _canvas-wait-messages\", whose target binary and implementation could not be verified within the workspace or session transcript."
                )
            ),
            (
                "allow-long",
                Self.command(
                    long,
                    reason:
                        "`rafu-capture-check` is not found in PATH or the workspace, so its behavior and effects cannot be determined.",
                    isFromScreen: true)
            ),
            (
                "terminal-only",
                AntigravityRequestCoordinator.notice(for: Self.status("Approve Bash: git push"))
            ),
        ] {
            #expect(
                AgentRequestStore.shared.open(request, controllerID: controller.id) == .opened)
            defer { AgentRequestStore.shared.clear(controllerID: controller.id) }
            try await save(name) {
                ChatApprovalBlock(
                    controllerID: controller.id, board: fixture.board, session: fixture.session,
                    panel: ChatPanelSelection())
            }
        }
    }

    @Test func fallback() async throws {
        let step = ChatStep(callID: "1", toolName: "read_file", summary: "README.md")
        let old = ChatTerminalQuestion(
            agentName: "Neon", cli: .antigravity, step: step,
            sentence: "Rafu does not have the question, so you answer it there.")
        let new = ChatTerminalQuestion.make(
            agentName: "Neon", cli: .antigravity,
            status: Self.status("Approve Bash: rafu-wait-messages"), answersOn: false, events: [],
            capabilities: nil)
        for (name, question) in [("old-card", old), ("switch-off", new)] {
            try await save(name) { ChatTerminalQuestionCard(question: question) {} }
        }
    }

    private func save(_ name: String, @ViewBuilder content: () -> some View) async throws {
        let content = content()
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let view = NSHostingView(
                rootView: content.padding(20).frame(width: 740)
                    .background(theme.palette.editorBackground)
                    .environment(\.rafuMotionAllowed, false)
                    .environment(\.rafuTheme, theme)
                    .environment(\.colorScheme, theme.colorScheme))
            view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            view.frame = CGRect(x: 0, y: 0, width: 740, height: 400)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            defer { window.close() }
            for _ in 0..<30 {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
            let size = CGSize(width: 740, height: view.fittingSize.height)
            window.setContentSize(size)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                    pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0))
            bitmap.size = size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(
                to: Self.folder.appending(
                    path: "agy-answer-\(name)-\(theme.isDark ? "indigo" : "khadi").png"))
        }
    }
}
