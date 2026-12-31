import Testing

@testable import RafuApp

@Suite("Ensemble Chat: what one row of the sound list shows")
struct ChatMediaRowStateTests {
    @Test("The path alone wins, before a read, a failure or a block")
    func refusalWins() {
        let state = ChatMediaRowState.state(
            refusal: .gone, info: .failure(.notPlayable), hasFailed: true, block: .voiceSession)
        #expect(state == .refusal(.gone))
    }

    @Test("A failure while it played wins over the cache and over a block")
    func failedWhilePlayingWins() {
        let state = ChatMediaRowState.state(
            refusal: nil, info: .success(ChatMediaInfo(length: 4, pixelSize: nil, hasSound: true)),
            hasFailed: true, block: .meeting)
        #expect(state == .notPlayable)
    }

    @Test("A read that found the path, but could not play it, shows as not playable")
    func readFailureIsNotPlayable() {
        let state = ChatMediaRowState.state(
            refusal: nil, info: .failure(.notPlayable), hasFailed: false, block: nil)
        #expect(state == .notPlayable)
    }

    @Test("A read that found a refusal, such as a damaged file, keeps that refusal")
    func readRefusalKeeps() {
        let state = ChatMediaRowState.state(
            refusal: nil, info: .failure(.refusal(.unreadable)), hasFailed: false, block: nil)
        #expect(state == .refusal(.unreadable))
    }

    @Test("Rafu Voice or a meeting blocks an otherwise playable row")
    func blockApplies() {
        let state = ChatMediaRowState.state(
            refusal: nil, info: .success(ChatMediaInfo(length: 4, pixelSize: nil, hasSound: true)),
            hasFailed: false, block: .voiceSession)
        #expect(state == .blocked(.voiceSession))
    }

    @Test("With no refusal, no failure and no block, the row plays")
    func ok() {
        let state = ChatMediaRowState.state(refusal: nil, info: nil, hasFailed: false, block: nil)
        #expect(state == .ok)
    }
}
