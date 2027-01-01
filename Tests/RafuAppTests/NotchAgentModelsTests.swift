import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The notch's agent aggregation and the mascot state machine: pure value
/// logic, no windows, no terminals.

private func row(_ phase: NotchAgentPhase, id: UUID = UUID(), board: UUID? = nil) -> NotchAgentRow {
    NotchAgentRow(id: id, title: "agent", cli: .claudeCode, phase: phase, boardID: board)
}

@Test("CompanionUpNextContent.needsYouHint: where to answer a Needs you row with no request")
func needsYouHint() {
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .codex, hasWindow: true, claudeAnswersEnabled: false)
            == "Answer in the terminal")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true)
            == "Answer in the terminal")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: false)
            == "Turn on Answers from Up next in Settings to answer here")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .replyReady, cli: .codex, hasWindow: true, claudeAnswersEnabled: false) == nil)
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .codex, hasWindow: false, claudeAnswersEnabled: false) == nil)
}

@Test("CompanionUpNextContent.needsYouHint: a row with a request names what the agent asks")
func needsYouHintWithRequest() {
    let notice = CanvasAgentRequest(kind: .notice, reason: "Network request", text: "curl x")
    let plan = CanvasAgentRequest(kind: .plan, reason: "/repo/plan.md", text: "1. Do it")
    let command = CanvasAgentRequest(kind: .command, command: "ls")
    for (request, hint) in [
        (notice, "Network request. Open the terminal to answer"),
        (plan, "Plan ready. Open the terminal to answer"),
        (command, "Run command. Answer here"),
    ] {
        for answers in [true, false] {
            let text = CompanionUpNextContent.needsYouHint(
                phase: .needsYou, cli: .claudeCode, hasWindow: true,
                claudeAnswersEnabled: answers, request: request)
            #expect(text == hint)
            #expect(text != "Answer in the terminal")
        }
    }
    // A request outranks a lagging phase; an agent outside Rafu has no hint.
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .working, cli: .codex, hasWindow: true, claudeAnswersEnabled: false,
            request: plan) == "Plan ready. Open the terminal to answer")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .codex, hasWindow: false, claudeAnswersEnabled: false,
            request: plan) == nil)
}

@Test("CompanionUpNextContent.needsYouHint: a Claude notification message leads the hint")
func needsYouHintWithNotificationMessage() {
    let message = "Claude needs your permission to use Bash"
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true,
            notificationMessage: message)
            == "Claude needs your permission to use Bash. Answer in the terminal")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: false,
            notificationMessage: message)
            == "Claude needs your permission to use Bash. "
            + "Turn on Answers from Up next in Settings to answer here")
    // A message that ends with punctuation gets no second full stop; a
    // message on two lines becomes one line.
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true,
            notificationMessage: "Which file?\n  Pick one ")
            == "Which file? Pick one. Answer in the terminal")
    // An empty or blank message, or a missing one, keeps the old hint.
    for blank in [nil, "", "  \n "] {
        #expect(
            CompanionUpNextContent.needsYouHint(
                phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true,
                notificationMessage: blank) == "Answer in the terminal")
    }
    // The message never shows for another phase, a row with no window, or a
    // row whose request card names the ask.
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .replyReady, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true,
            notificationMessage: message) == nil)
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: false, claudeAnswersEnabled: true,
            notificationMessage: message) == nil)
    let command = CanvasAgentRequest(kind: .command, command: "ls")
    #expect(
        CompanionUpNextContent.needsYouHint(
            phase: .needsYou, cli: .claudeCode, hasWindow: true, claudeAnswersEnabled: true,
            request: command, notificationMessage: message) == "Run command. Answer here")
}

@Test("NotchAgentRow keeps the notification message through rows(from:) and a card title")
func notificationMessageReachesRow() {
    let id = UUID()
    let rows = NotchAgentRow.rows(from: [
        NotchTerminalInput(
            id: id, title: "claude", cli: .claudeCode, status: .running,
            trackedPhase: .needsYou, notificationMessage: "Claude needs your permission")
    ])
    #expect(rows.first?.notificationMessage == "Claude needs your permission")
    #expect(
        rows.first?.preferringCardTitle("Fix tests").notificationMessage
            == "Claude needs your permission")
}

// MARK: - Phase

