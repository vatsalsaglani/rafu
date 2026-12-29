import Foundation
import RafuCore

/// One state of a rich view that passed the checks.
nonisolated struct ChatRichView: Equatable, Sendable {
    let envelope: ChatViewEnvelope
    /// The agent can still change the view.
    var isOpen: Bool
    /// The spec with a state value for each control.
    let spec: ChatRichSpec

    /// One name and one revision always have the same spec.
    static func == (one: ChatRichView, other: ChatRichView) -> Bool {
        one.envelope.name == other.envelope.name && one.envelope.place == other.envelope.place
            && one.envelope.revision == other.envelope.revision && one.isOpen == other.isOpen
    }
}

/// What a reply names: the terminal, the conversation and the name. Only the
/// name comes from the agent.
nonisolated struct ChatRichReference: Hashable, Sendable {
    let place: ChatViewPlace
    let session: String
    let name: ChatViewName
}

/// The live state of one rich view. A row reads only its own source, so a
/// change of one view draws no other row again.
@Observable @MainActor
final class ChatRichViewSource {
    enum Content: Equatable {
        case view(ChatRichView)
        /// Rafu has the copy, but the rules of this version refuse it.
        case earlierRafu(ChatViewEnvelope)
        /// No copy for this terminal and this conversation.
        case missing
        /// The user deleted the copy in this run of Rafu.
        case deleted
    }

    let reference: ChatRichReference
    /// Nil until the copy is read.
    private(set) var content: Content?

    @ObservationIgnored private var newest: Content?
    @ObservationIgnored private var lastDraw: ContinuousClock.Instant?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let time: ChatRichViews.Time
    @ObservationIgnored fileprivate var lastUse: UInt64 = 0

    init(reference: ChatRichReference, time: ChatRichViews.Time) {
        self.reference = reference
        self.time = time
    }

    static let shortestTime = Duration.seconds(1) / ChatViewLimits.drawnChangesPerSecond

    /// The newest state, also when the row does not show it yet.
    var newestView: ChatRichView? {
        if case .view(let view) = newest { view } else { nil }
    }

    /// Shows a state now, or after a short time when the last one is too new. The
    /// states between two draws never show, and the last one always does.
    func show(_ content: Content) {
        // A read that started before the deletion does not bring the view back.
        guard newest != .deleted else { return }
        if case .view(let new) = content, let old = newestView,
            new.envelope.revision < old.envelope.revision
        {
            return
        }
        newest = content
        guard waiting == nil else { return }
        let now = time.now()
        if let lastDraw, now - lastDraw < Self.shortestTime {
            let rest = Self.shortestTime - (now - lastDraw)
            waiting = Task { [weak self, time] in
                try? await time.sleep(rest)
                self?.waiting = nil
                self?.draw()
            }
        } else {
            draw()
        }
    }

    private func draw() {
        guard content != newest else { return }
        lastDraw = time.now()
        content = newest
    }

    fileprivate func close() {
        guard case .view(var view) = newest, view.isOpen else { return }
        view.isOpen = false
        show(.view(view))
    }

    fileprivate func forget() {
        // A name that never had a view keeps its reason.
        guard newest != nil, newest != .missing else { return }
        waiting?.cancel()
        waiting = nil
        newest = .deleted
        content = .deleted
    }
}

/// The rich views of all chats: the one way to the saved copies, and the live
/// state of each view that a window shows.
///
/// A view closes when the user writes to its agent, when the conversation of the
/// terminal changes, and when the agent stops (`close(for:on:)`). A new view
/// closes the one before it here.
@MainActor
final class ChatRichViews {
    /// Tests give their own time.
    struct Time: Sendable {
        var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
        var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    /// A view after a tool call.
    struct Made: Sendable {
        let envelope: ChatViewEnvelope
        let checked: ChatRichCatalog.Checked
    }

    enum Change: Sendable {
        case spec(String)
        case patches(String)
    }

    static let shared = ChatRichViews(store: ChatViewStore(root: defaultRoot))

    let store: ChatViewStore
    /// The session that the chat shows for a terminal.
    let sessionID: (CanvasID, CanvasCardID) -> String?
    /// The setting "Views in replies" of the user.
    let areOn: () -> Bool
    private let time: Time
    private var sources: [ChatRichReference: ChatRichViewSource] = [:]
    private var useCount: UInt64 = 0
    private var hasSwept = false
    /// The last change of each terminal. The next one waits for it, so that two
    /// calls at one time do not lose a change.
    private var changes: [ChatViewPlace: (id: UUID, task: Task<Void, Never>)] = [:]
    /// Three terminals with the most views that a terminal can have.
    static let sourceLimit = 120

