import Foundation
import RafuWidgetShared
import Testing

// Live Activity contract: the text rules (one line, limits, control
// characters), the request safety rules, the compact text, alerts, spoken
// labels, and the intent and art names. Pure.

private let presentationNow = Date(timeIntervalSince1970: 1_800_000_000)
private typealias Presentation = RafuActivityPresentation

private func facts(
    kind: RafuActivityState.RequestPart.Kind = .command, text: String? = "npm test",
    terminalOnly: Bool = false, accept: Bool = true, session: Bool = true, decline: Bool = true,
    agent: String = "claudeCode", title: String = "rafu · main"
) -> Presentation.RequestFacts {
    Presentation.RequestFacts(
        agentID: agent, terminalTitle: title, kind: kind, text: text, terminalOnly: terminalOnly,
        permitsAccept: accept, permitsAcceptForSession: session, permitsDecline: decline)
}

@Suite struct LiveActivityOneLineTests {
    @Test func keepsShortTextWhole() {
        let line = Presentation.oneLine("  git push origin main \n", limit: 120)
        #expect(line == .init(text: "git push origin main", isWhole: true))
    }

    @Test func exactlyAtTheLimitIsWhole() {
        let text = String(repeating: "a", count: 120)
        #expect(Presentation.oneLine(text, limit: 120) == .init(text: text, isWhole: true))
    }

    @Test func cutsLongTextWithAnEllipsis() {
        let line = Presentation.oneLine(String(repeating: "a", count: 121), limit: 120)
        #expect(!line.isWhole)
        #expect(line.text.unicodeScalars.count == 120)
        #expect(line.text == String(repeating: "a", count: 119) + "…")
    }

    @Test func keepsOnlyTheFirstLine() {
        let line = Presentation.oneLine("rm -rf build\nrm -rf ~", limit: 120)
        #expect(line == .init(text: "rm -rf build", isWhole: false))
        for separator in ["\r\n", "\r", "\u{2028}", "\u{2029}", "\u{85}"] {
            #expect(
                Presentation.oneLine("a\(separator)b", limit: 120)
                    == .init(text: "a", isWhole: false))
        }
    }

    @Test func removesControlAndFormatCharacters() {
        let bell = Presentation.oneLine("ls\u{07}\u{1B}[31m", limit: 120)
        #expect(bell == .init(text: "ls[31m", isWhole: false))
        // A direction override could make the text read as something else.
        let override = Presentation.oneLine("echo \u{202E}txt.exe", limit: 120)
        #expect(override == .init(text: "echo txt.exe", isWhole: false))
        #expect(Presentation.oneLine("a\u{0}b\u{7F}c", limit: 120).text == "abc")
    }

    @Test func turnsTabsIntoSpacesAndStaysWhole() {
        #expect(Presentation.oneLine("a\tb", limit: 120) == .init(text: "a b", isWhole: true))
    }

    @Test func countsScalarsSoCombiningMarksCannotGrowTheText() {
        let heavy = "e" + String(repeating: "\u{301}", count: 400)
        let line = Presentation.oneLine(heavy + "x", limit: 120)
        #expect(!line.isWhole)
        #expect(line.text.unicodeScalars.count <= 120)
        // A cut never splits a character: the heavy character is dropped whole.
        #expect(line.text == "…")
        let emoji = Presentation.oneLine(String(repeating: "👍🏽", count: 100), limit: 9)
        #expect(emoji.text == "👍🏽👍🏽👍🏽👍🏽…")
    }

    @Test func emptyTextIsEmpty() {
        #expect(Presentation.oneLine(" \n ", limit: 120).text.isEmpty)
    }
}

