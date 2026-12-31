import Foundation
import RafuCore

/// What goes from this Mac to OpenAI while the user talks with Rafu. The
/// answers come from the policies that voice uses.
nonisolated struct VoicePathDescription: Hashable, Sendable {
    struct Settings: Hashable, Sendable {
        var engine = VoiceEngineKind.gptLive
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

    let engine: VoiceEngineKind
    let hasKey: Bool
    let lines: [Line]
    let orb: String
    let showsOrbAlways: Bool

    init(_ settings: Settings) {
        engine = settings.engine
        hasKey = settings.hasKey
        lines = Kind.allCases.map { kind in
            let goes = Self.goes(kind, settings)
            return Line(
                kind: kind, goes: goes, text: Self.text(kind, goes: goes, engine: settings.engine))
        }
        showsOrbAlways = VoiceCompanionVisibility.isShown(
            isIdle: true, keepsCompanion: settings.keepsOrb, showsTimeline: false)
        orb = showsOrbAlways ? "Orb: always" : "Orb: while voice is on"
    }

    static let key = "The key stays in the Keychain. Rafu uses it only to sign in to OpenAI."
    static let open =
        "Only while a voice session is open. Rafu removes secrets from replies and terminal lines. A check for new models sends only the key."
    static let openLocal =
        "Only while a voice session is open. Rafu removes secrets from replies and terminal lines. The last \(VoiceTextHistory.maximumTurns) turns go with each request."
    static let noKey = "Voice does not start without an OpenAI key. Nothing leaves this Mac now."

    static let facts = [open, openLocal, noKey]

    var fact: String {
        guard hasKey else { return Self.noKey }
        return engine == .local ? Self.openLocal : Self.open
    }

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

    private static func text(_ kind: Kind, goes: Bool, engine: VoiceEngineKind) -> String {
        switch kind {
        case .voice:
            engine == .local
                ? "The words of each request. The sound stays on this Mac"
                : "Your voice, only while you hold ⌃⌥Space or Rafu listens"
        case .ensemble: "The Ensemble that you talk about: names, links and notes"
        case .reply:
            // The local engine says it on this Mac and keeps it in its history.
            !goes
                ? "Replies of agents are not sent"
                : "The name of an agent and the first sentence of its reply, "
                    + (engine == .local ? "with your next request" : "to say it")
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
        return VoiceEngineKind.allCases.flatMap { engine in
            both.flatMap { key in
                both.flatMap { speaks in
                    both.flatMap { shares in
                        both.flatMap { reads in
                            both.map {
                                Settings(
                                    engine: engine, hasKey: key, speaksUpdates: speaks,
                                    sharesTerminals: shares, readsMeetings: reads, keepsOrb: $0)
                            }
                        }
                    }
                }
            }
        }
    }()
}

/// The use of this month against the limit: the minutes of GPT-Live and the
/// text of the engine on this Mac. The meter of voice decides.
nonisolated struct VoiceCostDescription: Hashable, Sendable {
    /// The sum of both engines.
    let cost: Double
    let minutes: Int
    /// The part of `cost` for text.
    let textCost: Double
    let limit: Int
    let engine: VoiceEngineKind
    let allowsNewSession: Bool

    init(
        meter: VoiceCostMeter, month: String, limit: Int, engine: VoiceEngineKind = .gptLive
    ) {
        cost = meter.monthlyCost(month: month)
        minutes = Int((meter.monthlySeconds(month: month) / 60).rounded())
        textCost = meter.monthlyTokenDollars(month: month)
        self.limit = limit
        self.engine = engine
        allowsNewSession = meter.allowsNewSession(cap: Double(limit), month: month)
    }

    static let below = "At the limit, Rafu starts no new session. A session that runs continues."
    static let reached = "The limit is reached: Rafu starts no new voice session this month."

    /// The filled part of the bar.
    var share: Double { min(1, max(0, cost / Double(limit))) }
    var costText: String { Self.money(cost) }
    /// "37 min", "text" or "37 min + $0.25 text"
    private var parts: String {
        guard textCost > 0 else { return "\(minutes) min" }
        return minutes > 0 ? "\(minutes) min + \(Self.money(textCost)) text" : "text"
    }
    /// "$1.85 (37 min)"
    var line: String { "\(costText) (\(parts))" }
    var used: String { "used (\(parts))" }
    /// `nil` when the selected engine does not count minutes.
    var limitMinutes: Int? { engine == .gptLive ? Self.minutes(limit) : nil }
    var fact: String { allowsNewSession ? Self.below : Self.reached }
    var result: String {
        "\(costText) \(used). Limit $\(limit)"
            + (limitMinutes.map { ", about \($0) minutes" } ?? "") + ". \(fact)"
    }

    /// A small cost is not zero.
    static func money(_ dollars: Double) -> String {
        dollars > 0 && dollars < 0.01 ? "<$0.01" : String(format: "$%.2f", dollars)
    }

    static func minutes(_ limit: Int) -> Int {
        Int((Double(limit) / VoiceCostMeter.dollarsPerMinute).rounded())
    }
}
