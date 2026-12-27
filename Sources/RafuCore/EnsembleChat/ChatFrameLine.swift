import Foundation

/// The one typed line of a message about a frame. The user writes
/// `In the frame “Message flow”: draw the flow`, and Rafu adds the node ID of
/// the frame at the end, because a title can be there two times.
public enum ChatFrameLine {
    /// A typed line, taken apart again.
    public struct Parts: Equatable, Sendable {
        /// The text as the user sees it, without the node ID.
        public let text: String
        public let frameID: UUID

        public init(text: String, frameID: UUID) {
            self.text = text
            self.frameID = frameID
        }
    }

    /// The most Unicode scalars of a title in the line.
    public static let titleLimit = 80
    private static let marker = " (Rafu frame_id: "

    /// `In the frame “Message flow”:`
    public static func reference(title: String) -> String { "In the frame “\(plainTitle(title))”:" }

    /// The first reference to a frame in `text`.
    public static func reference(in text: String) -> String? {
        text.firstMatch(of: /In the frame “[^“”]+”:/).map { String($0.output) }
    }

    /// `In the frame “Flow”: draw it (Rafu frame_id: 0E98…)`. The name in the
    /// brackets is the name of the argument of `diagram_build`.
    ///
    /// - Parameter text: One line with a `reference(title:)`.
    public static func make(text: String, frameID: UUID) -> String {
        text + marker + frameID.uuidString + ")"
    }

    /// Nil when the line does not have the exact form of `make`. The chat then
    /// shows the line as it is. Only the end of the line counts, and a title is
    /// never at the end, so a title that looks like the end changes nothing.
    public static func parse(_ line: String) -> Parts? {
        guard line.utf8.count <= ChatAttachmentLine.maximumBytes, line.hasSuffix(")"),
            let place = line.range(of: marker, options: [.backwards, .literal])
        else { return nil }
        let id = String(line[place.upperBound...].dropLast())
        let text = String(line[..<place.lowerBound])
        guard let frameID = UUID(uuidString: id), frameID.uuidString == id,
            reference(in: text) != nil, !text.contains(where: \.isNewline)
        else { return nil }
        return Parts(text: text, frameID: frameID)
    }

    /// The title as one short piece of plain text, for the typed line and for a
    /// question to the user. A title can hold any text, so:
    /// - control characters, line breaks and `@` become a space. Rafu and the
    ///   programs read `@` as the name of an agent or a file;
    /// - format characters go away: they can turn the order of the text. The
    ///   joiner of an emoji stays;
    /// - double quotes become single ones, so that the title cannot end early.
    public static func plainTitle(_ title: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in title.unicodeScalars {
            switch scalar {
            case "@": scalars.append(" ")
            case "\"", "“", "”", "„", "‟": scalars.append("'")
            case "\u{200D}": scalars.append(scalar)
            default:
                switch scalar.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                    scalars.append(" ")
                case .format: break
                default: scalars.append(scalar)
                }
            }
        }
        let words = String(scalars).split(separator: " ").joined(separator: " ")
        var short = ""
        var count = 0
        for character in words {
            count += character.unicodeScalars.count
            guard count <= titleLimit else {
                short += "…"
                break
            }
            short.append(character)
        }
        return short.isEmpty ? "Frame" : short
    }
}

extension ChatFrameLine.Parts: ChatRedactedDescription {
    public var redactedSummary: String { "ChatFrameLine.Parts(\(text.utf8.count) bytes)" }
}
