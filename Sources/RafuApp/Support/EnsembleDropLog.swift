import AppKit
import Foundation
import OSLog
import UniformTypeIdentifiers

/// Diagnostics for drags onto an Ensemble board (category `ensemble-drop`).
///
/// It logs only fixed enum names, booleans, counts, type identifiers and
/// error domains and codes, all `.public`. It never logs a session id, a
/// path, a title or message text. A drag that hovers logs once when it
/// enters and again only when its accept result changes, never on every
/// hover update. See `docs/references/diagnostics-export.md`.
nonisolated enum EnsembleDropLog {
    static let category = "ensemble-drop"
    static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "dev.vatsalsaglani.rafu", category: category)

    /// Which half of the board's drop target saw the drag.
    enum Half: String, Sendable {
        case swiftUI
        case appKit
    }

    /// The enum case name of a payload, with no associated value.
    static func caseName(_ payload: CanvasBoardDragPayload) -> String {
        switch payload {
        case .agentSession: "agentSession"
        case .terminalGroup: "terminalGroup"
        case .agentStart: "agentStart"
        case .rosterAgentStart: "rosterAgentStart"
        }
    }

    /// The enum case name of a decoded board content, with no associated value.
    static func caseName(_ content: CanvasBoardDropContent) -> String {
        switch content {
        case .files: "files"
        case .agentSession: "agentSession"
        case .tab: "tab"
        case .terminalGroup: "terminalGroup"
        case .agentStart: "agentStart"
        case .rosterAgentStart: "rosterAgentStart"
        }
    }

    /// The name of a decode failure: `tooLarge`, `unsafeIdentifier`, or
    /// `malformed` for any JSON error.
    static func decodeFailureName(_ error: any Error) -> String {
        switch error as? CanvasBoardDragPayload.DecodeError {
        case .tooLarge?: "tooLarge"
        case .unsafeIdentifier?: "unsafeIdentifier"
        case nil: "malformed"
        }
    }

    /// Type identifiers sorted and joined, bounded to 32 entries. Type
    /// identifiers are not user content.
    static func typeList(_ identifiers: [String]) -> String {
        let sorted = Array(Set(identifiers)).sorted()
        let shown = sorted.prefix(32).joined(separator: ",")
        return sorted.count > 32 ? shown + ",+\(sorted.count - 32)" : shown
    }

    // MARK: Events

    /// Once at app start: how this process sees the private drag type.
    static func logTypeDeclaration() {
        let type = UTType.rafuEnsembleDrag
        let fromTag = UTType(type.identifier)
        logger.notice(
            """
            type id=\(type.identifier, privacy: .public) \
            isDeclared=\(type.isDeclared, privacy: .public) \
            isDynamic=\(type.isDynamic, privacy: .public) \
            conformsItem=\(type.conforms(to: .item), privacy: .public) \
            conformsData=\(type.conforms(to: .data), privacy: .public) \
            lookupDeclared=\(fromTag?.isDeclared ?? false, privacy: .public) \
            lookupConformsItem=\(fromTag?.conforms(to: .item) ?? false, privacy: .public)
            """)
    }

    /// Once when a board drag starts (`makeItemProvider`). It also counts
    /// the start (`EnsembleDropLogState.dragStartCount`), so a press that
    /// moved but started no drag can be told apart.
    ///
    /// Every caller is an `.onDrag` closure or a `@MainActor` method, so this
    /// runs on the main thread; `Thread.isMainThread` proves it before
    /// `MainActor.assumeIsolated`. Any other thread hops to the main queue.
    static func logDragStart(payload: CanvasBoardDragPayload, encoded: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { logDragStart(payload: payload, encoded: encoded) }
            return
        }
        MainActor.assumeIsolated {
            EnsembleDropLogState.dragStartCount &+= 1
            let window = EnsembleDropWindowState(EnsembleDropLogState.eventWindow())
            logger.notice(
                """
                drag start payload=\(caseName(payload), privacy: .public) \
                encoded=\(encoded, privacy: .public) \
                type=\(UTType.rafuEnsembleDrag.identifier, privacy: .public) \
                fullScreen=\(window.fullScreenText, privacy: .public)
                """)
        }
    }

    /// A hover event: drag entered, or the accept result changed.
    static func logHover(
        _ event: String, half: Half, hasEnsembleDrag: Bool, hasEditorDrag: Bool,
        hasFileURL: Bool, valid: Bool, branch: String, pasteboardTypes: [String]?,
        fullScreen: Bool?
    ) {
        logger.notice(
            """
            \(event, privacy: .public) half=\(half.rawValue, privacy: .public) \
            hasEnsembleDrag=\(hasEnsembleDrag, privacy: .public) \
            hasEditorDrag=\(hasEditorDrag, privacy: .public) \
            hasFileURL=\(hasFileURL, privacy: .public) \
            valid=\(valid, privacy: .public) branch=\(branch, privacy: .public) \
            types=\(pasteboardTypes.map(typeList) ?? "-", privacy: .public) \
            fullScreen=\(flag(fullScreen), privacy: .public)
            """)
    }

    /// The start of a drop: what arrived and which branch takes it.
    static func logPerform(
        half: Half, hasEnsembleDrag: Bool, hasEditorDrag: Bool, hasFileURL: Bool,
        valid: Bool, branch: String, providerCount: Int, providerTypes: [String]?,
        fullScreen: Bool?
    ) {
        logger.notice(
            """
            performDrop half=\(half.rawValue, privacy: .public) \
            hasEnsembleDrag=\(hasEnsembleDrag, privacy: .public) \
            hasEditorDrag=\(hasEditorDrag, privacy: .public) \
            hasFileURL=\(hasFileURL, privacy: .public) \
            valid=\(valid, privacy: .public) branch=\(branch, privacy: .public) \
            providers=\(providerCount, privacy: .public) \
            providerTypes=\(providerTypes.map(typeList) ?? "-", privacy: .public) \
            fullScreen=\(flag(fullScreen), privacy: .public)
            """)
    }

    /// `true`, `false`, or `-` when the value is not known (no window).
    static func flag(_ value: Bool?) -> String {
        value.map { $0 ? "true" : "false" } ?? "-"
    }

    /// The SwiftUI half's drop proposal, logged once per drag and change
    /// (`EnsembleDropProposalGate`).
    static func logProposal(_ proposal: CanvasDropAcceptance) {
        logger.notice(
            "dropUpdated half=swiftUI proposal=\(proposalName(proposal), privacy: .public)")
    }

    /// A fixed word for a drop proposal.
    static func proposalName(_ proposal: CanvasDropAcceptance) -> String {
        switch proposal {
        case .copy: "copy"
        case .forbidden: "forbidden"
        case .cancel: "cancel"
        }
    }

    /// The drag left the SwiftUI half of the board with no drop there.
    static func logExited(half: Half, fullScreen: Bool?, buttons: Int) {
        logger.notice(
            """
            dropExited half=\(half.rawValue, privacy: .public) \
            fullScreen=\(flag(fullScreen), privacy: .public) \
            buttons=\(buttons, privacy: .public)
            """)
    }

    /// The drag left the AppKit half of the board.
    static func logDraggingExited() {
        logger.notice("draggingExited half=appKit")
    }

    /// AppKit's drag session ended. AppKit sends it to every destination
    /// the drag visited, dropped or not.
    static func logDraggingEnded(buttons: Int) {
        logger.notice("draggingEnded half=appKit buttons=\(buttons, privacy: .public)")
    }

    /// A source row's drag tracking began (`WorkspaceSession`).
    static func logSourceBegin(window: EnsembleDropWindowState) {
        logger.notice("source begin \(window.logText, privacy: .public)")
    }

    /// A source row's drag tracking ended, with the reason and the window
    /// below the pointer. No key code, no path, no title.
    static func logSourceEnd(
        reason: RafuDragSourceLifecycle.EndReason, elapsedMs: Int, buttons: Int,
        window: EnsembleDropWindowState, pointer: EnsembleDropPointerWindow
    ) {
        logger.notice(
            """
            source end reason=\(reason.rawValue, privacy: .public) \
            elapsedMs=\(elapsedMs, privacy: .public) \
            buttons=\(buttons, privacy: .public) \
            fullScreen=\(window.fullScreenText, privacy: .public) \
            \(pointer.logText, privacy: .public)
            """)
    }

    /// A key other than Escape went to Rafu while a drag was in flight.
    /// Only whether it repeats and the held buttons: never the key.
    static func logKeyDuringDrag(isRepeat: Bool, buttons: Int) {
        logger.notice(
            """
            key during drag escape=false repeat=\(isRepeat, privacy: .public) \
            buttons=\(buttons, privacy: .public)
            """)
    }

    /// A press in the navigator sidebar that moved and was held, but that
    /// started no board drag (`EnsembleDropPressRule`).
    static func logPressNoLift(
        heldMs: Int, movedPt: Int, window: EnsembleDropWindowState, hitClass: String
    ) {
        logger.notice(
            """
            press no lift heldMs=\(heldMs, privacy: .public) \
            movedPt=\(movedPt, privacy: .public) \
            fullScreen=\(window.fullScreenText, privacy: .public) \
            window=\(window.numberText, privacy: .public) \
            hitClass=\(hitClass, privacy: .public)
            """)
    }

    /// The load and decode result of an ensemble payload.
    static func logLoad(half: Half, outcome: EnsembleDropLoadOutcome) {
        logger.notice(
            """
            load half=\(half.rawValue, privacy: .public) \
            result=\(outcome.logText, privacy: .public)
            """)
    }

    /// The end of a drop.
    static func logOutcome(half: Half, _ outcome: EnsembleDropFinalOutcome) {
        logger.notice(
            """
            outcome half=\(half.rawValue, privacy: .public) \
            result=\(outcome.logText, privacy: .public)
            """)
    }
}