@Suite struct LiveActivityRequestRuleTests {
    @Test(arguments: [
        RafuActivityState.RequestPart.Kind.command, .fileChange, .permissions, .toolCall,
    ])
    func answerableKindsGetAllButtons(kind: RafuActivityState.RequestPart.Kind) {
        let part = Presentation.requestPart(facts(kind: kind), slot: 1, showsText: true)
        #expect(part.offersAllow)
        #expect(part.offersSession)
        #expect(part.offersDeny)
        #expect(part.summary == "npm test")
        #expect(part.slot == 1)
        let buttons = Presentation.requestButtons(for: part, showsControls: true)
        #expect(
            buttons == .init(deny: true, allowForSession: true, allow: true, openRafu: false))
        #expect(Presentation.requestNote(for: part, showsControls: true) == nil)
    }

    @Test func plansQuestionsAndNoticesOnlyOpenRafu() {
        let part = Presentation.requestPart(facts(kind: .needsYou), slot: 0, showsText: true)
        #expect(!part.offersAllow && !part.offersSession && !part.offersDeny)
        #expect(
            Presentation.requestButtons(for: part, showsControls: true)
                == .init(deny: false, allowForSession: false, allow: false, openRafu: true))
    }

    @Test func terminalOnlyRequestsOnlyOpenRafu() {
        let part = Presentation.requestPart(facts(terminalOnly: true), slot: 0, showsText: true)
        #expect(!part.offersAllow && !part.offersDeny)
        #expect(Presentation.requestButtons(for: part, showsControls: true).openRafu)
    }

    @Test func textLongerThanTheLimitGivesNoAllow() {
        let long = "curl " + String(repeating: "x", count: 130)
        let part = Presentation.requestPart(facts(text: long), slot: 0, showsText: true)
        #expect(!part.offersAllow)
        #expect(!part.offersSession)
        #expect(part.offersDeny)
        #expect(part.summary?.hasSuffix("…") == true)
        #expect(
            Presentation.requestButtons(for: part, showsControls: true)
                == .init(deny: true, allowForSession: false, allow: false, openRafu: true))
    }

    @Test func multiLineOrAlteredTextGivesNoAllow() {
        for text in ["make\nrm -rf ~", "echo \u{202E}hi", "ls\u{1B}"] {
            let part = Presentation.requestPart(facts(text: text), slot: 0, showsText: true)
            #expect(!part.offersAllow, "\(text.debugDescription) must not offer Allow")
            #expect(part.offersDeny)
        }
    }

    @Test func missingTextGivesNoAllow() {
        for text in [nil, "", "  \n"] as [String?] {
            let part = Presentation.requestPart(facts(text: text), slot: 0, showsText: true)
            #expect(!part.offersAllow)
            #expect(part.summary == nil)
        }
    }

    @Test func requestTextOffGivesNoTextAndNoAllow() {
        let part = Presentation.requestPart(facts(), slot: 0, showsText: false)
        #expect(part.summary == nil)
        #expect(!part.offersAllow)
        #expect(!part.offersSession)
        #expect(part.offersDeny)
        #expect(Presentation.requestHeadline(part) == "Claude Code asks to run a command")
    }

    @Test func allowForSessionNeedsTheRequestToOfferIt() {
        let part = Presentation.requestPart(facts(session: false), slot: 0, showsText: true)
        #expect(part.offersAllow)
        #expect(!part.offersSession)
        let noAccept = Presentation.requestPart(facts(accept: false), slot: 0, showsText: true)
        #expect(!noAccept.offersAllow && !noAccept.offersSession)
        #expect(noAccept.offersDeny)
        let noDecline = Presentation.requestPart(facts(decline: false), slot: 0, showsText: true)
        #expect(!noDecline.offersDeny)
        // A card without Deny (some Grok Build requests) never shows Allow
        // as its only button.
        #expect(
            Presentation.requestButtons(for: noDecline, showsControls: true)
                == .init(deny: false, allowForSession: true, allow: true, openRafu: true))
        let neither = Presentation.requestPart(
            facts(accept: false, decline: false), slot: 0, showsText: true)
        #expect(Presentation.requestButtons(for: neither, showsControls: true).openRafu)
    }

    @Test func noButtonWithoutControlsOrWhileSending() {
        let part = Presentation.requestPart(facts(), slot: 0, showsText: true)
        #expect(Presentation.requestButtons(for: part, showsControls: false) == .none)
        #expect(Presentation.requestNote(for: part, showsControls: false) == "Open Rafu to answer")
        let sending = Presentation.requestPart(facts(), slot: 0, showsText: true, sending: true)
        #expect(Presentation.requestButtons(for: sending, showsControls: true) == .none)
        #expect(Presentation.requestNote(for: sending, showsControls: true) == "Sending")
    }

    @Test func blockedAnswersGiveOpenRafuOnly() {
        let part = Presentation.requestPart(
            facts(), slot: 0, showsText: true, allowsAnswers: false)
        #expect(!part.offersAllow && !part.offersSession && !part.offersDeny)
        #expect(part.summary == "npm test")
        #expect(
            Presentation.requestButtons(for: part, showsControls: true)
                == .init(deny: false, allowForSession: false, allow: false, openRafu: true))
    }

    @Test func displayWidthCountsWideCharactersAsTwo() {
        #expect(Presentation.displayWidth("ls -la") == 6)
        #expect(Presentation.displayWidth("café") == 4)
        #expect(Presentation.displayWidth("e\u{301}") == 2)
        #expect(Presentation.displayWidth("“quoted” — ok") == 13)
        #expect(Presentation.displayWidth("日本") == 4)
        #expect(Presentation.displayWidth("🙂") == 2)
        #expect(Presentation.displayWidth("Ω") == 2)
    }

    @Test func wideTextOverTheLimitGivesNoAllow() {
        let ascii = Presentation.requestPart(
            facts(text: String(repeating: "a", count: 120)), slot: 0, showsText: true)
        #expect(ascii.offersAllow)
        let sixty = Presentation.requestPart(
            facts(text: String(repeating: "日", count: 60)), slot: 0, showsText: true)
        #expect(sixty.offersAllow)
        // 61 wide characters: 61 scalars (whole by the scalar limit) but 122
        // cells, more than the card draws for certain.
        let wide = Presentation.requestPart(
            facts(text: String(repeating: "日", count: 61)), slot: 0, showsText: true)
        #expect(wide.summary == String(repeating: "日", count: 61))
        #expect(!wide.offersAllow && !wide.offersSession)
        #expect(wide.offersDeny)
        let emoji = Presentation.requestPart(
            facts(text: "echo " + String(repeating: "🙂", count: 60)), slot: 0, showsText: true)
        #expect(!emoji.offersAllow)
    }

    @Test func questionSetsShowTheFirstQuestionAndOnlyAnswer() {
        let questions = Presentation.RequestFacts(
            agentID: "claudeCode", terminalTitle: "rafu · main", kind: .questions,
            text: "Next work · What should I work on next?", terminalOnly: false,
            permitsAccept: true, permitsAcceptForSession: true, permitsDecline: true,
            questionCount: 3)
        let part = Presentation.requestPart(questions, slot: 0, showsText: true)
        #expect(part.kind == .questions)
        #expect(part.summary == "Next work · What should I work on next?")
        #expect(part.questionCount == 3)
        // Allow stays impossible for questions, whatever the request permits.
        #expect(!part.offersAllow && !part.offersSession && !part.offersDeny)
        let buttons = Presentation.requestButtons(for: part, showsControls: true)
        #expect(buttons == .init(deny: false, allowForSession: false, allow: false, openRafu: true))
        #expect(Presentation.openButtonTitle(for: part) == "Answer")
        #expect(Presentation.requestTitle(for: part) == "Answer questions")
        #expect(Presentation.questionCountText(part) == "3 questions")
        #expect(Presentation.requestHeadline(part) == "Claude Code asks 3 questions")

        var one = questions
        one.questionCount = 1
        let single = Presentation.requestPart(one, slot: 0, showsText: true)
        #expect(Presentation.questionCountText(single) == "1 question")
        #expect(Presentation.requestTitle(for: single) == "Answer a question")

        // Other kinds keep "Open Rafu" and carry no count.
        let plan = Presentation.requestPart(facts(kind: .needsYou), slot: 0, showsText: true)
        #expect(Presentation.openButtonTitle(for: plan) == "Open Rafu")
        #expect(Presentation.questionCountText(plan) == nil)
        #expect(plan.questionCount == nil)
        #expect(Presentation.requestTitle(for: plan) == "Needs you")
    }

    @Test func questionTextOffKeepsOnlyTheCount() {
        let part = Presentation.requestPart(
            Presentation.RequestFacts(
                agentID: "codex", terminalTitle: "", kind: .questions,
                text: "Next work · What should I work on next?", terminalOnly: false,
                permitsAccept: false, permitsAcceptForSession: false, permitsDecline: false,
                questionCount: 2),
            slot: 0, showsText: false)
        #expect(part.summary == nil)
        #expect(part.questionCount == 2)
        #expect(Presentation.questionCountText(part) == "2 questions")
    }

    @Test func questionTextIsCutAtOneHundredTwentyCells() {
        func part(_ text: String) -> RafuActivityState.RequestPart {
            Presentation.requestPart(
                Presentation.RequestFacts(
                    agentID: "claudeCode", terminalTitle: "", kind: .questions, text: text,
                    terminalOnly: false, permitsAccept: false, permitsAcceptForSession: false,
                    permitsDecline: false, questionCount: 1),
                slot: 0, showsText: true)
        }
        let exact = String(repeating: "a", count: 120)
        #expect(part(exact).summary == exact)
        let long = part(String(repeating: "a", count: 200)).summary ?? ""
        #expect(long == String(repeating: "a", count: 119) + "…")
        // 61 wide characters are 122 cells: cut to 59 of them and "…".
        let wide = part(String(repeating: "日", count: 61)).summary ?? ""
        #expect(wide == String(repeating: "日", count: 59) + "…")
        #expect(Presentation.displayWidth(wide) <= Presentation.summaryLimit)
        #expect(part("Pick\nsecond line").summary == "Pick")
    }

    @Test func slotIsKeptInRangeAndTheTitleIsCut() {
        let part = Presentation.requestPart(
            facts(title: String(repeating: "t", count: 90) + "\nsecond"), slot: 5,
            showsText: true)
        #expect(part.slot == 2)
        #expect(part.terminalTitle.unicodeScalars.count == Presentation.titleLimit)
        #expect(!part.terminalTitle.contains("second"))
    }
}

