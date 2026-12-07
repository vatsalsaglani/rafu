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

    /// Once when a board drag starts (`makeItemProvider`).
    static func logDragStart(payload: CanvasBoardDragPayload, encoded: Bool) {
        logger.notice(
            """
            drag start payload=\(caseName(payload), privacy: .public) \
            encoded=\(encoded, privacy: .public) \
            type=\(UTType.rafuEnsembleDrag.identifier, privacy: .public)
            """)
    }

    /// A hover event: drag entered, or the accept result changed.
    static func logHover(
        _ event: String, half: Half, hasEnsembleDrag: Bool, hasEditorDrag: Bool,
        hasFileURL: Bool, valid: Bool, branch: String, pasteboardTypes: [String]?
    ) {
        logger.notice(
            """
            \(event, privacy: .public) half=\(half.rawValue, privacy: .public) \
            hasEnsembleDrag=\(hasEnsembleDrag, privacy: .public) \
            hasEditorDrag=\(hasEditorDrag, privacy: .public) \
            hasFileURL=\(hasFileURL, privacy: .public) \
            valid=\(valid, privacy: .public) branch=\(branch, privacy: .public) \
            types=\(pasteboardTypes.map(typeList) ?? "-", privacy: .public)
            """)
    }

    /// The start of a drop: what arrived and which branch takes it.
    static func logPerform(
        half: Half, hasEnsembleDrag: Bool, hasEditorDrag: Bool, hasFileURL: Bool,
        valid: Bool, branch: String, providerCount: Int, providerTypes: [String]?
    ) {
        logger.notice(
            """
            performDrop half=\(half.rawValue, privacy: .public) \
            hasEnsembleDrag=\(hasEnsembleDrag, privacy: .public) \
            hasEditorDrag=\(hasEditorDrag, privacy: .public) \
            hasFileURL=\(hasFileURL, privacy: .public) \
            valid=\(valid, privacy: .public) branch=\(branch, privacy: .public) \
            providers=\(providerCount, privacy: .public) \
            providerTypes=\(providerTypes.map(typeList) ?? "-", privacy: .public)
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

/// The gate of each drop half. Main actor only, like every drag callback.
@MainActor
enum EnsembleDropLogState {
    static var swiftUI = EnsembleDropLogGate()
    static var appKit = EnsembleDropLogGate()

    /// The change count of the system drag pasteboard: it changes with each
    /// new drag. Reading it never builds an item provider.
    static var dragPasteboardChangeCount: Int { NSPasteboard(name: .drag).changeCount }

    /// The type identifiers on the system drag pasteboard. Reading types
    /// never builds an item provider or receives a file promise.
    static func dragPasteboardTypes() -> [String] {
        (NSPasteboard(name: .drag).types ?? []).map(\.rawValue)
    }
}