/// What loading an ensemble drag payload gave. Pure, so it can be tested.
nonisolated enum EnsembleDropLoadOutcome: Equatable, Sendable {
    /// The provider or pasteboard gave no data and no error.
    case noData
    /// The provider failed with this error.
    case loadError(domain: String, code: Int)
    /// The data did not decode: `tooLarge`, `unsafeIdentifier`, `malformed`.
    case decodeFailed(String)
    case decoded(CanvasBoardDragPayload)

    /// Data wins over an error: a provider that gives both still decodes.
    static func resolve(data: Data?, error: (any Error)?) -> Self {
        if let data {
            do {
                return .decoded(try CanvasBoardDragPayload(data: data))
            } catch {
                return .decodeFailed(EnsembleDropLog.decodeFailureName(error))
            }
        }
        if let error {
            let nsError = error as NSError
            return .loadError(domain: nsError.domain, code: nsError.code)
        }
        return .noData
    }

    var payload: CanvasBoardDragPayload? {
        if case .decoded(let payload) = self { payload } else { nil }
    }

    /// Fixed words, an error domain and code, or a payload case name.
    var logText: String {
        switch self {
        case .noData: "noData"
        case .loadError(let domain, let code): "loadError domain=\(domain) code=\(code)"
        case .decodeFailed(let name): "decodeFailed \(name)"
        case .decoded(let payload): "decoded \(EnsembleDropLog.caseName(payload))"
        }
    }
}

