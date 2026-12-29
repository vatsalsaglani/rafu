@testable import RafuApp

extension LanguageServerSession {
    /// A session on a scripted in-memory server. The limits of the product (2 s
    /// for a request, 15 s for the handshake) end before a loaded Mac runs the
    /// script, and the answer is then `nil`. These limits only end a hang. A
    /// test of a limit gives its own.
    static func scripted(
        connection: JSONRPCConnection, serverName: String = "fake-server",
        rootURI: String = "file:///workspace", initializationOptions: JSONValue? = nil,
        requestTimeout: Duration = TestPolling.deadline,
        handshakeTimeout: Duration = TestPolling.deadline
    ) -> LanguageServerSession {
        LanguageServerSession(
            connection: connection, serverName: serverName, rootURI: rootURI,
            initializationOptions: initializationOptions, requestTimeout: requestTimeout,
            handshakeTimeout: handshakeTimeout)
    }
}
