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
    @Test(
        "A recap bar above the input frame is history; a card bar under it or with no frame refuses"
    )
    func recapBar() {
        #expect(GrokPromptScreen.classify(GrokRecapScreenFixtures.recap100) == .scrollbackFocus)
        #expect(GrokPromptScreen.classify(GrokRecapScreenFixtures.recapPrompt100) == .idle)
        // A bar row under the input frame.
        var under = GrokRecapScreenFixtures.recapPrompt100
        under.append("  ┃  1 (○) Red")
        #expect(GrokPromptScreen.classify(under) == .other)
        #expect(GrokPromptScreen.shapeReport(under) == "bar")
        // A card with no input frame (the question card replaces it).
        let card = [
            "  ┃", "  ┃  Pick a colour", "  ┃  1 (○) Red", "  ┃", "",
            "  Tab:next answer  │  Esc:scrollback",
        ]
        #expect(GrokPromptScreen.classify(card) == .other)
        #expect(GrokPromptScreen.shapeReport(card) == "bar")
    }

    @Test("The shape report names the verdict in fixed words, never screen text")
    func shapeReport() {
        #expect(GrokPromptScreen.shapeReport(GrokIdleScreenCaptures.autoTurn100) == "idle")
        #expect(GrokPromptScreen.shapeReport(GrokRecapScreenFixtures.recap100) == "scrollback")
        #expect(GrokPromptScreen.shapeReport([]) == "no-frame rows=0")
        var typed = GrokIdleScreenCaptures.autoTurn100
        let input = typed.lastIndex { $0.contains("❯") }!
        typed[input] = typed[input].replacingOccurrences(of: "❯ ", with: "❯ QZ")
        #expect(GrokPromptScreen.shapeReport(typed).hasPrefix("input-text"))
        #expect(!GrokPromptScreen.shapeReport(typed).contains("QZ"))
    }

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
        // A real card replaces the input frame; a bar above the frame is
        // scrollback history (the recap), so the card row goes under it.
        withCard.append("  ┃  Pick a colour")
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
        var spinner = base
        spinner[input - 3] = "   ⠴ Waiting for respon…   1.0s [stop]"
        #expect(!GrokPromptScreen.showsIdlePrompt(spinner))
        var extraHint = base
        extraHint[hint] = "  Shift+Tab:mode  │  Ctrl+x:shortcuts  │  Ctrl+o:other   [unified]"
        #expect(!GrokPromptScreen.showsIdlePrompt(extraHint))
    }

    @Test("Idle screens of the second capture round read idle")
    func capturedIdle() {
        typealias C = GrokIdleScreenCaptures
        let cases: [(String, [String])] = [
            ("default mode after a turn", C.defaultTurn100),
            ("auto mode after a turn", C.autoTurn100),
            ("plan mode welcome", C.planWelcome100),
            ("plan mode idle", C.planIdle100),
            ("plan mode after a turn", C.planTurn100),
            ("shortcuts menu closed", C.shortcutsClosed100),
            ("slash menu closed", C.slashCleared100),
            ("typed text removed", C.typedCleared100),
            ("welcome at 70 columns", C.welcome70),
            ("after a turn at 70 columns", C.turn70),
            ("prompt again at 70 columns", C.promptAgain70),
            ("after a turn at 79 columns", C.turn79),
            ("after a turn at 60 columns", C.turn60),
            ("prompt again at 60 columns", C.promptAgain60),
            ("after a turn at 50 columns", C.turn50),
        ]
        for (name, screen) in cases {
            #expect(GrokPromptScreen.showsIdlePrompt(screen), "\(name)")
        }
    }

    @Test("Other screens of the second capture round do not read idle")
    func capturedNotIdle() {
        typealias C = GrokIdleScreenCaptures
        let cases: [(String, [String])] = [
            ("Escape on the welcome screen", C.welcomeEscape100),
            ("shortcuts menu", C.shortcuts100),
            ("scrollback focus", C.scrollback100),
            ("slash menu", C.slash100),
            ("typed text", C.typed100),
            ("todo pane", C.todoPane100),
            ("todo pane closed, scrollback focus", C.todoClosed100),
            ("dashboard", C.dashboard100),
            ("folder trust", C.trust100),
            ("folder trust at 70 columns", C.trust70),
            ("scrollback focus at 70 columns", C.scrollback70),
            ("slash menu at 70 columns", C.slash70),
            ("typed text at 70 columns", C.typed70),
            ("working at 70 columns", C.working70),
            ("working at 79 columns", C.working79),
            ("scrollback focus at 60 columns", C.scrollback60),
            ("slash menu at 60 columns", C.slash60),
            ("working at 60 columns", C.working60),
            ("working at 50 columns", C.working50),
            ("working at 40 columns", C.working40),
        ]
        for (name, screen) in cases {
            #expect(!GrokPromptScreen.showsIdlePrompt(screen), "\(name)")
        }
    }

    @Test("The live idle screen: hint row and bracket tag on one row")
    func liveIdleRow() {
        let frame = String(repeating: "─", count: 60)
        let screen = [
            "     ok", "", "  ╭" + frame + "╮", "  │ ❯" + String(repeating: " ", count: 57) + "│",
            "  ╰" + String(repeating: "─", count: 38) + " Auto · auto-review ─╯", "",
            "  Shift+Tab:mode  │  Ctrl+x:shortcuts            [unified]", "",
        ]
        #expect(GrokPromptScreen.showsIdlePrompt(screen))
        var noTag = screen
        noTag[6] = "  Shift+Tab:mode  │  Ctrl+x:shortcuts"
        #expect(GrokPromptScreen.showsIdlePrompt(noTag))
        var twoTags = screen
        twoTags[6] = "  Shift+Tab:mode  │  Ctrl+x:shortcuts [a] [b]"
        #expect(!GrokPromptScreen.showsIdlePrompt(twoTags))
        var version = screen
        version[6] = "  Grok Build  2.0.13 [unified]"
        #expect(GrokPromptScreen.showsIdlePrompt(version))
        version[6] = "  Grok Build  beta [unified]"
        #expect(!GrokPromptScreen.showsIdlePrompt(version))
    }

    @Test("The captured idle screen at 40 columns reads idle")
    func capturedNarrowIdle() {
        #expect(GrokPromptScreen.classify(GrokIdleScreenCaptures.idle40) == .idle)
    }

    @Test("A narrow screen drops the second hint; its busy row still ends with [stop]")
    func narrowScreen() {
        // The shape of real captures of grok 2.0.25 at 40 columns.
        func screen(above: String, width: Int = 34) -> [String] {
            let frame = String(repeating: "─", count: width)
            return [
                above,
                "  ╭" + frame + "╮",
                "  │ ❯" + String(repeating: " ", count: width - 2) + "│",
                "  ╰" + frame.dropLast(24) + " Auto · always-approve ─╯",
                "  Shift+Tab:mode             [unified]",
            ]
        }
        #expect(GrokPromptScreen.showsIdlePrompt(screen(above: "     Worked for 2m6s")))
        let busy = screen(above: "   ⠙ Screen t…   1m3s ⇣47.7k [↓][stop]")
        #expect(!GrokPromptScreen.showsIdlePrompt(busy))
        // A wide screen must still show both hints.
        #expect(!GrokPromptScreen.showsIdlePrompt(screen(above: "     ok", width: 60)))
    }

    @Test("grok 2.0.25: the welcome screen, a resumed chat and a turn end are the idle prompt")
    func idle2025() {
        typealias C = GrokScreenCaptures2025
        let cases: [(String, [String])] = [
            ("welcome with a tip", C.welcomeTip78),
            ("welcome with the Claude Code row", C.welcomeClaudeRow78),
            ("resumed chat", C.resumed78),
            ("resumed chat with the clipboard row", C.resumedClipboard78),
            ("turn end", C.turnEnd78),
        ]
        for (name, screen) in cases {
            #expect(GrokPromptScreen.classify(screen) == .idle, "\(name)")
            #expect(GrokPromptScreen.shapeReport(screen) == "idle", "\(name)")
        }
    }

    @Test("grok 2.0.25: a resume, a start with a prompt and a running turn are not idle")
    func busy2025() {
        typealias C = GrokScreenCaptures2025
        let cases: [(String, [String], String)] = [
            ("resuming", C.resuming78, "resuming"),
            ("resuming with an id", C.resumingWithID78, "resuming"),
            ("a prompt waits for the session", C.starting78, "queued"),
            ("no answer yet", C.waiting78, "stop"),
            ("a shell command runs", C.command78, "stop"),
        ]
        for (name, screen, report) in cases {
            #expect(GrokPromptScreen.classify(screen) == .other, "\(name)")
            #expect(GrokPromptScreen.shapeReport(screen) == report, "\(name)")
        }
        // The hint row alone refuses state 1, and so does the queue alone. A
        // narrow screen can lose hints.
        var noQueue = C.starting78
        noQueue.removeAll { $0.contains("▾ Queued") || $0.contains("#1") || $0.contains("⠋") }
        #expect(GrokPromptScreen.shapeReport(noQueue) == "hint-unknown parts=3")
        var idleHint = C.starting78
        idleHint[idleHint.count - 1] = "  Shift+Tab:mode  │  Ctrl+x:shortcuts   [unified]"
        #expect(GrokPromptScreen.classify(idleHint) == .other)
        // Another spinner text, and text that only looks like a sign of work.
        let spinner = C.resuming78.map { $0.replacingOccurrences(of: "Resuming", with: "Loading") }
        #expect(GrokPromptScreen.shapeReport(spinner) == "spinner")
        for text in ["     #1 is the best answer.", "     ⠿Braille", "     ◆ Resuming session"] {
            let answer = C.turnEnd78.map { $0.contains("Worked for") ? text : $0 }
            #expect(GrokPromptScreen.classify(answer) == .idle, "\(text)")
        }
    }

    @Test("The menu row of the welcome screen needs its menus and the version at the end")
    func welcomeMenuRow() {
        func isIdle(_ row: String, input: String? = nil) -> Bool {
            var screen = GrokScreenCaptures2025.welcomeTip78
            screen[screen.count - 1] = row
            if let input, let index = screen.lastIndex(where: { $0.contains("│ ❯") }) {
                screen[index] = screen[index].replacingOccurrences(of: "❯      ", with: input)
            }
            return GrokPromptScreen.showsIdlePrompt(screen)
        }
        let version = "Grok Build  2.0.25 [unified]"
        #expect(isIdle("  demo ▾  main ▾  Local ▾      \(version)"))
        #expect(isIdle("  demo ▾  \(version)"))
        #expect(isIdle("  my demo ▾  main ▾  \(version)"))
        #expect(!isIdle("  demo ▾  main ▾  Local ▾      \(version)", input: "❯ hello"))
        for row in [
            "  demo  \(version)", "  ▾  \(version)", "  demo ▾  main  \(version)",
            "  a ▾  b ▾  c ▾  d ▾  \(version)", "  demo ▾  │  main ▾  \(version)",
            "  Ctrl+c:cancel ▾  \(version)", "  [demo] ▾  \(version)", "  demo ▾  main ▾  Local ▾",
            "  demo ▾  Grok Build  beta [unified]", "  demo ▾  \(version)  Enter:send",
        ] {
            #expect(!isIdle(row), "\(row)")
        }
    }

    @Test("The idle session recap and the scrollback captures read scrollback focus")
    func scrollbackFocus() {
        typealias C = GrokIdleScreenCaptures
        let cases: [(String, [String])] = [
            ("idle session recap", GrokRecapScreenFixtures.recap100),
            ("scrollback focus", C.scrollback100),
            ("scrollback focus at 70 columns", C.scrollback70),
            ("scrollback focus at 60 columns", C.scrollback60),
            ("todo pane closed, scrollback focus", C.todoClosed100),
        ]
        for (name, screen) in cases {
            #expect(GrokPromptScreen.classify(screen) == .scrollbackFocus, "\(name)")
            #expect(GrokPromptScreen.showsScrollbackFocus(screen), "\(name)")
            #expect(!GrokPromptScreen.showsIdlePrompt(screen), "\(name)")
        }
    }

    @Test("Every capture keeps its idle verdict under the classifier")
    func classifyCaptures() {
        typealias C = GrokIdleScreenCaptures
        let idle: [[String]] = [
            GrokScreenCaptures.aWelcome, GrokScreenCaptures.cFinal, GrokScreenCaptures.eEnd,
            C.defaultTurn100, C.autoTurn100, C.planWelcome100, C.planIdle100, C.planTurn100,
            C.shortcutsClosed100, C.slashCleared100, C.typedCleared100, C.welcome70, C.turn70,
            C.promptAgain70, C.turn79, C.turn60, C.promptAgain60, C.turn50,
        ]
        for (index, screen) in idle.enumerated() {
            #expect(GrokPromptScreen.classify(screen) == .idle, "idle \(index)")
        }
        let other: [(String, [String])] = [
            ("dashboard", C.dashboard100),
            ("Escape on the welcome screen", C.welcomeEscape100),
            ("typed text", C.typed100),
            ("typed text at 70 columns", C.typed70),
            ("slash menu", C.slash100),
            ("slash menu at 70 columns", C.slash70),
            ("slash menu at 60 columns", C.slash60),
            ("working at 70 columns", C.working70),
            ("working at 79 columns", C.working79),
            ("working at 60 columns", C.working60),
            ("working at 50 columns", C.working50),
            ("working at 40 columns", C.working40),
            ("shortcuts menu", C.shortcuts100),
            ("todo pane", C.todoPane100),
            ("folder trust", C.trust100),
            ("folder trust at 70 columns", C.trust70),
            ("question card", GrokScreenCaptures.cQuestion),
            ("command dialog", GrokScreenCaptures.dPerm1),
        ]
        for (name, screen) in other {
            #expect(GrokPromptScreen.classify(screen) == .other, "\(name)")
        }
        #expect(GrokPromptScreen.classify([]) == .other)
    }

    @Test("Each change to the recap screen turns scrollback focus into other")
    func scrollbackFocusRules() {
        let base = GrokRecapScreenFixtures.recap100
        guard let input = base.lastIndex(where: { $0.contains("│ ❯") }),
            let hint = base.lastIndex(where: { $0.contains("Space:prompt") })
        else {
            Issue.record("fixture changed")
            return
        }
        var changedPart = base
        changedPart[hint] = "  Ctrl+e:expand thinking  │  Space:focus            [unified]"
        var threeParts = base
        threeParts[hint] = "  Ctrl+e:expand thinking  │  Space:prompt  │  Ctrl+l:add to chat"
        var withCard = base
        // A real card replaces the input frame; a bar above the frame is
        // scrollback history (the recap), so the card row goes under it.
        withCard.append("  ┃  Pick a colour")
        var spinner = base
        spinner[1] = "   ⠴ Waiting for respon…   1.0s [stop]"
        var otherPlaceholder = base
        otherPlaceholder[input] =
            "  │ ❯ Build anything else" + String(repeating: " ", count: 70) + "│"
        var noHint = base
        noHint.remove(at: hint)
        var extraRow = base
        extraRow.append("  something else")
        var typed = base
        typed[input] = "  │ ❯ Build anything now" + String(repeating: " ", count: 71) + "│"
        let cases: [(String, [String])] = [
            ("a changed part", changedPart),
            ("hint with three parts", threeParts),
            ("a question card", withCard),
            ("a running turn", spinner),
            ("another placeholder", otherPlaceholder),
            ("no hint row", noHint),
            ("an extra row under the frame", extraRow),
            ("typed text after the placeholder", typed),
        ]
        for (name, screen) in cases {
            #expect(GrokPromptScreen.classify(screen) == .other, "\(name)")
        }
    }
}