@Test("NotchAgentPhase.resolve: status, output, and attention cause map to the five phases")
func agentPhaseResolution() {
    #expect(
        NotchAgentPhase.resolve(status: .idle, isProducingOutput: false, cause: nil) == .stopped)
    #expect(
        NotchAgentPhase.resolve(status: .exited(code: 0), isProducingOutput: true, cause: nil)
            == .stopped)
    #expect(
        NotchAgentPhase.resolve(status: .running, isProducingOutput: true, cause: nil) == .working)
    #expect(
        NotchAgentPhase.resolve(status: .running, isProducingOutput: false, cause: nil) == .idle)
    #expect(
        NotchAgentPhase.resolve(status: .bell, isProducingOutput: false, cause: .signal)
            == .needsYou)
    #expect(
        NotchAgentPhase.resolve(status: .bell, isProducingOutput: false, cause: nil) == .needsYou)
    #expect(
        NotchAgentPhase.resolve(status: .bell, isProducingOutput: true, cause: .completion)
            == .replyReady)
}

@Test("NotchAgentPhase: only needsYou and replyReady ask for attention; stopped is not live")
func agentPhaseFlags() {
    #expect(NotchAgentPhase.needsYou.needsAttention)
    #expect(NotchAgentPhase.replyReady.needsAttention)
    #expect(!NotchAgentPhase.working.needsAttention)
    #expect(!NotchAgentPhase.idle.needsAttention)
    #expect(!NotchAgentPhase.stopped.isLive)
    #expect(NotchAgentPhase.idle.isLive)
    // Every phase has a label and a glyph, so state never rests on colour.
    for phase in [NotchAgentPhase.working, .needsYou, .replyReady, .idle, .stopped] {
        #expect(!phase.label.isEmpty)
        #expect(!phase.symbol.isEmpty)
    }
}

// MARK: - Rows and summary

@Test("NotchAgentRow.rows: ordinary shells are dropped, agents keep their input order")
func agentRowsDropShells() {
    let first = UUID()
    let second = UUID()
    let rows = NotchAgentRow.rows(from: [
        NotchTerminalInput(id: first, title: "claude", cli: .claudeCode, status: .running),
        NotchTerminalInput(id: UUID(), title: "zsh 1", cli: nil, status: .running),
        NotchTerminalInput(id: second, title: "codex", cli: .codex, status: .bell, cause: .signal),
    ])
    #expect(rows.map(\.id) == [first, second])
    #expect(rows.map(\.phase) == [.idle, .needsYou])
}

@Test("NotchAgentRow.byUrgency: needs you, reply ready, running, waiting, stopped; ties keep order")
func agentRowsSortByUrgency() {
    let a = row(.idle)
    let b = row(.needsYou)
    let c = row(.working)
    let d = row(.needsYou)
    let e = row(.replyReady)
    let f = row(.stopped)
    let sorted = NotchAgentRow.byUrgency([a, b, c, d, e, f])
    #expect(sorted.map(\.id) == [b.id, d.id, e.id, c.id, a.id, f.id])
}

@Test("NotchAgentSummary: counts live, running, needs you, and reply ready; stopped is excluded")
func agentSummaryCounts() {
    let summary = NotchAgentSummary.summarize([
        row(.working), row(.working), row(.needsYou), row(.replyReady), row(.idle), row(.stopped),
    ])
    #expect(summary.live == 5)
    #expect(summary.working == 2)
    #expect(summary.needsYou == 1)
    #expect(summary.replyReady == 1)
    #expect(summary.attention == 2)
    #expect(summary.spokenSummary == "5 agents, 1 needs you, 1 reply ready, 2 running")
    #expect(NotchAgentSummary.summarize([]).spokenSummary == "No agents running")
    #expect(NotchAgentSummary.summarize([row(.idle)]).spokenSummary == "1 agent")
}

// MARK: - Window grouping

