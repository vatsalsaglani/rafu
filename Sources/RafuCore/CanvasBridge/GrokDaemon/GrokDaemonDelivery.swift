import Foundation

/// What one protocol delivery did.
public nonisolated enum GrokProtocolOutcome: Equatable, Sendable {
    /// The daemon queued one turn with the fixed line.
    case sent
    /// No byte of `SendAction` left Rafu. The reason is a fixed word. With
    /// `state=<number>` the session is not idle: type nothing, look again
    /// later. Any other reason: use the typed line with its screen check.
    case unavailable(String)
    /// A `SendAction` byte left Rafu and no clean result came. Never type
    /// the line for this batch.
    case uncertain(String)

    /// The reason of `unavailable` when the session was not idle.
    public static func notIdle(_ status: UInt64) -> GrokProtocolOutcome {
        .unavailable("state=\(status)")
    }

    /// The version of `grok` is not in `GrokDaemonSchema.verifiedVersions`.
    static func unverified(version: String) -> GrokProtocolOutcome {
        .unavailable(versionPrefix + version)
    }

    private static let versionPrefix = "version="

    /// The version that Rafu did not check, when that is the reason.
    public var unverifiedVersion: String? {
        guard case .unavailable(let reason) = self, reason.hasPrefix(Self.versionPrefix) else {
            return nil
        }
        return String(reason.dropFirst(Self.versionPrefix.count))
    }

    /// Whether this is the "session not idle" result.
    public var isNotIdle: Bool {
        if case .unavailable(let reason) = self { return reason.hasPrefix("state=") }
        return false
    }
}

/// The name and executable path of a process.
public nonisolated struct GrokProcessIdentity: Equatable, Sendable {
    public var name: String
    public var executablePath: String?

    public init(name: String, executablePath: String?) {
        self.name = name
        self.executablePath = executablePath
    }
}

/// Queues Rafu's fixed reminder line as one user turn on the daemon of the
/// `grok` process in a terminal's foreground (the decision record about the
/// Grok Build reminder through its private local interface, ADR 0063).
///
/// The checks, in order (the caller did the first: a fresh foreground
/// group that is not the shell):
/// 2. the process is `grok` and its version is verified;
/// 3. it holds exactly one session lease (first read);
/// 4. its socket and folder are this user's own, and so is the peer;
/// 5. the daemon lists that one id, loaded (`last_event_id` above 0) and
///    idle with no running or queued turn;
/// 6. the terminal still shows the same process and generation (`recheck`,
///    on the main actor);
/// 7. a second lease read gives the same id;
/// 8. `SendAction` QUEUE. Nothing runs between 7 and the first byte of 8.
///
/// Every outcome reason is a fixed word: never the line, a path or an id. A
/// version that is not verified adds its digits and dots (`version=2.0.25`).
public nonisolated struct GrokDaemonDelivery: Sendable {
    /// This user's resolved home folder, or `nil` when it is not readable.
    public var home: String?
    public var describe: @Sendable (Int32) -> GrokProcessIdentity?
    public var openPaths: @Sendable (Int32) -> [String]?
    public var timeouts: GrokDaemonClient.Timeouts
    public var verifiedVersions: Set<String>

    public init(
        home: String?, describe: @escaping @Sendable (Int32) -> GrokProcessIdentity?,
        openPaths: @escaping @Sendable (Int32) -> [String]?,
        timeouts: GrokDaemonClient.Timeouts = GrokDaemonClient.Timeouts(),
        verifiedVersions: Set<String> = GrokDaemonSchema.verifiedVersions
    ) {
        self.home = home
        self.describe = describe
        self.openPaths = openPaths
        self.timeouts = timeouts
        self.verifiedVersions = verifiedVersions
    }

    /// Steps 2 to 8 for the `grok` process `processID`. Off the main actor;
    /// the blocking socket work holds one thread for at most the total
    /// deadline. `recheck` is step 6.
    @concurrent
    public func deliver(
        text: String, processID: Int32, recheck: @escaping @MainActor @Sendable () -> Bool
    ) async -> GrokProtocolOutcome {
        let start = ContinuousClock.now
        // Step 2.
        guard let identity = describe(processID),
            identity.name.hasPrefix(AgentHookGrokInput.processNamePrefix)
        else { return .unavailable("not-grok") }
        guard let path = identity.executablePath,
            let version = GrokDaemonSchema.version(executablePath: path)
        else { return .unavailable("version") }
        guard verifiedVersions.contains(version) else { return .unverified(version: version) }
        guard let home else { return .unavailable("fds") }
        // Step 3.
        let lease: String
        switch readLease(processID: processID, home: home) {
        case .success(let id): lease = id
        case .failure(let refusal): return .unavailable(refusal.reason)
        }
        if Task.isCancelled { return .unavailable("cancelled") }
        // Step 4.
        let client: GrokDaemonClient
        do {
            client = try GrokDaemonClient(
                socketPath: GrokDaemonSchema.socketPath(home: home, processID: processID),
                timeouts: timeouts, start: start)
        } catch {
            return .unavailable(error.reason)
        }
        // Step 5.
        do {
            let rows = try client.lookupSession(id: lease)
            guard rows.count == 1, let row = rows.first, row.id == lease else {
                return .unavailable("lease-unlisted")
            }
            guard row.lastEventID > 0 else { return .unavailable("lease-unloaded") }
            guard row.status == GrokDaemonSchema.SessionStatus.idle, !row.hasRunningTurn,
                row.queuedTurns == 0
            else { return .notIdle(row.status) }
        } catch {
            return .unavailable(error.reason)
        }
        // Step 6. The connection stays open across this one hop.
        guard await recheck() else { return .unavailable("target-changed") }
        if Task.isCancelled { return .unavailable("cancelled") }
        if client.isPastDeadline { return .unavailable("timeout") }
        // Step 7, then step 8 with no suspension in between.
        switch readLease(processID: processID, home: home) {
        case .success(let id) where id == lease: break
        case .success: return .unavailable("lease-changed")
        case .failure(let refusal): return .unavailable(refusal.reason)
        }
        do {
            let result = try client.sendAction(sessionID: lease, text: text)
            guard !result.turnID.isEmpty, result.deliveredAs == GrokDaemonSchema.queueDelivery
            else { return .uncertain("decode") }
            return .sent
        } catch {
            return client.sendActionStarted
                ? .uncertain(error.reason) : .unavailable(error.reason)
        }
    }

    private struct LeaseRefusal: Error {
        let reason: String
    }

    private func readLease(processID: Int32, home: String) -> Result<String, LeaseRefusal> {
        guard let paths = openPaths(processID) else { return .failure(.init(reason: "fds")) }
        switch GrokSessionLease.resolve(openPaths: paths, home: home) {
        case .one(let id): return .success(id)
        case .none: return .failure(.init(reason: "lease=0"))
        case .many: return .failure(.init(reason: "lease=many"))
        }
    }
}
