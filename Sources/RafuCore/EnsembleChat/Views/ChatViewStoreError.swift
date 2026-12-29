import Foundation

/// No case has a path, a title or a word of a spec, so an error is safe in a
/// log and in the answer to an agent.
public enum ChatViewStoreError: Error, Equatable, Sendable {
    /// The one answer for each failure to find a view: no copy, another
    /// terminal, another conversation, or a copy that is not safe to read.
    case notFound
    case closed
    case tooManyChanges(limit: Int)
    case badTitle
    case badSpec
    /// A folder is a link, is not a folder, or belongs to another user.
    case unsafeFolder
    case cannotWrite
    case cannotRemove

    public var message: String {
        switch self {
        case .notFound: "Rafu has no view with this name for this conversation."
        case .closed: "This view is closed. Make a new view."
        case .tooManyChanges(let limit): "This view had \(limit) changes. Make a new view."
        case .badTitle:
            "The title must be one line of at most \(ChatViewLimits.titleBytes) bytes with no @name."
        case .badSpec: "The spec is not permitted in a reply."
        case .unsafeFolder, .cannotWrite: "Rafu could not save the view."
        case .cannotRemove: "Rafu could not delete all saved views."
        }
    }
}
