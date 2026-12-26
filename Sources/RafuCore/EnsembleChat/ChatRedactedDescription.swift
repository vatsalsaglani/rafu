import Foundation

/// A chat value that holds message text, or a path or name from a message.
/// Printing, interpolating, dumping or reflecting it shows `redactedSummary`
/// only, so a log line or a test failure cannot carry the text.
public protocol ChatRedactedDescription: CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    /// The kind of value and its counts. Never text, names or paths.
    var redactedSummary: String { get }
}

extension ChatRedactedDescription {
    public var description: String { redactedSummary }
    public var debugDescription: String { redactedSummary }
    public var customMirror: Mirror { Mirror(self, children: EmptyCollection<Mirror.Child>()) }
}
