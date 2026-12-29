import Foundation
import Testing

@testable import RafuApp

@Suite("Pictures in the text of an agent")
struct AgentPictureLinkProviderTests {
    @Test(
        "The link says where the picture is",
        arguments: [
            ("https://example.com/a.png?q=text", "example.com", true),
            ("http://127.0.0.1:8765/a.png", "127.0.0.1", true),
            ("file:///tmp/shot.png", "shot.png", false),
            ("shots/one.png", "one.png", false),
        ])
    func place(address: String, place: String, isWeb: Bool) throws {
        let url = try #require(URL(string: address))
        #expect(AgentPictureLinkProvider.place(of: url) == place)
        #expect(AgentPictureLinkProvider.isWeb(url) == isWeb)
    }
}
