import Foundation

/// The model that hears the user and speaks. OpenAI gives the list, so this is
/// a value with a checked ID and not a closed list. The endpoint and the shape
/// of `session.start` are the same for each model that Rafu knows, as OpenAI
/// reports.
public nonisolated struct VoiceLiveModel: RawRepresentable, Codable, Hashable, Identifiable,
    Sendable
{
    public static let maximumIDLength = 60

    /// The exact ID that goes to OpenAI, for example "gpt-live-1.2".
    public let rawValue: String

    /// `nil` when the text is not the ID of a live model. "gpt-live-transcribe"
    /// has no version and cannot start a session.
    public init?(rawValue: String) {
        guard rawValue.utf8.count <= Self.maximumIDLength, Self.parts(rawValue) != nil else {
            return nil
        }
        self.rawValue = rawValue
    }

    private init(known: String) { rawValue = known }

    public static let live12 = VoiceLiveModel(known: "gpt-live-1.2")
    public static let live11 = VoiceLiveModel(known: "gpt-live-1.1")
    public static let live1 = VoiceLiveModel(known: "gpt-live-1")

    /// The models that Rafu has words and a price for, newest first.
    public static let known = [live12, live11, live1]

    /// The only model tried with a real session. Change this line to `live12`
    /// after the check with a real session in voice-control.md. A new list from
    /// OpenAI never changes it.
    public static let `default` = live1

    /// `wss://api.openai.com/v1/live/sessions`, no query (Phase 0).
    public static let endpoint = "wss://api.openai.com/v1/live/sessions"

    public var id: String { rawValue }
    public var isKnown: Bool { Self.known.contains(self) }

    /// "gpt-live-1.3-mini" gives "GPT-Live 1.3 mini".
    public var title: String {
        guard let parts = Self.parts(rawValue) else { return rawValue }
        let words = Self.words(parts.suffix)
        return "GPT-Live \(parts.version)" + (words.isEmpty ? "" : " \(words)")
    }

    /// Newest version first, and in one version the plain name first.
    public static func newestFirst(_ models: some Sequence<VoiceLiveModel>) -> [VoiceLiveModel] {
        func key(_ model: VoiceLiveModel) -> (Int, Int, String) {
            guard let parts = parts(model.rawValue) else { return (0, 0, model.rawValue) }
            let numbers = parts.version.split(separator: ".").map { Int($0) ?? .max }
            return (numbers.first ?? 0, numbers.count > 1 ? numbers[1] : 0, parts.suffix)
        }
        return Set(models).sorted { first, second in
            let (a, b) = (key(first), key(second))
            if a.0 != b.0 { return a.0 > b.0 }
            if a.1 != b.1 { return a.1 > b.1 }
            return a.2 == b.2 ? first.rawValue < second.rawValue : a.2 < b.2
        }
    }

    private static func parts(_ id: String) -> (version: String, suffix: String)? {
        guard let match = id.wholeMatch(of: /gpt-live-([0-9]+(?:\.[0-9]+)?)(-[a-z0-9.\-]+)?/)
        else { return nil }
        return (String(match.1), match.2.map(String.init) ?? "")
    }

    /// "-mini-2027-01-05" gives "mini 2027-01-05": a date keeps its hyphens.
    private static func words(_ suffix: String) -> String {
        let characters = Array(suffix)
        let words = characters.indices.map { index -> Character in
            guard characters[index] == "-" else { return characters[index] }
            let isInDate =
                index > 0 && index + 1 < characters.count
                && characters[index - 1].isNumber && characters[index + 1].isNumber
            return isInDate ? "-" : " "
        }
        return String(words).split(separator: " ").joined(separator: " ")
    }
}

/// The answer of `GET /v1/models`, reduced to the live models.
public nonisolated enum VoiceLiveModelAnswer {
    /// More than this is not a list for a menu.
    public static let maximumModels = 30

    private struct Body: Decodable {
        let data: [Entry]
    }
    /// Only the ID. An entry with no ID does not stop the others.
    private struct Entry: Decodable {
        let id: String?
        private enum CodingKeys: String, CodingKey { case id }
        init(from decoder: any Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            id = try? container?.decodeIfPresent(String.self, forKey: .id)
        }
    }

    /// The live models of the answer, newest first. Empty when it has none.
    public static func liveModels(in body: Data) throws -> [VoiceLiveModel] {
        let entries = try JSONDecoder().decode(Body.self, from: body).data
        let models = entries.compactMap { $0.id.flatMap(VoiceLiveModel.init(rawValue:)) }
        return Array(VoiceLiveModel.newestFirst(models).prefix(maximumModels))
    }
}
