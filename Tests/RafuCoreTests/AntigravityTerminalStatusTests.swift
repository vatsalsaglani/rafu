import Foundation
import RafuCore
import Testing

private func osc(_ text: String) -> AntigravityTerminalStatus? {
    AntigravityTerminalStatus.parse(Array(text.utf8))
}

private func base64(_ text: String) -> String {
    Data(text.utf8).base64EncodedString()
}

@Suite("Antigravity terminal status (OSC 7501)")
struct AntigravityTerminalStatusTests {
    @Test("The recorded forms parse")
    func recordedForms() throws {
        #expect(osc("state=working:app=antigravity") == AntigravityTerminalStatus(state: .working))
        #expect(osc("state=idle:app=antigravity") == AntigravityTerminalStatus(state: .idle))
        let permission = try #require(
            osc(
                "state=blocked:kind=permission:app=antigravity:msg=\(base64("Approve Bash: date > b.txt"))"
            ))
        #expect(permission.isPermission)
        #expect(permission.needsPerson)
        #expect(permission.message == "Approve Bash: date > b.txt")
        #expect(permission.messageIsExact)
        let auth = try #require(
            osc("state=blocked:kind=auth:app=antigravity:msg=\(base64("Sign in required"))"))
        #expect(auth.kind == .auth)
        #expect(!auth.needsPerson)
        #expect(auth.message == nil)
    }

    @Test("A done message (the final answer) is never decoded")
    func doneNotDecoded() throws {
        let done = try #require(
            osc("state=done:app=antigravity:msg=\(base64("THE FINAL ANSWER"))"))
        #expect(done.state == .done)
        #expect(done.message == nil)
        #expect(done.kind == nil)
    }

    @Test("Another app, no app, or an unknown state is ignored")
    func ignored() {
        #expect(osc("state=working") == nil)
        #expect(osc("state=working:app=other") == nil)
        #expect(osc("state=thinking:app=antigravity") == nil)
        #expect(osc("app=antigravity") == nil)
        #expect(osc("") == nil)
    }

    @Test("Another blocked kind needs the person; no kind reads as other")
    func otherKind() throws {
        let question = try #require(
            osc("state=blocked:kind=choice:app=antigravity:msg=\(base64("Pick one"))"))
        #expect(question.kind == .other("choice"))
        #expect(question.needsPerson)
        #expect(question.message == "Pick one")
        let bare = try #require(osc("state=blocked:app=antigravity"))
        #expect(bare.kind == .other(nil))
        #expect(bare.message == nil)
    }

    @Test("A message over the bound, bad base64, and control characters")
    func messageBounds() throws {
        let long = String(
            repeating: "A", count: AntigravityTerminalStatus.maximumEncodedMessageLength + 4)
        let tooLong = try #require(osc("state=blocked:kind=permission:app=antigravity:msg=\(long)"))
        #expect(tooLong.message == nil)
        #expect(!tooLong.messageIsExact)
        let bad = try #require(osc("state=blocked:kind=permission:app=antigravity:msg=%%%"))
        #expect(bad.message == nil)
        #expect(!bad.messageIsExact)
        let control = try #require(
            osc(
                "state=blocked:kind=permission:app=antigravity:msg=\(base64("Approve\u{1B}[31m Bash"))"
            ))
        #expect(control.message?.contains("\u{1B}") == false)
        #expect(!control.messageIsExact)
        // A decoded message longer than the notice bound is cut.
        let wide = String(repeating: "x", count: CanvasAgentRequest.Limits.noticeBytes + 50)
        let cut = try #require(
            osc("state=blocked:kind=permission:app=antigravity:msg=\(base64(wide))"))
        #expect((cut.message?.utf8.count ?? 0) <= CanvasAgentRequest.Limits.noticeBytes)
        #expect(!cut.messageIsExact)
    }

    @Test("Only the first 64 KiB of a payload is read")
    func payloadBound() {
        let padding = String(repeating: "z", count: AntigravityTerminalStatus.maximumPayloadBytes)
        #expect(osc("x=\(padding):state=working:app=antigravity") == nil)
    }
}
