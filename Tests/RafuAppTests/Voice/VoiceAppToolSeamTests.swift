import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// A voice host with no board and no workspace window. It records the Confirm
/// requests and answers them with one scripted answer.
@MainActor
private final class NoBoardVoiceHost: VoiceToolHost {
    let callerID = UUID()
    let personaName = "Rafu"
    let voicePreferences: VoicePreferences
    let undoLedger = VoiceUndoLedger()
    var generatedViewHost: (any GeneratedViewHost)?
    var answer: VoiceConfirmAnswer = .allowOnce
    private(set) var requests: [VoiceConfirmRequest] = []
    private(set) var grants: Set<String> = []

    init(suite: String = "voice-app-seam-\(UUID().uuidString)") {
        voicePreferences = VoicePreferences(suiteName: suite)
    }

    func voiceTarget() -> VoiceTarget? { nil }
    func voiceWorkspaces() -> [WorkspaceSession] { [] }
    func voiceStatus() -> VoiceJSON { .object([:]) }
    func latchFromTool() {}
    func confirm(_ request: VoiceConfirmRequest) async -> VoiceConfirmAnswer {
        requests.append(request)
        return answer
    }
    func resolveConfirm(_ answer: VoiceConfirmAnswer) -> VoiceConfirmResolution { .nothingPending }
    func hasSessionGrant(_ key: String) -> Bool { grants.contains(key) }
    func grantForSession(_ key: String) { grants.insert(key) }
    func noteBoardEffect(_ title: String, detail: String) {}
    func viewStreamHandle(for callID: String) -> (any GeneratedViewStreamHandle)? { nil }
    func takeViewStreamHandle(for callID: String) {}
}

/// Counts what a synthetic route receives.
@MainActor
private final class RouteProbe {
    private(set) var calls: [(name: String, arguments: [String: Any])] = []

    func route(for name: String, reply: String) -> VoiceAppToolRoute {
        let area = VoiceToolArea(
            id: "probe-\(reply)",
            tools: [
                VoiceFunctionTool(
                    name: name, description: "A synthetic tool.",
                    parameters: .object([
                        "type": .string("object"), "properties": .object([:]),
                        "required": .array([]), "additionalProperties": .bool(false),
                    ]))
            ],
            risks: [name: .read], personaRules: nil)
        return VoiceAppToolRoute(area: area) { [self] name, arguments, _ in
            calls.append((name, arguments))
            return VoiceToolOutcome(output: reply, summary: reply)
        }
    }
}

@MainActor
@Suite("Voice app tool seam")
struct VoiceAppToolSeamTests {
    // MARK: Dispatch

    @Test("A name that no tool and no area declares still answers unknown_tool")
    func unknownTool() async {
        let host = NoBoardVoiceHost()
        let outcome = await VoiceToolExecutor.run(
            name: "no_such_tool", argumentsJSON: "{}", host: host)
        #expect(outcome.summary == "unknown_tool")
        #expect(outcome.message == VoiceToolExecutor.unknownToolMessage)
    }

