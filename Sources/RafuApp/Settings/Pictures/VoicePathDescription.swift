import Foundation
import RafuCore

/// What goes from this Mac to OpenAI while the user talks with Rafu. The
/// answers come from the policies that voice uses.
nonisolated struct VoicePathDescription: Hashable, Sendable {
    struct Settings: Hashable, Sendable {
        var hasKey = true
        var speaksUpdates = true
        var sharesTerminals = true
        var readsMeetings = false
        var keepsOrb = false
    }

    /// The kinds of data, in the order of the picture.
    enum Kind: CaseIterable, Sendable {
        case voice, ensemble, reply, terminals, meetings
    }

    struct Line: Hashable, Sendable, Identifiable {
        let kind: Kind
        let goes: Bool
        let text: String

        var id: Kind { kind }
    }

    let hasKey: Bool
    let lines: [Line]
    let orb: String
    let showsOrbAlways: Bool

    init(_ settings: Settings) {
        hasKey = settings.hasKey
        lines = Kind.allCases.map { kind in
            let goes = Self.goes(kind, settings)
            return Line(kind: kind, goes: goes, text: Self.text(kind, goes: goes))
        }
        showsOrbAlways = VoiceCompanionVisibility.isShown(
            isIdle: true, keepsCompanion: settings.keepsOrb, showsTimeline: false)
        orb = showsOrbAlways ? "Orb: always" : "Orb: while voice is on"
    }

    static let key = "The key stays in the Keychain. Rafu uses it only to sign in to OpenAI."
    static let open =
        "Only while a voice session is open. Rafu removes secrets from replies and terminal lines. A check for new models sends only the key."
    static let noKey = "Voice does not start without an OpenAI key. Nothing leaves this Mac now."

    var fact: String { hasKey ? Self.open : Self.noKey }

    /// The words of the drawing.
    var result: String {
        let goes = lines.filter(\.goes).map(\.text).joined(separator: ". ")
        let stays = lines.filter { !$0.goes }.map(\.text)
        return
            ([hasKey ? "To OpenAI: \(goes)" : "With a key, to OpenAI: \(goes)"] + stays
            + [Self.key.replacing(/\.$/, with: ""), orb]).joined(separator: ". ") + "."
    }

    /// The Agent control modes in which voice may read terminal lines.
    static func terminalModes(_ sharesTerminals: Bool) -> [CanvasAgentControlMode] {
        CanvasAgentControlMode.allCases.filter {
            VoicePolicy.sharesTerminalTail(mode: $0, setting: sharesTerminals)
        }
    }

    private static func goes(_ kind: Kind, _ settings: Settings) -> Bool {
        switch kind {
        case .voice, .ensemble: true
        case .reply: settings.speaksUpdates
        case .terminals: !terminalModes(settings.sharesTerminals).isEmpty
        case .meetings: settings.readsMeetings
        }
    }

    private static func text(_ kind: Kind, goes: Bool) -> String {
        switch kind {
        case .voice: "Your voice, only while you hold ⌃⌥Space or Rafu listens"
        case .ensemble: "The Ensemble that you talk about: names, links and notes"
        case .reply:
            goes
                ? "The name of an agent and the first sentence of its reply, to say it"
                : "Replies of agents are not sent"
        case .terminals:
            goes
                ? "Up to 40 lines of each terminal, in an Ensemble set to "
                    + terminalModes(true).map(\.title).formatted(.list(type: .or))
                : "Terminal output is not sent"
        case .meetings:
            goes
                ? "Meeting titles and text, when you ask about a meeting"
                : "Meetings are not sent"
        }
    }

    /// Each result that the picture can show, for a steady height and the tests.
    static let allSettings: [Settings] = {
        let both = [true, false]
        return both.flatMap { key in
            both.flatMap { speaks in
                both.flatMap { shares in
                    both.flatMap { reads in
                        both.map {
                            Settings(
                                hasKey: key, speaksUpdates: speaks, sharesTerminals: shares,
                                readsMeetings: reads, keepsOrb: $0)
                        }
                    }
                }
            }
        }
    }()
}

/// The use of this month against the limit. The meter of voice decides.
nonisolated struct VoiceCostDescription: Hashable, Sendable {
    let cost: Double
    let minutes: Int
    let limit: Int
    let allowsNewSession: Bool

    init(meter: VoiceCostMeter, month: String, limit: Int) {
        cost = meter.monthlyCost(month: month)
        minutes = Int((meter.monthlySeconds(month: month) / 60).rounded())
        self.limit = limit
        allowsNewSession = meter.allowsNewSession(cap: Double(limit), month: month)
    }

    static let below = "At the limit, Rafu starts no new session. A session that runs continues."
    static let reached = "The limit is reached: Rafu starts no new voice session this month."

    /// The filled part of the bar.
    var share: Double { min(1, max(0, cost / Double(limit))) }
    var costText: String { String(format: "$%.2f", cost) }
    /// "$1.85 (37 min)"
    var line: String { "\(costText) (\(minutes) min)" }
    var used: String { "used (\(minutes) min)" }
    var limitMinutes: Int { Self.minutes(limit) }
    var fact: String { allowsNewSession ? Self.below : Self.reached }
    var result: String {
        "\(costText) \(used). Limit $\(limit), about \(limitMinutes) minutes. \(fact)"
    }

    static func minutes(_ limit: Int) -> Int {
        Int((Double(limit) / VoiceCostMeter.dollarsPerMinute).rounded())
    }
}
