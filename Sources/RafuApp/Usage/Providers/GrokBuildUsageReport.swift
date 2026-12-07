import Foundation

/// Why the hidden `grok usage --json` run gave no usage. Only the case name
/// is logged; never the output text.
nonisolated enum GrokBuildCLIUsageError: Error, Sendable, Equatable {
    /// No `grok` in the curated search path.
    case notFound
    /// The user has not pressed Connect in this version of the card.
    case notConnected
    /// The run did not end inside the time limit.
    case timeout
    /// The run ended with this exit code (not 0).
    case failed(Int32)
    /// The output was not a complete, valid usage report.
    case badOutput
    /// The private run folder is not a real, private, empty folder.
    case unsafeFolder

    /// The word that the single log line of a run uses.
    var logState: String {
        switch self {
        case .notFound: "not-found"
        case .notConnected: "not-connected"
        case .timeout: "timeout"
        case .failed: "failed"
        case .badOutput: "bad-output"
        case .unsafeFolder: "unsafe-folder"
        }
    }
}

/// What a valid `grok usage --json` report gives the card.
nonisolated struct GrokBuildUsageReading: Sendable, Equatable {
    let windows: [UsageWindow]
    let costLine: String?
}

/// The strict parser of the `grok usage --json` output (grok 2.0.13, read
/// live on 2026-12-07):
///
///     {"status":"ok","plan":"Premium","period":"weekly","usedPercent":2.34,
///      "resetsAt":"2026-12-13T21:17:12Z",
///      "payAsYouGo":{"mode":"limited","usedCents":0,"limitCents":500},
///      "partialFailure":null}
///
/// The output form is not a vendor contract, so the parser refuses the whole
/// report when a field Rafu needs is in doubt: a wrong number is worse than
/// no number. It reads only the keys above. The real output holds no name or
/// email; if a later version adds them, they are never decoded.
nonisolated enum GrokBuildUsageReport {
    static let maximumBytes = 4 * 1_024
    static let maximumPlanLength = 32

    /// One window, from `period`. `weekly` carries its length, so the Agents
    /// pane ring and the pace rules read it as the 7-day window.
    private static let periods: [String: (label: String, minutes: Int?)] = [
        "weekly": ("weekly", 10_080),
        "monthly": ("monthly", nil),
        "daily": ("daily", 1_440),
    ]

    private struct Payload: Decodable {
        let status: String
        let plan: String?
        let period: String?
        let usedPercent: Double
        let resetsAt: String?
        let payAsYouGo: PayAsYouGo?

        /// A pay-as-you-go block that is not two whole, non-negative cent
        /// counts decodes to `nil`: the report stays good, with no cost line.
        struct PayAsYouGo: Decodable {
            let usedCents: Int
            let limitCents: Int
        }

        enum CodingKeys: String, CodingKey {
            case status, plan, period, usedPercent, resetsAt, payAsYouGo
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            status = try container.decode(String.self, forKey: .status)
            plan = try container.decodeIfPresent(String.self, forKey: .plan)
            period = try container.decodeIfPresent(String.self, forKey: .period)
            usedPercent = try container.decode(Double.self, forKey: .usedPercent)
            resetsAt = try container.decodeIfPresent(String.self, forKey: .resetsAt)
            payAsYouGo = try? container.decodeIfPresent(PayAsYouGo.self, forKey: .payAsYouGo)
        }
    }

    static func reading(from data: Data) throws(GrokBuildCLIUsageError) -> GrokBuildUsageReading {
        guard !data.isEmpty, data.count <= maximumBytes,
            let payload = try? JSONDecoder().decode(Payload.self, from: data),
            payload.status == "ok",
            payload.usedPercent.isFinite, (0...100).contains(payload.usedPercent)
        else { throw .badOutput }

        var resetsAt: Date?
        if let text = payload.resetsAt {
            guard text.utf8.count <= 64, let date = UsageDateParsing.parseISO8601Fractional(text)
            else { throw .badOutput }
            resetsAt = date
        }
        let period = payload.period.flatMap { periods[$0] }
        let window = UsageWindow(
            label: period?.label ?? "usage",
            percent: payload.usedPercent,
            tokens: nil,
            resetsAt: resetsAt,
            windowMinutes: period?.minutes)
        return GrokBuildUsageReading(
            windows: [window],
            costLine: costLine(plan: cleanedPlan(payload.plan), payAsYouGo: payload.payAsYouGo))
    }

    /// The plan name, or `nil` when it is empty, longer than 32 characters or
    /// holds a control character. Never part of a failure.
    static func cleanedPlan(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
            value.count <= maximumPlanLength,
            !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return value
    }

    /// "Premium · pay-as-you-go $0.00 of $5.00". The card has no plan field,
    /// so the plan label and the cost share the one line.
    private static func costLine(plan: String?, payAsYouGo: Payload.PayAsYouGo?) -> String? {
        var parts: [String] = []
        if let plan { parts.append(plan) }
        if let payAsYouGo, payAsYouGo.usedCents >= 0, payAsYouGo.limitCents >= 0 {
            parts.append(
                "pay-as-you-go \(dollars(payAsYouGo.usedCents)) of \(dollars(payAsYouGo.limitCents))"
            )
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func dollars(_ cents: Int) -> String {
        String(format: "$%d.%02d", cents / 100, cents % 100)
    }
}