    @Test("Each runner answers unknown_tool for a name it does not declare")
    func emptyRunners() async {
        let host = NoBoardVoiceHost()
        for run in [
            VoiceToolExecutor.runMeetingTool, VoiceToolExecutor.runRequestTool,
            VoiceToolExecutor.runAppTool,
        ] {
            // Each runner keeps a default branch for a name it does not know.
            let outcome = await run("no_such_app_tool", [:], host)
            #expect(outcome.summary == "unknown_tool")
        }
        #expect(
            VoiceToolExecutor.appRoutes.map(\.area.id) == ["meetings", "requests", "app", "chat"])
    }

    @Test("A declared name runs its route once with the parsed arguments")
    func declaredNameRuns() async throws {
        let probe = RouteProbe()
        let host = NoBoardVoiceHost()
        let outcome = await VoiceToolExecutor.run(
            name: "probe_tool", argumentsJSON: #"{"mode":"fast"}"#, host: host,
            routes: [probe.route(for: "probe_tool", reply: "ran")])
        #expect(outcome.summary == "ran")
        #expect(probe.calls.count == 1)
        #expect(probe.calls.first?.name == "probe_tool")
        #expect(probe.calls.first?.arguments["mode"] as? String == "fast")
    }

    @Test("A name that no area declares gives nil; the first route that declares it runs")
    func routing() async {
        let probe = RouteProbe()
        let host = NoBoardVoiceHost()
        let first = probe.route(for: "shared_tool", reply: "first")
        let second = probe.route(for: "shared_tool", reply: "second")
        let none = await VoiceToolExecutor.routeAppTool(
            "other_tool", arguments: [:], host: host, routes: [first, second])
        #expect(none == nil)
        let ran = await VoiceToolExecutor.routeAppTool(
            "shared_tool", arguments: [:], host: host, routes: [first, second])
        #expect(ran?.summary == "first")
        #expect(probe.calls.count == 1)
    }

    @Test("A board tool name never reaches a route, even when an area declares it")
    func boardToolNeverReachesRoute() async {
        let probe = RouteProbe()
        let host = NoBoardVoiceHost()
        let outcome = await VoiceToolExecutor.run(
            name: "terminal_create", argumentsJSON: "{}", host: host,
            routes: [probe.route(for: "terminal_create", reply: "route")])
        #expect(outcome.summary == "no_ensemble")
        #expect(probe.calls.isEmpty)
        // The checker refuses such an area before it can ship.
        let area = probe.route(for: "terminal_create", reply: "x").area
        #expect(
            !VoiceAppToolAreas.problems(in: [area], reserved: VoiceAppToolAreas.reservedNames)
                .isEmpty)
    }

    // MARK: Confirm request

    @Test("An app request has no board and a bounded text")
    func appRequest() {
        let long = String(repeating: "x", count: 500)
        let request = VoiceConfirmRequest(
            appTool: "recording_start", title: "Start\nrecording?",
            summary: [long] + (1...11).map { "line \($0)\nmore" })
        #expect(request.tool == nil)
        #expect(request.boardID == nil)
        #expect(request.toolName == "recording_start")
        #expect(request.title == "Start recording?")
        #expect(request.summary.count == 8)
        #expect(request.summary[0].unicodeScalars.count <= 241)
        #expect(request.summary[0].hasSuffix("…"))
        #expect(!request.summary.contains { $0.contains("\n") })
        #expect(request.summary[1] == "line 1 more")
        #expect(request.message.hasPrefix("Rafu (voice) wants to do this.\n"))
        #expect(!request.message.contains(" on "))
        #expect(!request.restartsAgent)
        #expect(!request.grantsFullAccess)
        #expect(request.grantKey == "app|recording_start")
        let longTitle = VoiceConfirmRequest(
            appTool: "x", title: String(repeating: "t", count: 300), summary: [])
        #expect(longTitle.title.unicodeScalars.count <= 121)
    }

    @Test("An app request offers no session grant unless asked, and never when destructive")
    func appSessionGrant() {
        func make(destructive: Bool = false, grant: Bool = false) -> VoiceConfirmRequest {
            VoiceConfirmRequest(
                appTool: "t", title: "T?", summary: [], isDestructive: destructive,
                offersSessionGrant: grant)
        }
        #expect(!make().offersSessionGrant)
        #expect(make(grant: true).offersSessionGrant)
        #expect(!make(destructive: true, grant: true).offersSessionGrant)
        #expect(make(destructive: true).isDestructive)
        #expect(!make().isDestructive)
    }

    @Test("A board request is as before")
    func boardRequest() throws {
        let id = try #require(UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        let board = CanvasBoardState(
            document: CanvasDocument(title: "Plan", id: CanvasID(rawValue: id)))
        let create = VoiceConfirmRequest(
            call: try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "codex"]),
            board: board)
        #expect(create.tool == .terminalCreate)
        #expect(create.toolName == "terminal_create")
        #expect(create.boardID == board.id)
        #expect(create.grantKey == "terminal_create|11111111-2222-3333-4444-555555555555")
        #expect(create.message.hasPrefix("Rafu (voice) wants to do this on Plan.\n"))
        #expect(create.offersSessionGrant)
        #expect(!create.isDestructive)
        let remove = VoiceConfirmRequest(
            call: try CanvasAgentToolCall.parse(
                tool: "node_remove", arguments: ["node_id": UUID().uuidString]),
            board: board)
        #expect(remove.isDestructive)
        #expect(!remove.offersSessionGrant)
    }

    @Test("The Confirm card has one action, or two when the request offers a session grant")
    func cardActions() {
        let once = VoiceConfirmRequest(appTool: "t", title: "T?", summary: [])
        let both = VoiceConfirmRequest(
            appTool: "t", title: "T?", summary: [], offersSessionGrant: true)
        #expect(
            VoiceConfirmCard.actions(for: once, answer: { _ in }).map(\.title) == ["Allow Once"])
        #expect(
            VoiceConfirmCard.actions(for: both, answer: { _ in }).map(\.title)
                == ["Allow for This Session", "Allow Once"])
    }

    @Test("Another app card keeps its default action and its quick approval")
    func appCardKeepsDefault() {
        let card = VoiceConfirmRequest(appTool: "t", title: "T?", summary: [])
        #expect(card.actionTitle == "Allow Once")
        #expect(card.defaultActionID == "Allow Once")
        #expect(card.allowsQuickApproval)
        let full = VoiceConfirmRequest(
            appTool: "t", title: "T?", summary: [], actionTitle: "Deny", requiresFullCard: true)
        #expect(full.actionTitle == "Deny")
        #expect(full.defaultActionID == nil)
        #expect(!full.allowsQuickApproval)
    }

    // MARK: Asking

    @Test("Each answer maps to its refusal code; the allow answers map to nil")
    func refusals() {
        #expect(VoiceToolExecutor.confirmRefusal(for: .allowOnce) == nil)
        #expect(VoiceToolExecutor.confirmRefusal(for: .allowForSession) == nil)
        #expect(VoiceToolExecutor.confirmRefusal(for: .cancel)?.code == "cancelled")
        #expect(VoiceToolExecutor.confirmRefusal(for: .timedOut)?.code == "confirm_timeout")
        #expect(VoiceToolExecutor.confirmRefusal(for: .busy)?.code == "confirm_busy")
        #expect(VoiceToolExecutor.confirmRefusal(for: .busy)?.log == nil)
        #expect(VoiceToolExecutor.confirmRefusal(for: .noWindow)?.code == "no_window")
        #expect(VoiceToolExecutor.confirmRefusal(for: .noWindow)?.log != nil)
    }

    @Test("askAppConfirm allows, refuses, and stores a grant only when the request offers one")
    func askAppConfirm() async {
        let host = NoBoardVoiceHost()
        let plain = VoiceConfirmRequest(appTool: "t", title: "T?", summary: [])
        #expect(await VoiceToolExecutor.askAppConfirm(plain, host: host) == nil)
        host.answer = .allowForSession
        #expect(await VoiceToolExecutor.askAppConfirm(plain, host: host) == nil)
        #expect(host.grants.isEmpty)
        let grantable = VoiceConfirmRequest(
            appTool: "t", title: "T?", summary: [], offersSessionGrant: true)
        #expect(await VoiceToolExecutor.askAppConfirm(grantable, host: host) == nil)
        #expect(host.grants == ["app|t"])
        // A grant covers the next ask: the host is not asked again.
        let asked = host.requests.count
        host.answer = .cancel
        #expect(await VoiceToolExecutor.askAppConfirm(grantable, host: host) == nil)
        #expect(host.requests.count == asked)
        // Without a grant a refusal comes back.
        #expect(await VoiceToolExecutor.askAppConfirm(plain, host: host)?.summary == "cancelled")
        host.answer = .noWindow
        #expect(await VoiceToolExecutor.askAppConfirm(plain, host: host)?.summary == "no_window")
    }

    @Test("admitAppAction allows a first action")
    func admit() {
        #expect(VoiceToolExecutor.admitAppAction(host: NoBoardVoiceHost()) == nil)
    }
}
