import Foundation

/// Private, local transport messages. The token must never be written to logs.
public nonisolated struct CanvasBridgeRequest: Codable, Hashable, Sendable {
    public var token: String
    public var clientID: String
    public var operation: String
    public var provider: String?
    public var threadID: String?
    public var endpoint: String?
    public var executable: String?
    public var destination: String?
    public var text: String?
    public var reason: String?
    /// Present only for `operation == "tool"`. Older peers ignore it.
    public var agentCall: CanvasAgentToolCall?
    /// Present only for `approvalOpen`: the sanitized request. Older peers ignore it.
    public var approval: CanvasAgentRequest?
    /// Present only for `approvalClose`: the request that no longer waits.
    public var approvalKey: UUID?
    /// Present only for `agent_profile`: the launcher starts an interactive
    /// agent that attaches the bridge. The app records the profile as in use
    /// only then, not for `claude --version`. Older peers ignore it.
    public var attached: Bool?
    /// Present only for `suspend`: the frame that caused it, a
    /// `CanvasRelayCause` word. The app logs it only when it is one of those
    /// words. Older peers ignore it.
    public var cause: String?

    public init(
        token: String, operation: String, clientID: String = UUID().uuidString,
        provider: String? = nil,
        threadID: String? = nil, endpoint: String? = nil, executable: String? = nil,
        destination: String? = nil, text: String? = nil, reason: String? = nil,
        agentCall: CanvasAgentToolCall? = nil, approval: CanvasAgentRequest? = nil,
        approvalKey: UUID? = nil, attached: Bool? = nil, cause: String? = nil
    ) {
        self.token = token
        self.clientID = clientID
        self.operation = operation
        self.provider = provider
        self.threadID = threadID
        self.endpoint = endpoint
        self.executable = executable
        self.destination = destination
        self.text = text
        self.reason = reason
        self.agentCall = agentCall
        self.approval = approval
        self.approvalKey = approvalKey
        self.attached = attached
        self.cause = cause
    }
}

/// Why the Codex relay suspended a link: the kind of frame it saw. Fixed
/// words only; they name no thread, path or text.
public nonisolated enum CanvasRelayCause: String, Codable, CaseIterable, Sendable {
    /// The terminal started a thread (`/new`, or the automatic recap).
    case threadStart = "thread_start"
    case fork
    case unsubscribe
    /// A terminal request for another thread.
    case foreignRequest = "foreign_request"
    /// A server frame for another thread.
    case foreignEvent = "foreign_event"
    /// The terminal connection ended or failed.
    case transport
}

public nonisolated struct CanvasBridgeResponse: Codable, Hashable, Sendable {
    public var error: String?
    public var peers: [CanvasBridgePeer]
    public var messages: [CanvasBridgeMessage]
    /// The result of an orchestration tool call. Optional for older peers.
    public var toolResult: CanvasAgentToolResult?
    /// A stable class for an error the peer can act on without matching text.
    /// Optional; older peers ignore it.
    public var code: String?
    /// The answer `approvalPoll` returns, when the user chose one. Optional
    /// for older peers.
    public var approvalDecision: CanvasAgentRequestAnswer?
    /// The answer to the launcher's `agent_profile` question. Optional for
    /// older peers.
    public var agentProfile: CanvasBridgeAgentProfile?

    /// The app no longer knows this client. The MCP server registers again.
    public static let unregisteredCode = "unregistered"
    public static let unregisteredMessage = "Session is not registered."

    public init(
        error: String? = nil, peers: [CanvasBridgePeer] = [],
        messages: [CanvasBridgeMessage] = [], toolResult: CanvasAgentToolResult? = nil,
        code: String? = nil, approvalDecision: CanvasAgentRequestAnswer? = nil,
        agentProfile: CanvasBridgeAgentProfile? = nil
    ) {
        self.error = error
        self.peers = peers
        self.messages = messages
        self.toolResult = toolResult
        self.code = code
        self.approvalDecision = approvalDecision
        self.agentProfile = agentProfile
    }
}

/// The app's answer to the launcher's question "which account does this
/// terminal node use for this agent?" (`profileOperation`). The launcher
/// applies it before it starts the agent, also for a command that does not
/// attach the bridge, such as `claude auth login`.
///
/// - `none`: the node uses the default account. The launcher changes nothing.
/// - `profile`: set the kind's folder variable to `configDirectory` and remove
///   each name in `removes` that is in the kind's fixed list.
/// - `missing`: the node names a profile that is not there. The launcher
///   starts nothing; it never falls back to the default account.
public nonisolated struct CanvasBridgeAgentProfile: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        case none
        case profile
        case missing
    }

    /// The launcher's bridge operation.
    public static let profileOperation = "agent_profile"

    public var state: State
    public var name: String?
    /// The folder text exactly as stored. Never logged and never printed.
    public var configDirectory: String?
    public var removes: [String]

    public init(
        state: State, name: String? = nil, configDirectory: String? = nil, removes: [String] = []
    ) {
        self.state = state
        self.name = name
        self.configDirectory = configDirectory
        self.removes = removes
    }

    public static let defaultAccount = CanvasBridgeAgentProfile(state: .none)
    public static let missing = CanvasBridgeAgentProfile(state: .missing)

    private enum CodingKeys: String, CodingKey {
        case state, name, configDirectory, removes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decode(State.self, forKey: .state)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        configDirectory = try container.decodeIfPresent(String.self, forKey: .configDirectory)
        removes = try container.decodeIfPresent([String].self, forKey: .removes) ?? []
    }
}