@Test("NotchWindowAgents.build: agents group under their open Ensemble; the rest are loose")
func windowAgentsGroupByBoard() {
    let boardA = UUID()
    let boardB = UUID()
    let closedBoard = UUID()
    let inA = UUID()
    let loose = UUID()
    let orphan = UUID()
    let groups = NotchWindowAgents.build(
        boards: [
            NotchBoardInput(id: boardA, title: "Alpha", cardCount: 4),
            NotchBoardInput(id: boardB, title: "Beta", cardCount: 1),
        ],
        terminals: [
            NotchTerminalInput(
                id: inA, title: "claude", cli: .claudeCode, status: .running,
                isProducingOutput: true, boardID: boardA, cardID: UUID()),
            NotchTerminalInput(id: loose, title: "codex", cli: .codex, status: .running),
            // Claims a board that is not open: it is listed as loose, never lost.
            NotchTerminalInput(
                id: orphan, title: "gemini", cli: .geminiCLI, status: .running,
                boardID: closedBoard),
            NotchTerminalInput(id: UUID(), title: "zsh", cli: nil, status: .running),
        ])
    #expect(groups.ensembles.map(\.title) == ["Alpha", "Beta"])
    #expect(groups.ensembles[0].agents.map(\.id) == [inA])
    #expect(groups.ensembles[0].summary.working == 1)
    #expect(groups.ensembles[1].agents.isEmpty)
    #expect(groups.ensembles[0].cardCount == 4)
    #expect(Set(groups.looseAgents.map(\.id)) == [loose, orphan])
    #expect(groups.allAgents.count == 3)
    #expect(!groups.isEmpty)
    #expect(NotchWindowAgents.empty.isEmpty)
}

// MARK: - Mascot

@Test("RafuMascotState: needs you outranks reply ready, which outranks running, then idle")
func mascotPriority() {
    #expect(RafuMascotState.resolve(agents: []).mood == .idle)
    #expect(RafuMascotState.resolve(agents: [row(.idle)]).label == "Agents are waiting")
    #expect(RafuMascotState.resolve(agents: []).label == "No agents running")
    #expect(RafuMascotState.resolve(agents: [row(.stopped)]).label == "No agents running")
    #expect(RafuMascotState.resolve(agents: [row(.working), row(.idle)]).mood == .working)
    let reply = row(.replyReady)
    let replyState = RafuMascotState.resolve(agents: [row(.working), reply])
    #expect(replyState.mood == .replyReady)
    #expect(replyState.replyID == reply.id)
    let needs = RafuMascotState.resolve(agents: [row(.working), reply, row(.needsYou)])
    #expect(needs.mood == .needsYou)
    #expect(needs.replyID == nil)
}

@Test("RafuMascotMood: every mood has distinct animated and still asset names")
func mascotAssetNames() {
    var names: Set<String> = []
    for mood in RafuMascotMood.allCases {
        names.insert(mood.assetName(still: false))
        names.insert(mood.assetName(still: true))
        #expect(mood.assetName(still: true).hasSuffix("-still"))
    }
    #expect(names.count == RafuMascotMood.allCases.count * 2)
}

@Test("MascotBounceLedger: a reply bounces once; the ledger stays bounded")
func bounceLedgerClaimsOnce() {
    var ledger = MascotBounceLedger()
    let id = UUID()
    let first = ledger.claim(id)
    let second = ledger.claim(id)
    #expect(first)
    #expect(!second)
    for _ in 0..<(MascotBounceLedger.capacity * 2) { _ = ledger.claim(UUID()) }
    #expect(ledger.claimed.count == MascotBounceLedger.capacity)
    // Evicted long ago, so the same id would bounce again; acceptable.
    let evicted = ledger.claim(id)
    #expect(evicted)
}

@Test("Resources/Mascot: an animated and a still SVG exists for every mood")
func mascotSVGAssetsExist() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/Mascot")
    for mood in RafuMascotMood.allCases {
        for still in [false, true] {
            let file = root.appending(path: mood.assetName(still: still) + ".svg")
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.contains("<svg"))
            // The still variants carry no animation: Reduce Motion safe.
            if still { #expect(!text.contains("@keyframes")) }
        }
    }
}

@Test(
    "Resources/Mascot: each SVG is the 512-point thread sprite and stays in step with the geometry")
func mascotSVGsMatchGeometry() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/Mascot")
    let loop = RafuMascotGeometry.loopCenter
    for mood in RafuMascotMood.allCases {
        for still in [false, true] {
            let file = root.appending(path: mood.assetName(still: still) + ".svg")
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.contains(#"viewBox="0 0 512 512""#))
            #expect(text.contains("<title") && text.contains("<desc"))
            // The silhouette starts where the native path starts.
            #expect(text.contains(#"<path id="silhouette" d="M256 150 "#))
            if !still {
                // Animated variants stop for Reduce Motion and turn the loop
                // around the same centre as the native view.
                #expect(text.contains("prefers-reduced-motion: reduce"))
                #expect(text.contains("transform-origin: \(Int(loop.x))px \(Int(loop.y))px"))
            }
        }
    }
}

