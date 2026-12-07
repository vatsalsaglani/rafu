import Foundation
import Testing

@testable import RafuCore

@Suite("Bridge peer link reason")
struct CanvasBridgePeerLinkReasonTests {
    @Test("linkReason encodes, and an older payload without it still decodes")
    func codec() throws {
        let peer = CanvasBridgePeer(
            id: UUID().uuidString, title: "agy", kind: "terminal", connected: false,
            linkState: "disconnected", linkReason: "tools_not_connected")
        let data = try JSONEncoder().encode(peer)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["linkReason"] as? String == "tools_not_connected")
        #expect(try JSONDecoder().decode(CanvasBridgePeer.self, from: data) == peer)

        let old = Data(
            #"{"id":"a","title":"t","kind":"terminal","connected":true,"linkState":"live"}"#.utf8)
        let decoded = try JSONDecoder().decode(CanvasBridgePeer.self, from: old)
        #expect(decoded.linkReason == nil)
        #expect(decoded.linkState == "live")
    }

    @Test("A read error is not a state; a missing file is not connected")
    func triStateReaders() throws {
        let home = FileManager.default.temporaryDirectory.appending(
            path: "rafu-tri-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = AgentTrackingPaths(root: home.appending(path: "AgentTracking"))
        let file = home.appending(path: "hooks.json")

        #expect(
            AgentHookInstaller.activityConnection(
                provider: .grok, destination: file, paths: paths) == false)
        let tools = home.appending(path: "mcp_config.json")
        #expect(
            AntigravityToolServerConfiguration.readStatusIfKnown(
                destination: tools, cliPath: "/x/rafu", entryName: "rafu") == .notConnected)

        try Data("not json".utf8).write(to: file)
        try Data("not json".utf8).write(to: tools)
        #expect(
            AgentHookInstaller.activityConnection(
                provider: .grok, destination: file, paths: paths) == nil)
        #expect(
            AntigravityToolServerConfiguration.readStatusIfKnown(
                destination: tools, cliPath: "/x/rafu", entryName: "rafu") == nil)
    }
}