@Suite struct LiveActivityTextTests {
    private func state(
        _ scene: RafuActivityScene.Kind, request: RafuActivityState.RequestPart? = nil,
        meeting: RafuActivityState.MeetingPart? = nil, runs: RafuActivityState.RunsPart? = nil,
        usage: RafuActivityState.UsagePart? = nil, showsControls: Bool = true
    ) -> RafuActivityState {
        RafuActivityState(
            scene: scene, usage: usage, request: request, meeting: meeting, runs: runs,
            showsControls: showsControls, writtenAt: presentationNow)
    }

    private let runs = RafuActivityState.RunsPart(rows: [
        .init(
            agentID: "claudeCode", terminalTitle: "rafu · main", phase: .working,
            since: presentationNow.addingTimeInterval(-312)),
        .init(
            agentID: "codex", terminalTitle: "rafu · tests", phase: .working,
            since: presentationNow.addingTimeInterval(-95)),
        .init(
            agentID: "grokBuild", terminalTitle: "site", phase: .waiting,
            since: presentationNow.addingTimeInterval(-3_900)),
    ])

    @Test func namesAgents() {
        #expect(Presentation.agentName(forID: "claudeCode") == "Claude Code")
        #expect(Presentation.agentName(forID: "grokBuild") == "Grok Build")
        #expect(Presentation.agentName(forID: "codex.1a2b3c4d") == "Codex")
        #expect(Presentation.agentName(forID: "mystery\nagent") == "mystery")
        #expect(Presentation.agentShortName(forID: "claudeCode") == "Claude")
        #expect(Presentation.agentShortName(forID: "antigravity") == "Antigravity")
    }

