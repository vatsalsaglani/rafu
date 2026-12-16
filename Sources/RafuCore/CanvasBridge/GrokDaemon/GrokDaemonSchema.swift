import Foundation

/// The private local interface of Grok Build's per-window daemon, reduced
/// to what Rafu uses to queue its fixed Ensemble reminder line (the decision
/// record about the Grok Build reminder through its private local
/// interface, ADR 0063).
///
/// `grok` starts one daemon for each window. It listens on the owner-only
/// Unix socket `~/.grok/agent-host/daemon-<grok pid>.sock` and speaks gRPC
/// over HTTP/2 with no application authentication. The interface has no
/// compatibility promise, so Rafu uses it only for the versions on
/// `verifiedVersions`, each checked live before it goes on the list.
///
/// Only two methods are reachable: `ListSessions` (a lookup of one session
/// id) and `SendAction` (one queued user turn). The field numbers come from
/// the descriptors in the installed `xai-grok-agent-host.cjs` of 2.0.21.
public nonisolated enum GrokDaemonSchema {
    /// The `grok` versions whose interface, lease files and queued turn were
    /// checked live. A version that is not here gets the typed line.
    public static let verifiedVersions: Set<String> = ["2.0.21"]

    /// The two methods of `agent.v1.AgentHostService` that Rafu may call.
    /// There is no other case, so the client has no path to another method.
    public enum Method: String, Sendable, CaseIterable {
        case listSessions = "ListSessions"
        case sendAction = "SendAction"

        /// The HTTP/2 `:path` of the method.
        public var path: String { "/agent.v1.AgentHostService/" + rawValue }
    }

    /// `ListAgentHostSessionsRequest`.
    enum ListSessionsField {
        static let limit = 3
        static let allWorkspaces = 8
        static let local = 13
        static let sessionID = 1000
    }

    /// `ListAgentHostSessionsResponse` and `AgentHostSession`.
    enum SessionField {
        static let sessions = 1
        static let sessionID = 1
        static let status = 2
        static let lastEventID = 3
        static let runningTurnID = 11
        static let queuedTurnIDs = 12
    }

    /// `SendAgentHostActionRequest`, `ConversationAction`, `UserMessageAction`
    /// and `UserMessage`.
    enum SendActionField {
        static let sessionID = 1
        static let action = 2
        static let delivery = 9
        static let clientInstanceID = 11
        static let userMessageAction = 1
        static let userMessage = 1
        static let text = 1
        static let messageID = 2
    }

    /// `SendAgentHostActionResponse`.
    enum SendResponseField {
        static let turnID = 1
        static let deliveredAs = 2
    }

    /// `AgentHostSendDelivery.QUEUE`: the turn waits behind a running turn
    /// and an open dialog.
    static let queueDelivery: UInt64 = 1
    /// The page limit of the lookup. One row is expected.
    static let lookupLimit: UInt64 = 8

    /// `AgentHostSessionStatus`.
    public enum SessionStatus {
        public static let idle: UInt64 = 1
        public static let running: UInt64 = 2
        public static let awaitingInput: UInt64 = 3
    }

    /// The version in the last path component of `grok`'s executable,
    /// `agent-host-<version>-macos-<arch>` (for example
    /// `agent-host-2.0.21-macos-aarch64`); `nil` for any other shape. The
    /// kernel process name is cut at 16 bytes, so the path is the source.
    public static func version(executablePath: String) -> String? {
        guard let name = executablePath.split(separator: "/").last,
            name.hasPrefix(AgentHookGrokInput.processNamePrefix)
        else { return nil }
        let rest = name.dropFirst(AgentHookGrokInput.processNamePrefix.count)
        guard let marker = rest.range(of: "-macos-") else { return nil }
        let version = rest[..<marker.lowerBound]
        let architecture = rest[marker.upperBound...]
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.count <= 4,
            parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }),
            !architecture.isEmpty,
            architecture.allSatisfy({ $0.isASCIIDigit || $0.isASCIILowercase || $0 == "_" })
        else { return nil }
        return String(version)
    }

    /// The daemon socket of the `grok` process `processID`.
    public static func socketPath(home: String, processID: Int32) -> String {
        agentHostDirectory(home: home) + "/daemon-\(processID).sock"
    }

    /// The folder of the session lease files, with a trailing `/`.
    public static func leaseDirectory(home: String) -> String {
        agentHostDirectory(home: home) + "/session-leases/"
    }

    private static func agentHostDirectory(home: String) -> String {
        var home = home
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        return home + "/.grok/agent-host"
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
    fileprivate var isASCIILowercase: Bool { isASCII && isLowercase }
}
