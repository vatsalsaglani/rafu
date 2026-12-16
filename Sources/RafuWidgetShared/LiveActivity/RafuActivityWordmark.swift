import Foundation

/// The user's choice for the name beside the mascot in the island:
/// no name (the default), "Rafu" in one script, or a custom text of at most
/// two characters. The raw value is the stored value of
/// `RafuActivityWordmark.styleKey`.
///
/// Every preset is at most `RafuActivityWordmark.maxCharacters` grapheme
/// clusters. There is no Latin preset ("Rafu" is four letters and does not
/// fit the compact view); a user who wants Latin letters types them in
/// Custom, for example "Rf".
public enum RafuActivityNameStyle: String, CaseIterable, Hashable, Sendable, Identifiable {
    case off
    case gujarati
    case hindi
    case bengali
    case gurmukhi
    case telugu
    case kannada
    case malayalam
    case odia
    case sinhala
    case japanese
    case korean
    case custom

    public var id: String { rawValue }

    /// The style of a stored value. An absent or unknown value is `off`.
    public init(storedValue: String?) {
        self = storedValue.flatMap(Self.init(rawValue:)) ?? .off
    }

    /// The script's name for a preset, `nil` for `off` and `custom`.
    public var scriptName: String? {
        switch self {
        case .off, .custom: nil
        case .gujarati: "Gujarati"
        case .hindi: "Hindi"
        case .bengali: "Bengali"
        case .gurmukhi: "Gurmukhi"
        case .telugu: "Telugu"
        case .kannada: "Kannada"
        case .malayalam: "Malayalam"
        case .odia: "Odia"
        case .sinhala: "Sinhala"
        case .japanese: "Japanese"
        case .korean: "Korean"
        }
    }

    /// The name a preset shows, `nil` for `off` and `custom`.
    public var presetText: String? {
        switch self {
        case .off, .custom: nil
        case .gujarati: "રફૂ"
        case .hindi: "रफ़ू"
        case .bengali: "রফু"
        case .gurmukhi: "ਰਫ਼ੂ"
        case .telugu: "రఫూ"
        case .kannada: "ರಫೂ"
        case .malayalam: "റഫൂ"
        case .odia: "ରଫୁ"
        case .sinhala: "රෆු"
        case .japanese: "ラフ"
        case .korean: "라푸"
        }
    }

    /// The picker label: "Off", "Gujarati (રફૂ)", "Custom".
    public var title: String {
        switch self {
        case .off: "Off"
        case .custom: "Custom"
        default: "\(scriptName ?? "") (\(presetText ?? ""))"
        }
    }
}

/// The rules for the name beside the mascot. The app stores and sends only
/// `sanitized` text; the extension applies the same rule again before it
/// draws.
public enum RafuActivityWordmark {
    /// `off` (default), a preset id, or `custom`.
    public static let styleKey = "liveActivity.name.style"
    /// The sanitized custom text.
    public static let customKey = "liveActivity.name.custom"

    /// At most two grapheme clusters (`Character`s).
    public static let maxCharacters = 2
    /// At most this many Unicode scalars: one cluster can hold many
    /// combining marks.
    public static let maxScalars = 16

    /// `text` with newlines and control and format characters (categories
    /// Cc and Cf) removed, whitespace trimmed, and cut to at most
    /// `maxCharacters` characters and `maxScalars` scalars (a longer second
    /// character goes; a longer single cluster keeps its first scalars). `nil` when
    /// nothing is left: no name.
    ///
    /// Do not call this while an input method composes text: it can cut a
    /// cluster that is not complete yet. Call it when the edit ends.
    public static func sanitized(_ text: String) -> String? {
        var clean = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) { continue }
            switch scalar.properties.generalCategory {
            case .control, .format: continue
            default: clean.append(scalar)
            }
        }
        var result = String(
            String(clean).trimmingCharacters(in: .whitespaces).prefix(maxCharacters))
        while result.count > 1, result.unicodeScalars.count > maxScalars {
            result.removeLast()
        }
        if result.unicodeScalars.count > maxScalars {
            // One cluster with too many combining marks: keep its first
            // scalars.
            var scalars = String.UnicodeScalarView()
            scalars.append(contentsOf: result.unicodeScalars.prefix(maxScalars))
            result = String(scalars)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }

    /// The name to send for a style and the stored custom text, or `nil` for
    /// no name.
    public static func resolve(style: RafuActivityNameStyle, custom: String?) -> String? {
        switch style {
        case .off: nil
        case .custom: sanitized(custom ?? "")
        default: style.presetText.flatMap(sanitized)
        }
    }
}