    init(
        store: ChatViewStore, time: Time = Time(),
        sessionID: @escaping (CanvasID, CanvasCardID) -> String? = {
            EnsembleChatServices.shared.conversations?.liveSessionID(board: $0, card: $1)
        },
        areOn: @escaping () -> Bool = { AppearanceSettings.shared.effective.chatReplyViews != .off }
    ) {
        self.store = store
        self.time = time
        self.sessionID = sessionID
        self.areOn = areOn
    }

    /// `Application Support/<app>/ChatViews`. A process with no app bundle, for
    /// example a test, gets a temporary folder.
    private static var defaultRoot: URL {
        let identity = RafuAppIdentity.current
        let base =
            Bundle.main.bundleIdentifier == identity.bundleIdentifier
            ? identity.applicationSupportRoot()
            : FileManager.default.temporaryDirectory.appending(
                path: "rafu-\(UUID().uuidString)", directoryHint: .isDirectory)
        return base.appending(path: ChatViewStore.folderName, directoryHint: .isDirectory)
    }

    // MARK: For the tool

    /// Saves a new view. The view that was open in this terminal closes.
    ///
    /// Throws `ChatRichCatalog.Refusal` or `ChatViewStoreError`, and then nothing
    /// changed.
    func create(at place: ChatViewPlace, session: String?, title: String, spec: String)
        async throws -> Made
    {
        try await inOrder(at: place) { [self] in
            sweepOnce()
            let checked = try await Self.checked(.spec(spec), stored: "")
            let envelope = try await store.create(
                at: place, session: session, title: title,
                catalogVersion: ChatRichCatalog.version, spec: checked.text)
            for (reference, source) in sources
            where reference.place == place && reference.name != envelope.name {
                source.close()
            }
            show(envelope, checked)
            return Made(envelope: envelope, checked: checked)
        }
    }

    /// Changes the open view of this terminal. Patches apply to the saved spec,
    /// and Rafu examines and saves the full result.
    func update(at place: ChatViewPlace, name: ChatViewName, session: String?, change: Change)
        async throws -> Made
    {
        try await inOrder(at: place) { [self] in
            // The chat can forget the conversation for a time. The open view of the
            // same terminal still knows it.
            let session = session ?? openSession(of: name, at: place)
            let stored = try await store.openSpec(at: place, name: name, session: session)
            let checked = try await Self.checked(change, stored: stored)
            let envelope = try await store.update(
                at: place, name: name, session: session,
                catalogVersion: ChatRichCatalog.version, spec: checked.text)
            show(envelope, checked)
            return Made(envelope: envelope, checked: checked)
        }
    }

    private func openSession(of name: ChatViewName, at place: ChatViewPlace) -> String? {
        sources.first {
            $0.key.place == place && $0.key.name == name && $0.value.newestView?.isOpen == true
        }?.key.session
    }

    @concurrent
    private static func checked(_ change: Change, stored: String) async throws
        -> ChatRichCatalog.Checked
    {
        switch change {
        case .spec(let text): try ChatRichCatalog.check(text)
        case .patches(let patches): try await ChatRichCatalog.applying(patches, to: stored)
        }
    }

    private func inOrder<Value: Sendable>(
        at place: ChatViewPlace, _ work: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        try await enqueue(at: place, work).value
    }

    /// The work has its place in the order when this returns.
    @discardableResult
    private func enqueue<Value: Sendable>(
        at place: ChatViewPlace, _ work: @escaping @MainActor () async throws -> Value
    ) -> Task<Value, any Error> {
        let earlier = changes[place]?.task
        let id = UUID()
        let task = Task {
            await earlier?.value
            defer { if changes[place]?.id == id { changes[place] = nil } }
            return try await work()
        }
        changes[place] = (id, Task { _ = await task.result })
        return task
    }

    /// Old copies go one time after each start of Rafu, at the first use.
    private func sweepOnce() {
        guard !hasSwept else { return }
        hasSwept = true
        Task { await store.sweep() }
    }