    @Test func compactText() {
        #expect(Presentation.compactText(for: state(.request)) == "Needs you")
        #expect(Presentation.compactText(for: state(.agents, runs: runs)) == "2 working")
        var quiet = runs
        for index in quiet.rows.indices { quiet.rows[index].phase = .background }
        #expect(Presentation.compactText(for: state(.agents, runs: quiet)) == "3 in background")
        #expect(Presentation.phaseWord(.background) == "In background")
        var finished = runs
        finished.finished = "codex"
        #expect(Presentation.compactText(for: state(.agents, runs: finished)) == "Codex done")
        let recording = RafuActivityState.MeetingPart(started: presentationNow, summaryReady: true)
        #expect(Presentation.compactText(for: state(.meeting, meeting: recording)) == nil)
        let ready = RafuActivityState.MeetingPart(started: nil, summaryReady: true)
        #expect(Presentation.compactText(for: state(.meeting, meeting: ready)) == "Summary ready")
        #expect(Presentation.compactText(for: state(.usage)) == nil)
        #expect(Presentation.compactText(for: state(.idle)) == nil)
    }

    @Test func usageLevelsAndPercentText() {
        #expect(Presentation.usageLevel(used: 79) == .normal)
        #expect(Presentation.usageLevel(used: 80) == .warning)
        #expect(Presentation.usageLevel(used: 94) == .warning)
        #expect(Presentation.usageLevel(used: 95) == .critical)
        #expect(Presentation.usageLevel(used: 95).hasCapMark)
        #expect(!Presentation.usageLevel(used: 94).hasCapMark)
        #expect(Presentation.percentText(used: 63, showsRemaining: false) == "63%")
        #expect(Presentation.percentText(used: 63, showsRemaining: true) == "37%")
        #expect(Presentation.percentText(used: 140, showsRemaining: true) == "0%")
    }

