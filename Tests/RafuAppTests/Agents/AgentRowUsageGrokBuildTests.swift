import Foundation
import RafuCore
import RafuWidgetShared
import Testing

@testable import RafuApp

// Synthetic snapshots only: no test here reads `~`, the network or a Keychain.

private func grokSnapshot(_ windows: [UsageWindow], account: UsageAccountID? = nil)
    -> UsageSnapshot
{
    UsageSnapshot(
        providerID: .grokBuild, windows: windows, costLine: nil, identity: nil,
        source: .localReport, accountID: account)
}

private let weekly = UsageWindow(
    label: "weekly", percent: 2.34, tokens: nil, resetsAt: nil, windowMinutes: 10_080)

@Suite("Agents pane row usage rings: Grok Build")
struct AgentRowUsageGrokBuildTests {
    @Test func grokBuildHasItsOwnAccountAndAlwaysShowsRings() {
        let account = AgentRowUsage.account(for: .grokBuild)
        #expect(account == .grokBuild)
        #expect(AgentRowUsage.agentRowShowsRings(account: account, isExpanded: false))
        #expect(AgentRowUsage.agentRowShowsRings(account: account, isExpanded: true))
    }

    @Test func oneWeeklyWindowGivesOnlyTheInsideRing() throws {
        let value = try #require(
            AgentRowUsage.value(
                account: .grokBuild, providerSnapshots: [grokSnapshot([weekly])],
                accountSnapshots: []))
        #expect(value.fiveHourUsedPercent == nil)
        #expect(value.weeklyUsedPercent == 2.34)
        #expect(value.accountName == nil)
        #expect(AgentRowUsage.spokenValue(value) == "Weekly limit 2 percent used.")
    }

    @Test func aMonthlyOrUnlabelledPeriodShowsNoRingAndNoMadeUpZero() {
        let monthly = UsageWindow(label: "monthly", percent: 40, tokens: nil, resetsAt: nil)
        let other = UsageWindow(label: "usage", percent: 40, tokens: nil, resetsAt: nil)
        for window in [monthly, other] {
            #expect(
                AgentRowUsage.value(
                    account: .grokBuild, providerSnapshots: [grokSnapshot([window])],
                    accountSnapshots: []) == nil)
        }
    }

    @Test func noSnapshotMeansNoRing() {
        #expect(
            AgentRowUsage.value(account: .grokBuild, providerSnapshots: [], accountSnapshots: [])
                == nil)
    }

    @Test func grokBuildReadsOnlyItsOwnDefaultProviderSnapshot() throws {
        let antigravity = UsageSnapshot(
            providerID: .antigravity, windows: [weekly], costLine: nil, identity: nil)
        #expect(
            AgentRowUsage.value(
                account: .grokBuild, providerSnapshots: [antigravity], accountSnapshots: [])
                == nil)
        let profile = grokSnapshot(
            [weekly], account: UsageAccountID(provider: .grokBuild, profileID: UUID()))
        #expect(
            AgentRowUsage.value(
                account: .grokBuild, providerSnapshots: [profile], accountSnapshots: []) == nil)
    }
}