@Test("RafuMascotGeometry: needs-you eyes are widest, working eyes look down")
func mascotEyePoses() {
    let idle = RafuMascotGeometry.eyePose(for: .idle)
    let working = RafuMascotGeometry.eyePose(for: .working)
    let needsYou = RafuMascotGeometry.eyePose(for: .needsYou)
    #expect(needsYou.width > idle.width && needsYou.height > idle.height)
    #expect(working.centerY > idle.centerY)
    #expect(working.height < idle.height)
    #expect(RafuMascotGeometry.eyePose(for: .replyReady) == idle)
}

// MARK: - The yarn mascot

private let yarnFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Resources/Mascot/3D")

private func yarnMoves() throws -> RafuMascotMoveTable {
    try JSONDecoder().decode(
        RafuMascotMoveTable.self,
        from: Data(contentsOf: yarnFolder.appending(path: "moves.json")))
}

@Test("Resources/Mascot/3D: every layer is a PNG of the size its place needs")
func mascotYarnLayers() throws {
    let layout = try JSONDecoder().decode(
        RafuMascotLayout.self, from: Data(contentsOf: yarnFolder.appending(path: "layers.json")))
    #expect(layout.isComplete)
    for layer in RafuMascotLayer.allCases {
        let data = try Data(contentsOf: yarnFolder.appending(path: layer.rawValue + ".png"))
        #expect(Array(data.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // IHDR: width and height are big-endian at bytes 16 and 20.
        let sides = [16, 20].map { offset in
            data[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
        }
        let box = try #require(layout.box(layer))
        let scale = RafuMascotLayer.pixelsPerDesignPoint
        #expect(sides == [Int(box.width * scale), Int(box.height * scale)], "\(layer.rawValue)")
    }
}

@Test("moves.json: every move is there, and uses only channels that the app knows")
func mascotYarnMoveTable() throws {
    let table = try yarnMoves()
    for move in RafuMascotMove.allCases {
        let track = try #require(table.track(move), "\(move.rawValue)")
        for (name, samples) in track.channels {
            #expect(RafuMascotPose.Channel(rawValue: name) != nil, "\(name)")
            #expect(samples.count == Int((track.seconds * table.fps).rounded()) + 1)
        }
    }
    #expect(table.moves.count == RafuMascotMove.allCases.count)
}

@Test("Resources: the app reads each file in Mascot/3D, and no 3D model is in the bundle")
func mascotYarnResources() throws {
    let files = try FileManager.default.contentsOfDirectory(atPath: yarnFolder.path)
        .filter { $0 != ".DS_Store" }
    // The two dye maps hold the places on the gradient of an evolution.
    let used =
        RafuMascotLayer.allCases.map { $0.rawValue + ".png" }
        + ["dye.png", "dye-small.png", "layers.json", "moves.json"]
    #expect(Set(files) == Set(used))

    // `export_models.py` writes models of many megabytes. The bundle copies
    // the whole of `Resources`.
    let models = ["blend", "blend1", "usdz", "usd", "usda", "usdc", "glb", "gltf", "fbx"]
    let resources = yarnFolder.deletingLastPathComponent().deletingLastPathComponent()
    let all = try #require(
        FileManager.default.enumerator(at: resources, includingPropertiesForKeys: nil))
    for case let file as URL in all {
        #expect(!models.contains(file.pathExtension.lowercased()), "\(file.lastPathComponent)")
    }
}

/// `python3` on the search path, or the one of the developer tools.
private let python: URL? = {
    let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
    return (folders.map(String.init) + ["/opt/homebrew/bin", "/usr/bin"])
        .map { URL(fileURLWithPath: $0).appending(path: "python3") }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
}()