    @Test func compactBarsUseTheSessionWindow() {
        let usage = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: 96, weekly: 10),
            .init(id: "codex", name: "Codex", session: nil, weekly: 50),
            .init(id: "kimi", name: "Kimi", session: nil, weekly: nil),
        ])
        let bars = Presentation.compactBars(for: usage)
        #expect(bars.map(\.agentID) == ["claude", "codex"])
        #expect(bars.map(\.fraction) == [0.96, 0.5])
        #expect(bars.map(\.level) == [.critical, .normal])
    }

    @Test func compactBarsShowWeeklyOnlyAgents() {
        let usage = RafuActivityState.UsagePart(agents: [
            .init(id: "antigravity", name: "Antigravity", session: nil, weekly: 21),
            .init(id: "grok", name: "Grok", session: nil, weekly: 16),
        ])
        let bars = Presentation.compactBars(for: usage)
        #expect(bars.map(\.agentID) == ["antigravity", "grok"])
        #expect(bars.map(\.fraction) == [0.21, 0.16])
    }

    @Test func compactBarFillHeight() {
        #expect(abs(Presentation.compactBarFillHeight(fraction: 0.16, height: 16) - 4) < 0.001)
        #expect(abs(Presentation.compactBarFillHeight(fraction: 0.21, height: 16) - 4) < 0.001)
        #expect(abs(Presentation.compactBarFillHeight(fraction: 0.5, height: 16) - 8) < 0.001)
        #expect(Presentation.compactBarFillHeight(fraction: 1.0, height: 16) == 16)
        #expect(Presentation.compactBarFillHeight(fraction: 0, height: 16) == 4)
        #expect(Presentation.compactBarFillHeight(fraction: 1.5, height: 16) == 16)
        #expect(Presentation.compactBarFillHeight(fraction: 0.5, height: 3) == 3)
    }

    @Test func usagePages() {
        let usage = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: 1, weekly: 2),
            .init(id: "codex", name: "Codex", session: 3, weekly: 4),
        ])
        var value = state(.usage, usage: usage)
        #expect(Presentation.usagePage(for: value) == .rings)
        value.page = 2
        #expect(Presentation.usagePage(for: value) == .focus(index: 1))
        value.page = 4
        #expect(Presentation.usagePage(for: value) == .focus(index: 0))
        value.showsControls = false
        #expect(Presentation.usagePage(for: value) == .rings)
    }

    @Test func alertsCarryNoRequestTextAndNoMeetingTitle() {
        let part = Presentation.requestPart(facts(text: "cat secret.txt"), slot: 0, showsText: true)
        let alert = Presentation.requestAlert(part)
        #expect(alert == .init(title: "Claude Code needs you", body: "Run command · rafu · main"))
        #expect(!alert.body.contains("secret"))
        #expect(
            Presentation.finishedAlert(agentID: "codex", terminalTitle: "rafu · tests")
                == .init(title: "Codex finished", body: "rafu · tests"))
        #expect(Presentation.summaryReadyAlert == .init(title: "Meeting summary ready", body: ""))
    }

    @Test func questionAlertAndSpokenLabelUseTheQuestionWords() {
        let part = Presentation.requestPart(
            Presentation.RequestFacts(
                agentID: "claudeCode", terminalTitle: "rafu · main", kind: .questions,
                text: "Next work · What should I work on next?", terminalOnly: false,
                permitsAccept: false, permitsAcceptForSession: false, permitsDecline: false,
                questionCount: 3),
            slot: 0, showsText: true)
        #expect(
            Presentation.requestAlert(part)
                == .init(title: "Claude Code needs you", body: "Answer questions · rafu · main"))
        #expect(
            Presentation.accessibilityLabel(
                for: state(.request, request: part), now: presentationNow)
                == "Claude Code needs you in rafu · main. Claude Code asks 3 questions: Next work · What should I work on next?"
        )
        #expect(Presentation.compactText(for: state(.request, request: part)) == "Needs you")
    }

    @Test func spokenLabels() {
        let label = { (value: RafuActivityState) in
            Presentation.accessibilityLabel(for: value, now: presentationNow)
        }
        #expect(label(state(.idle)) == "Rafu")
        let part = Presentation.requestPart(facts(), slot: 0, showsText: true)
        #expect(
            label(state(.request, request: part))
                == "Claude Code needs you in rafu · main. Run command: npm test")
        #expect(
            label(state(.request, request: part, showsControls: false))
                == "Claude Code needs you in rafu · main. Run command: npm test. Open Rafu to answer"
        )
        let hidden = Presentation.requestPart(facts(kind: .fileChange), slot: 0, showsText: false)
        #expect(
            label(state(.request, request: hidden))
                == "Claude Code needs you in rafu · main. Claude Code asks to change files")
        let recording = RafuActivityState.MeetingPart(
            started: presentationNow.addingTimeInterval(-754))
        #expect(label(state(.meeting, meeting: recording)) == "Recording a meeting, 12 minutes")
        let paused = RafuActivityState.MeetingPart(
            started: presentationNow, paused: true, pausedElapsed: 3_900)
        #expect(
            label(state(.meeting, meeting: paused))
                == "Meeting recording paused at 1 hour 5 minutes")
        #expect(
            label(state(.agents, runs: runs))
                == "2 agents working. Claude Code in rafu · main, working for 5 minutes. "
                + "Codex in rafu · tests, working for 1 minute. "
                + "Grok Build in site, waiting for 1 hour 5 minutes")
        let usage = RafuActivityState.UsagePart(
            agents: [.init(id: "claude", name: "Claude", session: 63, weekly: 41, stale: true)],
            showsRemaining: true)
        #expect(
            label(state(.usage, usage: usage))
                == "Usage. Claude: session 37% left, week 59% left, the data is old")
    }

    @Test func spokenDurations() {
        #expect(Presentation.spokenDuration(seconds: 59) == "less than a minute")
        #expect(Presentation.spokenDuration(seconds: 60) == "1 minute")
        #expect(Presentation.spokenDuration(seconds: 7_200) == "2 hours")
        #expect(Presentation.spokenDuration(seconds: -5) == "less than a minute")
    }

    @Test func settingsRowLabels() {
        #expect(
            Presentation.settingsRowLabel(kind: .request, isOn: true, position: 0, count: 4)
                == "Agent requests, on, 1 of 4")
        #expect(
            Presentation.settingsRowLabel(kind: .usage, isOn: false, position: 3, count: 4)
                == "Usage, off, 4 of 4")
        #expect(Presentation.sceneTitle(.meeting) == "Meeting recording")
        #expect(Presentation.sceneTitle(.agents) == "Agent activity")
    }

    @Test func noUserStringNamesInternalCodeNames() {
        let strings =
            RafuActivityScene.Kind.choosable.map(Presentation.sceneTitle)
            + RafuActivityIntentAction.all.map(\.title)
        for string in strings {
            #expect(!string.contains("Canvas") && !string.contains("Conductor"))
        }
    }
}

