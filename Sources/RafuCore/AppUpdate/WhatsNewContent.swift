import Foundation

/// The pages of the What's New window for one version, from
/// `Resources/WhatsNew/<version>/whats-new.json`. The name of the folder is the
/// version, so a new release number is only a new folder name. The full list of
/// the changes stays in `CHANGELOG.md`; this is a short, picked list.
///
/// Put the most important page first: an update over more than one version shows
/// only the first pages of an older one (`WhatsNewTour`). Use the id of an older
/// page again only when the new page replaces it. A version with no pages has a
/// line in `Resources/WhatsNew/no-pages.json`.
///
/// `script/release_checks.py check-whats-new` has the same rules.
public struct WhatsNewContent: Decodable, Equatable, Sendable {
    public static let fileName = "whats-new.json"
    /// A larger file is refused.
    public static let maximumBytes = 64 * 1_024
    /// All pictures of one version together.
    public static let maximumPictureBytes = 1_500_000

    /// What a button does. The window knows each of them.
    public enum Action: String, CaseIterable, Sendable {
        case openChat, focusMessageField, newNote, appearanceSettings, voiceSettings, rafuLook
    }

    /// A page that the app draws with its own views.
    public enum Scene: String, CaseIterable, Sendable, Decodable {
        case messageField, note, glass, effort, mascot, themes, replyViews
    }

    public enum Media: Equatable, Sendable {
        /// Pictures by name: `<theme grade>/<name>.jpg`. Two or more change
        /// places, and the first one is the last to show.
        case stills([String])
        case scene(Scene)
    }

    public struct Button: Equatable, Sendable {
        public let title: String
        public let action: Action
        /// The one strong button of a page.
        public let isMain: Bool
    }

    public struct Feature: Equatable, Sendable, Identifiable {
        public let id: String
        /// An SF Symbol, or `rafu:<name>` for a mark in `Resources/RafuGlyphs`.
        public let symbol: String
        /// The short name, for the tooltip and VoiceOver.
        public let name: String
        public let title: String
        /// A small label beside the title, such as "beta-ish*".
        public let tag: String?
        public let text: String
        public let footnote: String?
        public let media: Media
        /// What VoiceOver says about the picture.
        public let picture: String
        public let buttons: [Button]
    }

    /// The line at the bottom about the smaller changes.
    public let also: String?
    public let features: [Feature]

    public enum Failure: Error, Equatable {
        case tooLarge, noFeatures
        case badStillName(String)
        case noMedia(String)
    }

    public static func decode(_ data: Data) throws -> WhatsNewContent {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        let content = try JSONDecoder().decode(WhatsNewContent.self, from: data)
        guard !content.features.isEmpty else { throw Failure.noFeatures }
        return content
    }
}

extension WhatsNewContent.Feature: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, symbol, name, title, tag, text, footnote, stills, scene, picture, buttons
    }

    private struct RawButton: Decodable {
        let title: String
        let action: String
        let main: Bool?
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        symbol = try values.decode(String.self, forKey: .symbol)
        name = try values.decode(String.self, forKey: .name)
        title = try values.decode(String.self, forKey: .title)
        tag = try values.decodeIfPresent(String.self, forKey: .tag)
        text = try values.decode(String.self, forKey: .text)
        footnote = try values.decodeIfPresent(String.self, forKey: .footnote)
        picture = try values.decode(String.self, forKey: .picture)
        if let stills = try values.decodeIfPresent([String].self, forKey: .stills), !stills.isEmpty
        {
            // The name becomes a part of a path.
            for name in stills where !name.allSatisfy(Self.isNameCharacter) || name.isEmpty {
                throw WhatsNewContent.Failure.badStillName(name)
            }
            media = .stills(stills)
        } else if let scene = try values.decodeIfPresent(
            WhatsNewContent.Scene.self, forKey: .scene)
        {
            media = .scene(scene)
        } else {
            throw WhatsNewContent.Failure.noMedia(id)
        }
        // An action that this version does not know gives no button.
        buttons = try (values.decodeIfPresent([RawButton].self, forKey: .buttons) ?? [])
            .compactMap { raw in
                WhatsNewContent.Action(rawValue: raw.action).map {
                    WhatsNewContent.Button(
                        title: raw.title, action: $0, isMain: raw.main ?? false)
                }
            }
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character == "-" || (character.isASCII && (character.isLowercase || character.isNumber))
    }
}