/// `moves.py` needs only the standard library: no Blender, no package.
@Test("moves.json: script/mascot/moves.py writes the same table", .enabled(if: python != nil))
func mascotYarnMovesMatchScript() async throws {
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "rafu-yarn-moves-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let output = folder.appending(path: "moves.json")

    let interpreter: URL = try #require(python)
    let process = Process()
    process.executableURL = interpreter
    // -I and -S: only the standard library. -B: no cache file in the checkout.
    process.arguments = [
        "-I", "-S", "-B",
        yarnFolder.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "script/mascot/moves.py").path,
        output.path,
    ]
    process.currentDirectoryURL = folder
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
        process.terminationHandler = { _ in done.resume() }
        do { try process.run() } catch {
            process.terminationHandler = nil
            done.resume(throwing: error)
        }
    }
    try #require(process.terminationStatus == 0)

    let written = try JSONDecoder().decode(
        RafuMascotMoveTable.self, from: Data(contentsOf: output))
    let bundled = try yarnMoves()
    #expect(written.fps == bundled.fps)
    #expect(Set(written.moves.keys) == Set(bundled.moves.keys))
    for (name, track) in bundled.moves {
        let other = try #require(written.moves[name])
        #expect(other.seconds == track.seconds && other.loops == track.loops, "\(name)")
        #expect(Set(other.channels.keys) == Set(track.channels.keys), "\(name)")
        for (channel, samples) in track.channels {
            let fresh = other.channels[channel] ?? []
            // One step of the rounding: the last digit of a sine can differ
            // between two versions of the math library. Sizes have three
            // digits, lengths and angles have one.
            let known = try #require(RafuMascotPose.Channel(rawValue: channel))
            let step = known.rest == 1 || known == .tail ? 0.001_01 : 0.100_1
            let same =
                fresh.count == samples.count
                && zip(fresh, samples).allSatisfy { abs($0 - $1) < step }
            #expect(same, "\(name) \(channel)")
        }
    }
}

@Test("RafuMascotMoveTable.pose: a trick ends at rest, and a loop joins its start")
func mascotYarnMovesJoin() throws {
    let table = try yarnMoves()
    for move in RafuMascotMove.allCases {
        let track = try #require(table.track(move))
        let end = table.pose(move, at: track.seconds - 0.000_001)
        let expected = track.loops ? table.pose(move, at: 0) : RafuMascotPose()
        for channel in RafuMascotPose.Channel.allCases where channel != .spin {
            #expect(
                abs(end[channel] - expected[channel]) < 0.15, "\(move.rawValue) \(channel)")
        }
    }
    // After its end, a trick stays at rest.
    #expect(abs(table.pose(.jump, at: 60)[.lift]) < 0.15)
}

@Test("moves.json: each move does what its name says")
func mascotYarnMovesMove() throws {
    let table = try yarnMoves()
    func samples(_ move: RafuMascotMove, _ channel: RafuMascotPose.Channel) throws -> [Double] {
        let track = try #require(table.track(move))
        return try #require(track.channels[channel.rawValue], "\(move.rawValue) \(channel)")
    }
    let jump = try samples(.jump, .lift)
    #expect(jump.contains { $0 > 100 })
    let duck = try samples(.duck, .height)
    #expect(duck.contains { $0 < 0.7 })
    // One full turn, and as much yarn on the ground as the ball travels.
    let turns = try samples(.roll, .roll)
    #expect(turns.max() == 360)
    let travel = try #require(samples(.roll, .x).max())
    #expect(abs(travel - 2 * .pi * 160) < 0.1)
    let yarn = try samples(.roll, .tail)
    #expect(yarn.max() == 1)
    // Walks to both sides.
    let walk = try samples(.walk, .x)
    #expect(walk.contains { $0 > 100 } && walk.contains { $0 < -100 })
    let eyes = try samples(.nap, .blink)
    #expect(eyes.allSatisfy { RafuMascotYarnGeometry.eyesAreClosed(blink: $0, height: 1) })
}

@Test("RafuMascotPose.mix: starts at one pose and stops at the other")
func mascotYarnPoseMix() {
    var low = RafuMascotPose()
    low[.height] = 0.6
    let rest = RafuMascotPose()
    #expect(rest[.height] == 1 && rest[.lift] == 0)
    #expect(RafuMascotPose.mix(low, rest, by: 0) == low)
    #expect(RafuMascotPose.mix(low, rest, by: 1) == rest)
    #expect(abs(RafuMascotPose.mix(low, rest, by: 0.5)[.height] - 0.8) < 0.000_1)
}

