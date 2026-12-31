import Foundation

/// The use of voice per calendar month: minutes and dollars. GPT-Live bills
/// $0.05 a minute, per second, for the whole open session (idle included). The
/// server reports cumulative `usage.seconds`, so the meter keeps the largest
/// value per session. The local engine pays for the tokens of each request, so
/// the meter adds those dollars. The monthly limit is for the sum.
public nonisolated struct VoiceCostMeter: Codable, Equatable, Sendable {
    public static let dollarsPerMinute = 0.05
    public static let defaultCapDollars = 5.0
    /// Open sessions beyond this are folded into their month's total.
    static let maximumOpenSessions = 16

    private struct Entry: Codable, Equatable {
        var month: String
        var seconds: Double
        /// Dollars for tokens. Optional, so data from an older Rafu decodes.
        var dollars: Double?
    }

    /// Month ("2026-11") → seconds of finished sessions.
    private var totals: [String: Double] = [:]
    /// Session id → the largest reported seconds so far.
    private var open: [String: Entry] = [:]
    /// Month → dollars for tokens of finished sessions. Optional, so data from
    /// an older Rafu decodes; an older Rafu ignores it.
    private var tokenDollars: [String: Double]?

    public init() {}

    public static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    public mutating func recordUsage(sessionID: String, seconds: Double, month: String) {
        guard seconds.isFinite, seconds >= 0 else { return }
        var entry = open[sessionID] ?? Entry(month: month, seconds: 0)
        entry.seconds = max(entry.seconds, seconds)
        store(entry, for: sessionID)
    }

    /// Adds the cost of one text request.
    public mutating func recordTokens(sessionID: String, dollars: Double, month: String) {
        guard dollars.isFinite, dollars > 0 else { return }
        var entry = open[sessionID] ?? Entry(month: month, seconds: 0)
        entry.dollars = (entry.dollars ?? 0) + dollars
        store(entry, for: sessionID)
    }

    private mutating func store(_ entry: Entry, for sessionID: String) {
        open[sessionID] = entry
        if open.count > Self.maximumOpenSessions {
            let oldest = open.filter { $0.key != sessionID }.keys.sorted().first
            if let oldest { finish(sessionID: oldest) }
        }
    }

    /// Moves a closed session into its month's total.
    public mutating func finish(sessionID: String) {
        guard let entry = open.removeValue(forKey: sessionID) else { return }
        totals[entry.month, default: 0] += entry.seconds
        if let dollars = entry.dollars {
            tokenDollars = (tokenDollars ?? [:]).merging(
                [entry.month: dollars], uniquingKeysWith: +)
        }
        // Keep a year of months at most.
        if totals.count > 12, let oldest = totals.keys.sorted().first {
            totals.removeValue(forKey: oldest)
            tokenDollars?.removeValue(forKey: oldest)
        }
    }

    public func monthlySeconds(month: String) -> Double {
        (totals[month] ?? 0)
            + open.values.filter { $0.month == month }.reduce(0) { $0 + $1.seconds }
    }

    /// Dollars for the tokens of the local engine.
    public func monthlyTokenDollars(month: String) -> Double {
        (tokenDollars?[month] ?? 0)
            + open.values.filter { $0.month == month }.reduce(0) { $0 + ($1.dollars ?? 0) }
    }

    /// Minutes of GPT-Live and tokens of the local engine together.
    public func monthlyCost(month: String) -> Double {
        monthlySeconds(month: month) / 60 * Self.dollarsPerMinute
            + monthlyTokenDollars(month: month)
    }

    /// The soft cap blocks a new session, never a running one.
    public func allowsNewSession(cap: Double, month: String) -> Bool {
        monthlyCost(month: month) < cap
    }
}
