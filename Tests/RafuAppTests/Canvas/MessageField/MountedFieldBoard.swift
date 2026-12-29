import AppKit
import RafuCore
import SwiftUI

@testable import RafuApp

/// The real board view with agent cards that have no terminal, in a window of
/// the test process that is never on the screen. No file, no process.
@MainActor
final class MountedFieldBoard {
    struct Agent {
        var name: String
        var cli: ConductorCLIID?
        var status: AgentCardStatus?
        var rect: CanvasRect
        var elapsed: String?
        var settings: String?
        var line: String?
        var content = AnyView(Color.clear)
    }

    let session = WorkspaceSession(
        restorationStore: WorkspaceRestorationStore(
            defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.field-board-tests"),
            bookmarkMaker: { _ in throw CancellationError() }),
        closeSaveTracker: WorkspaceCloseSaveTracker(),
        canvasStore: WorkspaceCanvasStore(usesDisk: false))
    let board: CanvasBoardState
    let directory: ChatFixtureDirectory
    let conversations = ChatFixtureConversations([:])
    let sender = ChatFixtureSender()
    let services: EnsembleChatServices
    let window: NSWindow
    let appearance = Look()

    @Observable
    final class Look { var value = CanvasCardAppearance() }

    private struct Root: View {
        let look: Look
        let board: CanvasBoardState
        let session: WorkspaceSession
        let services: EnsembleChatServices

        var body: some View {
            WorkspaceCanvasView(board: board, session: session, services: services)
                .environment(\.canvasCardAppearance, look.value)
        }
    }

    var field: CanvasMessageFieldState { CanvasMessageFieldStates.shared.state(for: board) }
    var model: ChatScreenModel { EnsembleChatViewStates.shared.state(for: board).screen }

    init(
        _ look: CanvasCardAppearance, _ agents: [Agent], extra: [CanvasCard] = [],
        theme: String = "indigo", size: CGSize = CGSize(width: 1200, height: 760),
        standsIn: Bool = false, motion: RafuMotionLevel = .full, voice: VoiceSession? = nil,
        environment: (AnyView) -> AnyView = { $0 }
    ) {
        HostedMac.simulateIfAsked()
        var document = CanvasDocument(title: "Orb redesign")
        document.cards =
            agents.map {
                CanvasCard(
                    title: $0.name, rect: $0.rect, content: .terminal(groupID: TerminalGroupID()),
                    startedBy: $0.cli.map(CanvasTerminalOrigin.user))
            } + extra
        board = CanvasBoardState(document: document)
        let cards = document.cards
        directory = ChatFixtureDirectory(
            zip(agents, cards).compactMap { agent, card in
                agent.cli.map { cli in
                    ChatAgentEntry(
                        cardID: card.id, controllerID: UUID(), name: agent.name,
                        mention: CanvasBridgePeer.mention(for: agent.name), cli: cli,
                        program: AgentHookProvider(cli: cli).map(ChatProgram.init),
                        status: agent.status, startedBy: .user, runState: .running,
                        startedProgram: cli, isAgentSeen: true)
                }
            })
        services = .fixture(directory: directory, conversations: conversations, sender: sender)
        services.voice = voice
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
        window.backgroundColor = NSColor(resolved.palette.editorBackground)
        appearance.value = look
        let standIns = CanvasCardStandIns(
            Dictionary(
                uniqueKeysWithValues: zip(agents, cards).map { agent, card in
                    (
                        card.id,
                        CanvasCardStandIn(
                            cli: agent.cli, status: agent.status, elapsed: agent.elapsed,
                            settings: agent.settings, line: agent.line, content: agent.content)
                    )
                }))
        window.contentView = NSHostingView(
            rootView: environment(
                AnyView(Root(look: appearance, board: board, session: session, services: services))
            )
            .environment(standsIn ? standIns : nil)
            .allowsGlassInTests()
            .rafuTheme(resolved)
            .rafuTypeScope()
            .environment(\.rafuMotionLevel, motion)
            .frame(width: size.width, height: size.height))
    }

    func settle(until condition: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            window.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// The tasks and the updates that are on their way.
    func rest() async {
        for _ in 0..<12 {
            window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView?) -> [View] {
            guard let view else { return [] }
            return ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { all($0) }
        }
        return all(window.contentView)
    }

    func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        NSApplication.shared.sendEvent(key(characters, code, flags))
    }

    /// For a view that has the keyboard. The application gives a key only to
    /// the key window, and this one never is.
    func pressInWindow(
        _ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []
    ) {
        let isArrow = (123...126).contains(code)
        window.sendEvent(
            key(characters, code, flags.union(isArrow ? [.function, .numericPad] : [])))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags)
        -> NSEvent
    {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code)!
    }

    func bitmap(scale: CGFloat = 2) -> NSBitmapImageRep {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    /// SwiftUI makes its elements only for an assistive client.
    func listen() async {
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true),
            with: "AXEnhancedUserInterface")
        await rest()
    }

    /// The names of the controls and the texts, as VoiceOver gets them. First
    /// `listen()`.
    func words() -> [String] { elements().flatMap(\.words) }

    /// A press of VoiceOver on the control with this name.
    func pressControl(_ name: String) -> Bool {
        guard let element = elements().first(where: { $0.words.contains(name) })?.object else {
            return false
        }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard element.responds(to: selector) else { return false }
        element.perform(selector)
        return true
    }

    /// By message: SwiftUI also answers with attributed strings.
    private func elements() -> [(object: AnyObject, words: [String])] {
        func all(_ element: Any, _ depth: Int) -> [(object: AnyObject, words: [String])] {
            let object = element as AnyObject
            func ask(_ name: String) -> Any? {
                let selector = NSSelectorFromString(name)
                guard object.responds(to: selector) else { return nil }
                return object.perform(selector)?.takeUnretainedValue()
            }
            guard depth < 40,
                (element as? any NSAccessibilityProtocol)?.isAccessibilityHidden() != true
            else { return [] }
            let words = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"]
                .compactMap {
                    let answer = ask($0)
                    return (answer as? NSAttributedString)?.string ?? answer as? String
                }.filter { !$0.isEmpty }
            let children = ask("accessibilityChildren") as? [Any] ?? []
            return [(object, words)] + children.flatMap { all($0, depth + 1) }
        }
        return window.contentView.map { all($0, 0) } ?? []
    }
}
