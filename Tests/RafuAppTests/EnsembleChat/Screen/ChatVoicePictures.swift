import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of the voice in the message field, for the comparison with the
/// prototype. Set `RAFU_CHAT_PICTURES` to a folder. No voice service, no key
/// and no microphone.
@Suite(
    "Pictures of the voice in the message field", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] != nil))
@MainActor
struct ChatVoicePictures {
    enum Scene: String, CaseIterable {
        case off, listening, writing, written, waiting, correct, two, hold, sent, unheard, which
        case refused, nokey, limit, meeting, confirm, all, blocked
    }

    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] ?? "/nonexistent")
    private static let said =
        "Tell Claude to fix the, uh, failing parser test and then run the whole suite again and tell me what still fails."
    private static let long =
        "Fix the failing parser test. Then run the full suite again and tell me which tests still fail."

    @Test("Each state", arguments: Scene.allCases)
    func states(_ scene: Scene) async throws {
        for theme in ["indigo", "khadi"] {
            for width in [852.0, 420] {
                for isBoard in [false, true] {
                    try await draw(scene, theme: theme, width: width, isBoard: isBoard)
                }
            }
        }
    }

    private func draw(_ scene: Scene, theme name: String, width: Double, isBoard: Bool)
        async throws
    {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let rig = VoiceFieldRig(
            key: scene == .nokey ? nil : "test-key", isMeeting: scene == .meeting)
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let file =
            "\(isBoard ? "board" : "chat")\(width == 420 ? "-420" : "")-\(scene.rawValue)-\(name).png"
        let output = Self.folder.appending(path: file)
        let voice = rig.voice

        if isBoard {
            let x = width == 420 ? 160.0 : 446
            let mounted = MountedFieldBoard(
                .init(showsMessageField: true),
                [
                    .init(
                        name: "Claude Code", cli: .claudeCode, status: .done,
                        rect: .init(x: 20, y: 20, width: min(366, width - 40), height: 150)),
                    .init(
                        name: scene == .which ? "Claude Code" : "Codex",
                        cli: scene == .which ? .claudeCode : .codex, status: .done,
                        rect: .init(x: x, y: 20, width: 240, height: 150)),
                ], theme: name, size: CGSize(width: width, height: 520), voice: voice)
            defer { mounted.close() }
            await mounted.rest()
            mounted.field.requestKeys()
            await mounted.rest()
            let agents = mounted.directory.entries
            let board = mounted.board
            try await play(
                scene, rig: rig, model: mounted.model, agents: agents, board: board,
                workspace: mounted.session, folder: folder)
            await mounted.rest()
            await mounted.rest()
            try #require(mounted.bitmap().representation(using: .png, properties: [:]))
                .write(to: output)
        } else {
            let claude = ChatFixtures.agent(
                "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)
            let other =
                scene == .which
                ? ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
                : ChatFixtures.agent("Codex", cli: .codex, program: .codex, status: .done)
            var events: [ChatEvent.Kind] = [
                .agentReply(
                    text:
                        "The parser test fails on an empty input. I can correct it when you tell me to."
                ), .userMessage(text: "/effort high", attachments: []),
            ]
            if scene == .sent { events.append(.userMessage(text: Self.long, attachments: [])) }
            if scene == .all {
                events += ["a", "b"].map {
                    .subagent(ChatSubagent(callID: $0, name: $0, type: "advisor", state: .working))
                }
            }
            let conversation = ChatFixtureConversation(
                events: ChatFixtures.events(events),
                capabilities: .verified(for: .claudeCode),
                settings: ChatAgentSettings(
                    program: .claudeCode, model: "claude-opus-5-6", effort: "medium"))
            let services = EnsembleChatServices.fixture(
                directory: ChatFixtureDirectory([claude, other]),
                conversations: ChatFixtureConversations([claude.id: conversation]))
            services.voice = voice
            let model = ChatScreenModel(files: folder.files)
            let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
            let workspace = WorkspaceSession()
            let view = NSHostingView(
                rootView: EnsembleChatScreen(
                    board: board, session: workspace, panel: ChatPanelSelection(),
                    services: services, keptModel: model
                )
                .environment(\.rafuMotionAllowed, scene != .all)
                .rafuTheme(theme)
                .rafuTypeScope())
            view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            view.frame = CGRect(x: 0, y: 0, width: width, height: 520)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            defer { window.close() }
            func rest(_ turns: Int) async throws {
                for _ in 0..<turns {
                    view.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            try await rest(10)
            model.open(claude.id)
            func find(_ view: NSView) -> ChatMessageTextField? {
                (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
            }
            if let field = find(view) { window.makeFirstResponder(field) }
            try await play(
                scene, rig: rig, model: model, agents: [claude, other], board: board,
                workspace: workspace, folder: folder)
            try await rest(40)
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: 1_040,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: output)
        }
        await voice.close()
    }

    /// Brings the field to the state of the prototype, with the same calls that
    /// the voice tools use.
    private func play(
        _ scene: Scene, rig: VoiceFieldRig, model: ChatScreenModel, agents: [ChatAgentEntry],
        board: CanvasBoardState, workspace: WorkspaceSession, folder: ChatAttachmentTestFolder
    ) async throws {
        let voice = rig.voice
        let (claude, codex) = (agents[0].id, agents[1].id)
        func write(
            _ text: String, to card: CanvasCardID?, position: Int = 1, turn: Int = 1
        ) {
            _ = model.write(
                .init(
                    text: text, mode: .replace, position: position, card: card,
                    choices: card == nil ? [claude, codex] : [], turn: turn, isVisible: true))
        }
        board.setAgentControlMode(scene == .blocked ? .off : .ask)
        if scene == .off || scene == .blocked { return }
        voice.talk(on: board, in: workspace)
        if scene == .meeting { return }
        if scene == .nokey {
            return try await until("error") { voice.blobState != .connecting }
        }
        try await until("open") { voice.blobState == .listeningLatched }
        switch scene {
        case .off, .blocked, .meeting, .nokey: break
        case .listening:
            try await rig.hear("Tell Claude to fix the, uh, failing parser")
            try await rig.raiseInput()
        case .writing:
            voice.toggleLatched()
            voice.beginHold()
            try await until("held") { voice.blobState == .listeningHeld }
            try await rig.hear(Self.said)
            voice.endHold()
        case .written:
            write(Self.long, to: claude)
            try await rig.say("It is in the")
        case .waiting: write(Self.long, to: claude)
        case .correct:
            write(Self.long, to: claude)
            write("Fix the failing parser test and run the suite again.", to: codex, turn: 2)
            try await rig.say("Shorter,")
        case .two:
            write("Fix the failing parser test.", to: claude)
            write("Write a changelog entry for the parser fix.", to: codex, position: 2)
            try await rig.say("Two messages. The first one is for Claude Code.")
        case .hold:
            write(Self.long, to: claude)
            voice.toggleLatched()
            voice.beginHold()
            try await rig.raiseInput()
            voice.endHold()
            Task { _ = await model.holdVoiceSend { _ in try await Task.sleep(for: .seconds(60)) } }
            try await until("hold") { model.voice.hold != nil }
        case .sent: try await rig.say("Sent")
        case .unheard:
            voice.toggleLatched()
            model.noteVoice(ChatVoiceNote.silentText)
        case .which:
            write("Rebase the branch on main.", to: nil)
            try await rig.say("Claude Code 1 or Claude Code 2?")
        case .refused:
            model.draft = "also check why the lint job is so slow"
            write("Update the changelog for the parser fix.", to: claude)
            try await rig.say("You are typing, so my message waits above the field text.")
        case .limit:
            voice.costStore.recordUsage(sessionID: "a", seconds: 60_000)
            await voice.close()
            voice.talk(on: board, in: workspace)
            try await until("limit") { voice.blobState != .connecting }
        case .confirm:
            Task {
                _ = await voice.confirm(
                    VoiceConfirmRequest(
                        appTool: "terminal_create", title: "Start Codex in a new terminal?",
                        summary: ["Ensemble “Parser work”", "agent codex"]))
            }
            try await until("question") { voice.pendingConfirm != nil }
        case .all:
            let urls = try ChatTagPictures().pictures(in: folder).prefix(2)
            await model.addFiles(Array(urls)).value
            model.draft = "The badge in [Image 2] is not clear. Make it like the one in [Image 1]."
            try await rig.hear("Tell Claude that the second one is the rail.")
            try await rig.raiseInput()
        }
    }
}