@Suite struct LiveActivityNameTests {
    @Test func listsSeventeenUniqueIntentTypeNames() {
        let names = RafuActivityIntentNames.all
        #expect(names.count == 17)
        #expect(Set(names).count == 17)
        #expect(names.prefix(3) == ["RafuAllow0Intent", "RafuAllow1Intent", "RafuAllow2Intent"])
        #expect(names.contains("RafuAllowSession2Intent"))
        #expect(names.contains("RafuDeny0Intent"))
        #expect(
            names.suffix(8) == [
                "RafuPauseMeetingIntent", "RafuResumeMeetingIntent", "RafuStopMeetingIntent",
                "RafuShowPage0Intent", "RafuShowPage1Intent", "RafuShowPage2Intent",
                "RafuShowPage3Intent", "RafuShowPage4Intent",
            ])
    }

    @Test func showPageNamesRoundTrip() {
        for page in 0..<5 {
            let action = RafuActivityIntentAction.showPage(page)
            #expect(action.intentTypeName == "RafuShowPage\(page)Intent")
            #expect(action.title == "Show page")
            #expect(
                RafuActivityIntentNames.action(forIntentTypeName: action.intentTypeName) == action)
        }
        #expect(RafuActivityIntentNames.action(forIntentTypeName: "RafuShowPage5Intent") == nil)
    }

    @Test func mapsEachNameBackToItsAction() {
        for action in RafuActivityIntentAction.all {
            #expect(
                RafuActivityIntentNames.action(forIntentTypeName: action.intentTypeName) == action)
        }
        #expect(RafuActivityIntentNames.action(forIntentTypeName: "RafuAllow3Intent") == nil)
        #expect(
            RafuActivityIntentNames.action(forIntentTypeName: "RafuDeny1Intent")
                == .answer(.deny, slot: 1))
    }

    @Test func artFiles() {
        #expect(RafuActivityArt.allFiles.count == 13)
        #expect(Set(RafuActivityArt.allFiles).count == 13)
        #expect(RafuActivityArt.markFile(forAgentID: "claudeCode") == "agent-claude-code")
        #expect(RafuActivityArt.markFile(forAgentID: "claude.1a2b3c4d") == "agent-claude-code")
        #expect(RafuActivityArt.markFile(forAgentID: "grokBuild") == "agent-grok")
        #expect(RafuActivityArt.markFile(forAgentID: "antigravity") == "agent-antigravity")
        #expect(RafuActivityArt.markFile(forAgentID: "cline") == nil)
        #expect(RafuActivityArt.fallbackLetter(forAgentID: "cline") == "C")
        #expect(RafuActivityArt.fallbackLetter(forAgentID: "openCode") == "O")
    }

    @Test func everyFaceHasAYarnFileAndAFallback() {
        #expect(RafuActivityArt.yarnFiles.count == RafuActivityArt.mascotFiles.count)
        for file in RafuActivityArt.mascotFiles {
            let choices = RafuActivityArt.mascotChoices(for: file, increasedContrast: false)
            #expect(choices == [RafuActivityArt.yarnFile(forMascot: file), file])
            #expect(RafuActivityArt.mascotChoices(for: file, increasedContrast: true) == [file])
        }
        #expect(RafuActivityArt.yarnFile(forMascot: RafuActivityArt.iconSeam) == nil)
    }

    @Test func mascotFollowsTheScene() {
        func face(_ state: RafuActivityState) -> String { RafuActivityArt.mascotFile(for: state) }
        var value = RafuActivityState.idle(writtenAt: presentationNow)
        #expect(face(value) == RafuActivityArt.mascotIdle)
        value.scene = .request
        #expect(face(value) == RafuActivityArt.mascotNeedsYou)
        value.scene = .meeting
        value.meeting = .init(started: presentationNow)
        #expect(face(value) == RafuActivityArt.mascotWorking)
        value.meeting = .init(started: nil, summaryReady: true)
        #expect(face(value) == RafuActivityArt.mascotReplyReady)
        value.scene = .agents
        value.runs = .init(rows: [])
        #expect(face(value) == RafuActivityArt.mascotWorking)
        value.runs?.finished = "codex"
        #expect(face(value) == RafuActivityArt.mascotReplyReady)
        value.scene = .usage
        #expect(face(value) == RafuActivityArt.mascotIdle)
    }
}
