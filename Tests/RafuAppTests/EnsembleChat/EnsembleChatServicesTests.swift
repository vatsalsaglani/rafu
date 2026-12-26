import Testing

@testable import RafuApp

@Suite("Ensemble Chat services")
@MainActor
struct EnsembleChatServicesTests {
    @Test("installOnce runs each install one time, in order, and not before the call")
    func installsOneTime() {
        var calls: [String] = []
        let services = EnsembleChatServices(installs: [
            { calls.append("feed") }, { calls.append("messaging") },
        ])
        #expect(calls.isEmpty)
        services.installOnce()
        services.installOnce()
        #expect(calls == ["feed", "messaging"])
    }
}