/// How a board drop ended.
nonisolated enum EnsembleDropFinalOutcome: Equatable, Sendable {
    /// The board took the drop (a card was added or a terminal moved).
    case added(String)
    /// The drop was refused; the reason is a fixed word.
    case refused(String)

    var logText: String {
        switch self {
        case .added(let kind): "added \(kind)"
        case .refused(let reason): "refused \(reason)"
        }
    }
}

/// When a hover result is worth a log line. A drag is named by the drag
/// pasteboard's change count, so one drag logs once on entry and again only
/// when its accept result changes. Pure, so it can be tested.
nonisolated struct EnsembleDropLogGate: Equatable, Sendable {
    struct Key: Equatable, Sendable {
        var drag: Int
        var valid: Bool
    }

    private(set) var last: Key?

    /// True when `current` differs from the last logged key, and remembers it.
    mutating func shouldLog(_ current: Key) -> Bool {
        guard current != last else { return false }
        last = current
        return true
    }

    /// Forgets the last key, so the next hover logs again.
    mutating func reset() { last = nil }
}

/// When the SwiftUI half's drop proposal is worth a log line: once per drag
/// (the drag pasteboard's change count) and proposal. Pure, so it can be
/// tested.
nonisolated struct EnsembleDropProposalGate: Equatable, Sendable {
    struct Key: Equatable, Sendable {
        var drag: Int
        var proposal: CanvasDropAcceptance
    }

    private(set) var last: Key?

    /// True when `current` differs from the last logged key, and remembers it.
    mutating func shouldLog(_ current: Key) -> Bool {
        guard current != last else { return false }
        last = current
        return true
    }

    /// Forgets the last key, so the next proposal logs again.
    mutating func reset() { last = nil }
}