public nonisolated struct CanvasBridgePeer: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var kind: String
    public var connected: Bool
    public var provider: String?
    public var mention: String?
    /// Message-link state, distinct from whether delivery is currently permitted.
    public var linkState: String?
    /// How many messages wait for this peer to take them. A count, never a body.
    public var pending: Int?
    /// "expired" or "failed" when the last message to this peer was dropped or
    /// refused; cleared by the next message the peer takes.
    public var lastDelivery: String?
    /// The agent profile (account) name of the peer's agent, or `nil` for the
    /// default account. A name only: never a folder or an email.
    public var profile: String?
    /// Why a Disconnected link is down, as a fixed word: `agent_not_running`,
    /// `tools_not_connected`, `session_ended`, `conversation_changed` or
    /// `connection_lost`. `nil` for any other state. An older reader ignores
    /// it.
    public var linkReason: String?
    /// The next call when the peer's agent is stopped. A fixed sentence with the
    /// node id; nil in any other case.
    public var next: String?

    public init(
        id: String, title: String, kind: String, connected: Bool, provider: String? = nil,
        mention: String? = nil, linkState: String? = nil, pending: Int? = nil,
        lastDelivery: String? = nil, profile: String? = nil, linkReason: String? = nil,
        next: String? = nil
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.connected = connected
        self.provider = provider
        self.mention = mention
        self.linkState = linkState
        self.pending = pending
        self.lastDelivery = lastDelivery
        self.profile = profile
        self.linkReason = linkReason
        self.next = next
    }

    /// A display-name alias, not an identity. Duplicate aliases require an explicit peer ID.
    /// The byte bound leaves room for every peer in the bounded IPC response.
    public static func mention(for title: String) -> String {
        let folded = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).lowercased()
        var handle = ""
        var needsSeparator = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                let addition = (needsSeparator && !handle.isEmpty ? "-" : "") + String(scalar)
                guard handle.utf8.count + addition.utf8.count <= 40 else { break }
                handle += addition
                needsSeparator = false
            } else if !handle.isEmpty {
                needsSeparator = true
            }
        }
        return "@" + (handle.isEmpty ? "terminal" : handle)
    }
}

public nonisolated struct CanvasBridgeMessage: Codable, Hashable, Sendable {
    public var id: String
    public var source: String
    public var text: String
    /// The sender's @mention and a bounded title, so the receiver can answer.
    /// Optional: an older peer sends neither.
    public var sourceMention: String?
    public var sourceTitle: String?

    public init(
        id: String, source: String, text: String, sourceMention: String? = nil,
        sourceTitle: String? = nil
    ) {
        self.id = id
        self.source = source
        self.text = text
        self.sourceMention = sourceMention
        self.sourceTitle = sourceTitle
    }

    /// The sender mention when it is a plain `@handle` of at most 64 bytes.
    /// Anything else is dropped, never repaired: the first line of a received
    /// message is Rafu's own text and must not carry text a peer controls.
    public var safeSourceMention: String? {
        guard let mention = sourceMention, mention.utf8.count <= 64, mention.utf8.count > 1,
            mention.hasPrefix("@")
        else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return mention.dropFirst().unicodeScalars.allSatisfy { allowed.contains($0) }
            ? mention : nil
    }

    /// The peer id when it is a UUID, which is what Rafu always sends.
    private var safeSourceID: String? {
        UUID(uuidString: source) == nil ? nil : source
    }

    /// The tail that ends every first line: a reply is the default, and only an
    /// instruction from the sender not to reply, or a plain result, stops it. A
    /// constant, so no peer text enters it.
    private static let replyRule =
        "unless the message below says not to reply. An instruction below not to use Rafu tools does not stop this one reply. Do not reply to a message that only gives a result or an acknowledgement."

    /// The text the receiving agent sees: a Rafu-written first line that names the
    /// sender and says to send the result back by default, then the sender's text
    /// unchanged.
    public var framedText: String {
        let line: String
        switch (safeSourceMention, safeSourceID) {
        case (let mention?, let id?):
            line =
                "Ensemble message from \(mention) (peer id \(id)). When you finish, send your result, or the reason you cannot do it, to that mention or peer id with send_message, "
                + Self.replyRule
        case (nil, let id?):
            line =
                "Ensemble message from peer id \(id). When you finish, send your result, or the reason you cannot do it, to that peer id with send_message, "
                + Self.replyRule
        case (let mention?, nil):
            line =
                "Ensemble message from \(mention). When you finish, send your result, or the reason you cannot do it, to that mention with send_message, "
                + Self.replyRule
        case (nil, nil):
            line =
                "Ensemble message from a connected peer. Use list_connections to find it. When you finish, send your result, or the reason you cannot do it, to it with send_message, "
                + Self.replyRule
        }
        return line + "\n" + text
    }
}
