import Foundation
import Testing

@testable import RafuCore

/// Grok Build's OSC 7501 reports (`osc-7501-log.txt` of the Grok Build
/// spike, `grok` 2.0.13) and the screen rule on its captures.
@Suite("Grok Build terminal status")
struct GrokTerminalStatusTests {
    private func parse(_ text: String) -> AntigravityTerminalStatus? {
        AntigravityTerminalStatus.parse(Array(text.utf8))
    }

    private func b64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    @Test("Each state of the capture log parses with the Grok app")
    func states() {
        let idle = parse("state=idle:app=grok")
        #expect(idle?.state == .idle)
        #expect(idle?.app == .grok)
        let working = parse("state=working:app=grok:msg=\(b64("Thinking"))")
        #expect(working?.state == .working)
        #expect(working?.message == nil)
        let done = parse("state=done:app=grok:msg=\(b64("Turn complete in 22s."))")
        #expect(done?.state == .done)
        // A done message can hold answer text: never decoded.
        #expect(done?.message == nil)
        let question = parse("state=blocked:kind=question:app=grok:msg=\(b64("Pick a colour"))")
        #expect(question?.kind == .question)
        #expect(question?.message == "Pick a colour")
        #expect(question?.needsPerson == true)
        #expect(question?.isPermission == false)
        let permission = parse(
            "state=blocked:kind=permission:app=grok:msg=\(b64("Set capture-dir permissions to 700"))"
        )
        #expect(permission?.isPermission == true)
        #expect(permission?.message == "Set capture-dir permissions to 700")
        // Antigravity reports keep their app.
        #expect(parse("state=idle:app=antigravity")?.app == .antigravity)
    }

    @Test("Another app, no app, and an unknown state are refused")
    func refused() {
        #expect(parse("state=idle:app=other") == nil)
        #expect(parse("state=idle") == nil)
        #expect(parse("state=thinking:app=grok") == nil)
    }

    @Test("The support query and the clear report are not statuses")
    func queryAndClear() {
        #expect(AntigravityTerminalStatus.isSupportQuery(Array("?".utf8)))
        #expect(!AntigravityTerminalStatus.isSupportQuery(Array("??".utf8)))
        #expect(!AntigravityTerminalStatus.isSupportQuery(Array("state=idle:app=grok".utf8)))
        #expect(parse("?") == nil)
        #expect(
            AntigravityTerminalStatus.supportAnswer
                == [0x1B, 0x5D, 0x37, 0x35, 0x30, 0x31, 0x3B, 0x3F, 0x07])
        #expect(AntigravityTerminalStatus.isClear(Array("state=clear".utf8)))
        #expect(AntigravityTerminalStatus.isClear(Array("state=clear:app=grok".utf8)))
        #expect(!AntigravityTerminalStatus.isClear(Array("state=clear:app=other".utf8)))
        #expect(!AntigravityTerminalStatus.isClear(Array("state=idle:app=grok".utf8)))
        #expect(parse("state=clear") == nil)
    }
}

/// The idle-prompt rule on the screen captures of `grok` 2.0.13.
@Suite("Grok Build prompt screen")
struct GrokPromptScreenTests {
    @Test("The welcome screen, a turn end and a cancelled turn are the idle prompt")
    func idle() {
        #expect(GrokPromptScreen.showsIdlePrompt(GrokScreenCaptures.aWelcome))
        #expect(GrokPromptScreen.showsIdlePrompt(GrokScreenCaptures.cFinal))
        #expect(GrokPromptScreen.showsIdlePrompt(GrokScreenCaptures.eEnd))
    }

    @Test("A menu, a picker, typed text, work, a question and a dialog are not")
    func notIdle() {
        let cases: [(String, [String])] = [
            ("slash menu", GrokScreenCaptures.aSlash),
            ("after Escape", GrokScreenCaptures.aAfteresc),
            ("model picker", GrokScreenCaptures.aModelpicker),
            ("typed text", GrokScreenCaptures.cTyped),
            ("question card", GrokScreenCaptures.cQuestion),
            ("working", GrokScreenCaptures.cQAfter1),
            ("command dialog", GrokScreenCaptures.dPerm1),
            ("edit dialog", GrokScreenCaptures.dPerm2),
            ("tool dialog", GrokScreenCaptures.ePermMcp),
            ("long command dialog", GrokScreenCaptures.ePermLong),
        ]
        for (name, screen) in cases {
            #expect(!GrokPromptScreen.showsIdlePrompt(screen), "\(name)")
        }
        #expect(!GrokPromptScreen.showsIdlePrompt([]))
    }

    @Test("Each rule alone turns the idle screen into not idle")
    func eachRule() {
        let base = GrokScreenCaptures.cFinal
        guard let input = base.lastIndex(where: { $0.contains("│ ❯") }),
            let hint = base.lastIndex(where: { $0.contains("Shift+Tab:mode") })
        else {
            Issue.record("capture changed")
            return
        }
        var withCard = base
        withCard.insert("  ┃  Pick a colour", at: 2)
        #expect(!GrokPromptScreen.showsIdlePrompt(withCard))
        var typed = base
        typed[input] = "  │ ❯ hello                                                    │"
        #expect(!GrokPromptScreen.showsIdlePrompt(typed))
        var busy = base
        busy[hint] = "  Shift+Tab:mode  │  Ctrl+c:cancel  │  Ctrl+x:shortcuts"
        #expect(!GrokPromptScreen.showsIdlePrompt(busy))
        var focus = base
        focus[hint] = "  Shift+Tab:mode  │  Tab:next  │  Ctrl+x:shortcuts"
        #expect(!GrokPromptScreen.showsIdlePrompt(focus))
        var extra = base
        extra.append("  something else")
        #expect(!GrokPromptScreen.showsIdlePrompt(extra))
        var noFrame = base
        noFrame.remove(at: input + 1)
        #expect(!GrokPromptScreen.showsIdlePrompt(noFrame))
    }
}