@Test("RafuMascotRoutine: working walks, idle does every trick and breathes between them")
func mascotYarnRoutine() {
    #expect(RafuMascotRoutine.act(0, mood: .working).move == .walk)
    #expect(RafuMascotRoutine.act(7, mood: .needsYou).move == .needsYou)
    // One hop for each reply.
    #expect(RafuMascotRoutine.act(0, mood: .replyReady).move == .replyReady)
    #expect(RafuMascotRoutine.act(1, mood: .replyReady).move == .idle)

    let acts = RafuMascotRoutine.idle
    #expect(Set(acts.map(\.move)) == [.idle, .jump, .roll, .duck, .shake, .nap])
    #expect(RafuMascotRoutine.act(acts.count, mood: .idle) == acts[0])
    // The costly moves, at 30 frames a second, stay short.
    let costly = acts.filter { $0.move.framesPerSecond > 20 }.reduce(0) { $0 + $1.seconds }
    #expect(costly / acts.reduce(0) { $0 + $1.seconds } < 0.2)
}

@Test("RafuMascotYarnGeometry: the face goes round the ball, and a roll fits the panel")
func mascotYarnGeometry() throws {
    let still = try #require(RafuMascotYarnGeometry.place(x: 60, y: 0, radius: 160, turn: 0))
    #expect(abs(still.x - 60) < 0.000_1 && abs(still.narrowing - 1) < 0.000_1)
    // Turned to the right, the right eye is nearer the side and narrower.
    let turned = try #require(RafuMascotYarnGeometry.place(x: 60, y: 0, radius: 160, turn: 0.6))
    #expect(turned.x > still.x && turned.x < 160 && turned.narrowing < 1)
    // Far enough, it is behind the ball.
    #expect(RafuMascotYarnGeometry.place(x: 60, y: 0, radius: 160, turn: 1.4) == nil)

    #expect(RafuMascotYarnGeometry.reach(halfWidth: 5000, travel: 1000) == 1)
    let half = RafuMascotYarnGeometry.edgeInset + 500
    #expect(RafuMascotYarnGeometry.reach(halfWidth: half, travel: 1000) == 0.5)
    #expect(RafuMascotYarnGeometry.reach(halfWidth: 100, travel: 1000) == 0)
}

@Test("RafuMascotLight.gain: lifts a deep colour and never pushes a light one past white")
func mascotLightGain() {
    #expect(RafuMascotLight.gain(peak: 0.4) == RafuMascotLight.lift)
    #expect(abs(RafuMascotLight.gain(peak: 0.9) * 0.9 - 1) < 0.000_1)
    #expect(RafuMascotLight.gain(peak: 1) == 1)
    #expect(RafuMascotLight.gain(peak: 0) == 1)
}

// MARK: - Card titles

@Test("NotchAgentRow.rows: a terminal on an Ensemble node shows the node's stored name")
func rowsPreferTheCardTitle() throws {
    let board = UUID()
    let card = UUID()
    let onCard = NotchTerminalInput(
        id: UUID(), title: "Codex", cli: .codex, status: .bell, boardID: board, cardID: card,
        cardTitle: "Fix login bug")
    let loose = NotchTerminalInput(
        id: UUID(), title: "Codex", cli: .codex, status: .bell, cardTitle: "Ignored")
    let rows = NotchAgentRow.rows(from: [onCard, loose])
    #expect(rows.map(\.title) == ["Fix login bug", "Codex"])
}

@Test("NotchAgentRow.preferredTitle: automatic and empty card names give way to the agent title")
func cardTitleFallback() {
    #expect(NotchAgentRow.preferredTitle(cardTitle: nil, fallback: "rafu") == "rafu")
    #expect(NotchAgentRow.preferredTitle(cardTitle: "  ", fallback: "rafu") == "rafu")
    #expect(NotchAgentRow.preferredTitle(cardTitle: "Terminal", fallback: "rafu") == "rafu")
    #expect(NotchAgentRow.preferredTitle(cardTitle: "Terminal Group 2", fallback: "rafu") == "rafu")
    #expect(
        NotchAgentRow.preferredTitle(cardTitle: " Fix login bug ", fallback: "rafu")
            == "Fix login bug")
}

@Test("NotchAgentRow.preferringCardTitle changes only the title")
func preferringCardTitleKeepsOtherFields() {
    let id = UUID()
    let window = UUID()
    let original = NotchAgentRow(
        id: id, title: "Codex", cli: .codex, phase: .needsYou, windowID: window)
    let renamed = original.preferringCardTitle("Fix login bug")
    #expect(renamed.title == "Fix login bug")
    #expect(renamed.id == id && renamed.windowID == window)
    #expect(renamed.cli == .codex && renamed.phase == .needsYou)
    #expect(renamed.boardID == nil && renamed.cardID == nil)
    #expect(original.preferringCardTitle(nil) == original)
}