/// The state of one window, for a log line: numbers and booleans only.
nonisolated struct EnsembleDropWindowState: Equatable, Sendable {
    /// Each value is `nil` when there is no window.
    var fullScreen: Bool?
    var windowNumber: Int?
    var isKey: Bool?
    var onActiveSpace: Bool?

    init(fullScreen: Bool?, windowNumber: Int?, isKey: Bool?, onActiveSpace: Bool?) {
        self.fullScreen = fullScreen
        self.windowNumber = windowNumber
        self.isKey = isKey
        self.onActiveSpace = onActiveSpace
    }

    @MainActor
    init(_ window: NSWindow?) {
        self.init(
            fullScreen: window.map { $0.styleMask.contains(.fullScreen) },
            windowNumber: window?.windowNumber, isKey: window?.isKeyWindow,
            onActiveSpace: window?.isOnActiveSpace)
    }

    var fullScreenText: String { EnsembleDropLog.flag(fullScreen) }
    var numberText: String { windowNumber.map(String.init) ?? "-" }

    var logText: String {
        """
        fullScreen=\(fullScreenText) window=\(numberText) \
        key=\(EnsembleDropLog.flag(isKey)) activeSpace=\(EnsembleDropLog.flag(onActiveSpace))
        """
    }
}

/// The window below the pointer: its number, its class name and whether it
/// is the drag's own window. Never a title.
nonisolated struct EnsembleDropPointerWindow: Equatable, Sendable {
    var number: Int
    var className: String
    var sameWindow: Bool

    /// `none` when no window is below the pointer, `other-process` when the
    /// window belongs to another app, else the class name of Rafu's window.
    static func className(windowNumber: Int, ownClassName: String?) -> String {
        guard windowNumber > 0 else { return "none" }
        return ownClassName ?? "other-process"
    }

    var logText: String {
        "pointerWindow=\(number) pointerWindowClass=\(className) sameWindow=\(sameWindow)"
    }

    /// The window below the mouse now. `sourceWindowNumber` is the drag's
    /// own window.
    @MainActor
    static func current(sourceWindowNumber: Int?) -> EnsembleDropPointerWindow {
        let number = NSWindow.windowNumber(
            at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        let own = number > 0 ? NSApp?.window(withWindowNumber: number) : nil
        return EnsembleDropPointerWindow(
            number: number,
            className: className(
                windowNumber: number,
                ownClassName: own.map { String(describing: type(of: $0)) }),
            sameWindow: number > 0 && number == sourceWindowNumber)
    }
}

/// The rule for a `press no lift` line: a press in the navigator sidebar
/// column that moved and was held long enough to be a drag, but that started
/// no board drag. Pure, so it can be tested.
nonisolated enum EnsembleDropPressRule {
    /// The smallest pointer movement, in points, that counts.
    static let minimumMovePoints: Double = 8
    /// The shortest press, in milliseconds, that counts.
    static let minimumHeldMilliseconds = 150

    static func shouldLog(
        movedPoints: Double, heldMilliseconds: Int, dragStarted: Bool, inSidebarColumn: Bool
    ) -> Bool {
        inSidebarColumn && !dragStarted && movedPoints >= minimumMovePoints
            && heldMilliseconds >= minimumHeldMilliseconds
    }

    /// Whether `x` (window coordinates, from the window's left edge) is in
    /// the rail-plus-sidebar column. `columnWidth` is `nil` when the sidebar
    /// is not shown (collapsed, or Zen mode): there is no column then.
    static func isInSidebarColumn(
        x: Double, windowWidth: Double, columnWidth: Double?, edge: WorkbenchSidebarEdge
    ) -> Bool {
        guard let columnWidth, columnWidth > 0 else { return false }
        switch edge {
        case .leading: return x >= 0 && x < columnWidth
        case .trailing: return x <= windowWidth && x > windowWidth - columnWidth
        }
    }
}

/// The gate of each drop half. Main actor only, like every drag callback.
@MainActor
enum EnsembleDropLogState {
    static var swiftUI = EnsembleDropLogGate()
    static var appKit = EnsembleDropLogGate()
    static var swiftUIProposal = EnsembleDropProposalGate()
    /// How many board drags started (`EnsembleDropLog.logDragStart`). A
    /// press reads it at mouse down and again at mouse up.
    static var dragStartCount = 0

    /// The window of the event AppKit handles now, else the key window.
    static func eventWindow() -> NSWindow? {
        // `NSApp` is nil in a test process with no application object.
        NSApp?.currentEvent?.window ?? NSApp?.keyWindow
    }

    /// The change count of the system drag pasteboard: it changes with each
    /// new drag. Reading it never builds an item provider.
    static var dragPasteboardChangeCount: Int { NSPasteboard(name: .drag).changeCount }

    /// The type identifiers on the system drag pasteboard. Reading types
    /// never builds an item provider or receives a file promise.
    static func dragPasteboardTypes() -> [String] {
        (NSPasteboard(name: .drag).types ?? []).map(\.rawValue)
    }
}