    private func show(_ envelope: ChatViewEnvelope, _ checked: ChatRichCatalog.Checked) {
        // With no session, the first reply that names the view gives it.
        guard let session = envelope.session else { return }
        let reference = ChatRichReference(
            place: envelope.place, session: session, name: envelope.name)
        source(for: reference).show(
            .view(
                ChatRichView(
                    envelope: envelope, isOpen: envelope.isOpen, spec: ChatRichSpec(checked.spec))))
    }

    // MARK: For a row

    /// The same reference gives the same source while a window uses it. A body can
    /// call it: it reads no file.
    func source(for reference: ChatRichReference) -> ChatRichViewSource {
        useCount += 1
        if let source = sources[reference] {
            source.lastUse = useCount
            return source
        }
        if sources.count >= Self.sourceLimit { removeOldSource() }
        let source = ChatRichViewSource(reference: reference, time: time)
        source.lastUse = useCount
        sources[reference] = source
        return source
    }

    /// Reads the copy one time. It can come from another version of Rafu, or a
    /// program can have changed the file, so Rafu examines the spec again.
    func load(_ source: ChatRichViewSource) async {
        switch source.content {
        case .view, .deleted: return
        case .earlierRafu, .missing, nil: break
        }
        sweepOnce()
        let reference = source.reference
        try? await inOrder(at: reference.place) { [self] in
            guard source.newestView == nil else { return }
            guard
                let envelope = try? await store.read(
                    at: reference.place, name: reference.name, session: reference.session)
            else {
                source.show(.missing)
                return
            }
            source.show(await Self.content(envelope))
        }
    }

    @concurrent
    private static func content(_ envelope: ChatViewEnvelope) async -> ChatRichViewSource.Content {
        guard let checked = try? ChatRichCatalog.check(envelope.spec) else {
            return .earlierRafu(envelope)
        }
        return .view(
            ChatRichView(
                envelope: envelope, isOpen: envelope.isOpen, spec: ChatRichSpec(checked.spec)))
    }

    /// An open view can change, so it stays.
    private func removeOldSource() {
        let old = sources.filter { $0.value.newestView?.isOpen != true }
            .min { $0.value.lastUse < $1.value.lastUse }
        if let old { sources[old.key] = nil }
    }

    // MARK: Closing and deletion

    /// The user wrote to the agent of this terminal, its conversation changed, or
    /// it stopped. A message of another agent is not a reason.
    nonisolated static let closeLive: @MainActor (CanvasCardID, CanvasID) -> Void = { card, board in
        shared.close(for: card, on: board)
    }

    /// It takes its place in the order of the changes now, so a view that the
    /// agent makes after this call stays open.
    func close(for card: CanvasCardID, on board: CanvasID) {
        let place = ChatViewPlace(board: board.rawValue, card: card.rawValue)
        enqueue(at: place) { [self] in await closeNow(at: place) }
    }

    /// The agent can no longer change the views of this terminal.
    func closeAll(at place: ChatViewPlace) async {
        try? await inOrder(at: place) { [self] in await closeNow(at: place) }
    }

    private func closeNow(at place: ChatViewPlace) async {
        await store.closeAll(at: place)
        for (reference, source) in sources where reference.place == place { source.close() }
    }

    func sweep() async { await store.sweep() }

    func remove(_ reference: ChatRichReference) async throws(ChatViewStoreError) {
        try await store.remove(at: reference.place, name: reference.name)
        forget { $0 == reference }
    }

    /// The user deleted this Ensemble.
    func remove(board: UUID) async throws(ChatViewStoreError) {
        await finishChanges { $0.board == board }
        try await store.remove(board: board)
        forget { $0.place.board == board }
    }

    func removeAll() async throws(ChatViewStoreError) {
        await finishChanges { _ in true }
        try await store.removeAll()
        forget { _ in true }
    }

    /// The number of the saved views of all Ensembles.
    func savedCount() async -> Int { await store.count() }

    /// A change that already started would write its copy after a deletion.
    private func finishChanges(_ isAt: (ChatViewPlace) -> Bool) async {
        for task in changes.filter({ isAt($0.key) }).map({ $0.value.task }) { await task.value }
    }

    private func forget(_ isRemoved: (ChatRichReference) -> Bool) {
        // A row keeps its source, so the source stays and says that it is empty.
        for (reference, source) in sources where isRemoved(reference) { source.forget() }
    }
}
