import Foundation

/// The turns of the local engine: when to hear, when a request ends, when a
/// tool may run, when Rafu speaks and when it stops. Events with an instant go
/// in, effects come out. There is no task, no clock and no sleep here.
///
/// The engine (an actor in the app) is the only caller:
/// - It calls `handle` for each event, in order, and does the effects in order.
/// - After each call it sets one timer for `nextDeadline` and sends `.tick` then.
/// - It gives instants of one steady clock, as time since the session start.
///
/// The main rule is the commit point: 1,200 ms after the last loud frame, or at
/// once when the key goes up. Before it no tool runs and nothing is spoken, so
/// a request that the user continues can start again with nothing to undo.
public nonisolated struct VoiceTextTurnMachine: Sendable {
    public enum Event: Equatable, Sendable {
        /// The microphone opened, closed, or a held one stays open. The engine
        /// makes it from `inputAudioUnmute` with the last noted mode, from
        /// `inputAudioMute`, and from a new mode while the microphone is open.
        case microphone(VoiceMicMode)
        /// One microphone frame of 20 ms. Loud: `VoiceAudioFormat.localSpeechRMS`.
        /// A latched microphone also asks `gate`. Level 0: no level is known.
        case frame(isLoud: Bool, level: Int = 0)
        /// Which recognition hears this utterance. Stepped: its text comes about
        /// one second late. Without this event it does not. The recognition can
        /// change in an utterance.
        case hearing(utterance: Int, isStepped: Bool)
        /// The whole text of an utterance until now, each time it changes.
        case partial(utterance: Int, text: String)
        /// The answer to `finishHearing`, one time, also when it is empty.
        case final(utterance: Int, VoiceHeard)
        case response(request: Int, VoiceResponsesEvent)
        /// From `responseItemCreateFunctionOutput`. The engine does nothing for
        /// `responseCreate`: the next request starts when all results are here.
        case toolOutput(callID: String, output: String)
        case confirmCard(isWaiting: Bool)
        /// From `commentaryAppend`: Rafu says it when it is quiet.
        case commentary(String)
        /// The first sound of a sentence went out.
        case sentenceStarted(Int)
        /// The last sound of a sentence went out, at real speed.
        case sentenceEnded(Int)
        /// Stop Speaking.
        case interrupt
        case tick
        case close
    }

    public enum Effect: Equatable, Sendable {
        /// Start one recognition. Give it the last `earlier` of the frames that
        /// came before, then each new frame.
        case startHearing(utterance: Int, earlier: Duration)
        /// No more frames for it; send `.final`.
        case finishHearing(utterance: Int)
        /// Its text is not wanted; send nothing more.
        case dropHearing(utterance: Int)
        case request(id: Int, items: [VoiceTextItem])
        case cancelRequest(id: Int)
        /// Make sound for the text and play the sentences in order.
        case speak(sentence: Int, text: String)
        /// Comes directly before the `.speak` of the same sentence: the voice
        /// makes this sound first, when it can.
        case soundEffect(sentence: Int, VoiceSoundEffect)
        /// Drop all sentences. Send no more events for them.
        case stopSpeaking
        /// The user may be talking over Rafu: no more sound now, also not what
        /// went out and did not play. Keep it, and send no event for a sentence.
        case holdSpeaking
        /// Nobody talked: go on from the place of the hold.
        case resumeSpeaking
        /// A short sound while the model works. It waits for nothing, and the
        /// first sentence that is ready ends it. Its events are those of a
        /// sentence; when there is no sound for it, only `.sentenceEnded`.
        case fill(id: Int, VoiceFill)
        /// No more of these sounds. Flushed: also not what went out already.
        case dropFills(isFlushed: Bool)
        case emit(VoiceLiveServerEvent)
    }

    /// For the tests and for a look from outside. The rules do not read it.
    public enum Phase: Equatable, Sendable {
        case quiet, hearing, pauseWait, asking, committed, cardWaits, closed
    }

    public static let commitWait: Duration = .milliseconds(1_200)
    public static let earlierFrames: Duration = .milliseconds(400)
    /// With no stop by voice, nothing is heard until this long after Rafu.
    static let deafAfterSpeech: Duration = .milliseconds(300)
    /// A spoken yes to a card must begin this long after Rafu's last sound.
    static let answerAfterSpeech: Duration = .milliseconds(500)
    static let ownVoiceWindow: Duration = .seconds(2)
    /// Sound with no word stops to hold back an answer after this. The first
    /// partial text came after 1.1 s in the measurements.
    static let wordlessHold: Duration = .milliseconds(2_500)
    static let wordlessEnd: Duration = .milliseconds(1_500)
    static let longestUtterance: Duration = .seconds(60)
    static let finalLimit: Duration = .seconds(3)
    static let firstEventLimit: Duration = .seconds(10)
    static let roundLimit: Duration = .seconds(30)
    public static let maximumRounds = 8
    /// A hold ends the utterance this long after the last loud frame, also with
    /// no word yet, and not later than `holdLimit` after the hold.
    static let holdEnd: Duration = .milliseconds(500)
    static let holdLimit: Duration = .milliseconds(2_500)
    /// The last sound of Rafu can come back for this long after the hold.
    static let holdEcho: Duration = .milliseconds(150)
    /// More loud sound than this after the echo, and no words: somebody or
    /// something goes on, so Rafu stops and stays silent. With less it was a
    /// click, a door or one cough, and Rafu goes on.
    static let unclearSound: Duration = .milliseconds(300)
    /// 200 ms of loud frames in 300 ms.
    static let bargeInFrames = 10
    static let bargeInWindowFrames = 15
    static let bargeInWindow: UInt32 = 1 << bargeInWindowFrames - 1
    static let maximumCommentary = 4
    /// The level of a sound is its loudest 100 ms, so one click does not set it.
    static let levelFrames = 5
    /// A sound below a fifth of the user (-14 dB) is not the user: a TV, people
    /// far away. First value (2027-01-01), not proved in a real room.
    static let gateShare = 5
    /// While the user asks or waits, a sound below half of the user (-6 dB) is
    /// another voice. First values (2027-01-01), not proved in a real room.
    static let requestShare = 0.5
    /// While Rafu speaks and no other voice went on before that, it is less (-8 dB).
    /// A real stop matters more: a made "Stop" was 5 dB below the question of the
    /// same voice, and echo removal can lower the user.
    static let answerShare = 0.4
    /// Only another voice for this long: the user ended, and a TV goes on. Made
    /// questions were below half of their level for 0.5 s at most.
    static let otherVoiceWait = commitWait
    /// The level of a sound is not clear before this.
    static let levelWait: Duration = .milliseconds(200)
    /// One report for 1 s of such sound in 5 s.
    static let quietSoundFrames = 50
    static let quietSoundWindow: Duration = .seconds(5)
    /// A word of the user ends in such sound, but not for 200 ms.
    static let otherSoundFrames = 10
    /// A sound of thinking comes this long after the commit point, when the model
    /// has no word yet. 400 ms was too early: the user heard a hum as the answer
    /// to "Hey" (2027-01-01).
    static let fillWait: Duration = .milliseconds(1_500)
    /// No sound of thinking for a shorter request, such as a greeting.
    static let fillWords = 3
    /// A tool can open a Confirm card at once. Then no sound comes before it.
    static let toolFillWait: Duration = .milliseconds(150)
    static let roundsText = "I stopped after eight steps. Tell me if I shall go on."

    /// Stop by voice: the setting is on and echo removal runs. The engine sets
    /// it before each event that can matter. Off: while Rafu speaks, a latched
    /// microphone hears nothing.
    public var stopsByVoice = false

    /// The request asked the model for the tags of `VoiceSoundEffect`. Off: a
    /// tag is still taken out of the words, and no effect comes.
    public var playsEffects = false

    /// The sounds of the wait. Empty: none, as with the voices of macOS.
    public var fills: [VoiceFill] {
        get { picker.fills }
        set { picker.fills = newValue }
    }

    /// Counts the answers and the single sentences that Rafu speaks. Each
    /// `.speak` effect is a part of the newest one, so that one answer keeps
    /// one voice.
    public private(set) var reply = 0

    // MARK: State

    private struct Utterance {
        let id: Int
        /// It began with the key down, so there is no echo and no pause rule.
        let beganHeld: Bool
        let startedAt: Duration
        /// A card waited when it began.
        let isForCard: Bool
        var isHeld: Bool
        var lastLoud: Duration
        /// The last loud frame that is not much quieter than `level`.
        var lastVoice: Duration
        /// Words of the user only; the voice of Rafu is out.
        var text = ""
        var rawText = ""
        /// The final text, and the second one.
        var heard = VoiceHeard()
        var textChangedAt: Duration
        /// The newest words can still be missing in the text.
        var isStepped = false
        var loudFrames = 0
        var maxLevel = 0
        /// Its loudest 100 ms.
        var level = 0
        /// As loud as the user, one time at least, over an answer.
        var isUser = false
        /// Another voice over an answer, also when that ends before it does.
        var wasOther = false
        /// It is the reason for a hold, or came in it: its text decides.
        var isInHold = false
        /// Of the hold that is over.
        var sound = VoiceOwnVoiceFilter.Sound.noHold
        /// It began in a sound of the wait or directly after it, so it can be
        /// the echo of that. Then it must not hold the answer back for long.
        var isNearFill = false
        /// The microphone closed: nothing can follow.
        var isReleased = false
        var finishedAt: Duration?

        var isWordless: Bool { !beganHeld && text.isEmpty }
    }

    private struct Sentence {
        let id: Int
        /// The item of the turn that it is a part of.
        let item: Int
        let text: String
        var isStarted = false
        var isEnded = false
    }

    private struct Turn {
        var text: String
        var commitAt: Duration
        /// Of the voice that asked.
        var level: Int
        /// For the text model, before the text.
        var notes: [String] = []
        var interruption: String?
        var joins = 0
        /// The user went on: the text needs a new request.
        var needsAsk = true
        var isCommitted = false
        /// The stream that runs now.
        var request: Int?
        var requestedAt: Duration = .zero
        var hasAnswer = false
        /// What came before the commit point.
        var held: [VoiceResponsesEvent] = []
        var rounds = 0
        var items: [VoiceTextItem] = []
        var openCalls: Set<String> = []
        var responseHadCalls = false
        var committedAt: Duration = .zero
        /// The model wrote something to say.
        var hasText = false
        var firstCallAt: Duration?
        var hadThinkingFill = false
        var hadToolFill = false
        /// An error, or Stop Speaking while a card waits.
        var isQuiet = false
        var replyItem: Int?
        var splitter = VoiceSentenceSplitter()
        /// For the whole answer, so also over a tool call.
        var tags = VoiceEffectTags()
        /// Pieces that wait because the user may be talking.
        var unspoken: [(item: Int, text: String, effect: VoiceSoundEffect?)] = []
        var sentences: [Sentence] = []

        mutating func add(_ piece: String, to item: Int) {
            guard let piece = tags.take(piece) else { return }
            unspoken.append((item, piece.text, piece.effect))
        }
    }

    /// Rafu is silent until it knows if the user talks. No sentence starts or
    /// ends in this time.
    private struct Hold {
        let since: Duration
        /// From the first loud frame to the hold.
        let after: Duration
        var loudFrames: Int
        var maxLevel: Int
        var level: Int
        var loudAfterEcho: Duration = .zero
        var hasOwnWords = false
        /// A recognition that finds short words looked at all of it.
        var isSure = true
        var recognizer = VoiceHeard.Recognizer.none
        var words = 0
        var ownWords = 0
        var secondLook = VoiceHeard.SecondLook.none

        var sound: VoiceOwnVoiceFilter.Sound {
            loudAfterEcho > .zero ? .wentOnAfterHold : .hold
        }
    }

    private struct CardAnswer {
        var text: String
        /// What the second recognition heard.
        var other: String
        var canApprove: Bool
        var answer: VoiceSpokenAnswer
        var commitAt: Duration
    }

    private var instant: Duration = .zero
    private var isClosed = false
    private var mic = VoiceMicMode.off
    private var loudRun = 0
    private var loudRunStart: Duration = .zero
    private var loudWindow: UInt32 = 0
    /// The same with the frames below the gate. A word has such frames too.
    private var soundWindow: UInt32 = 0
    private var maxLevel = 0
    /// Of the last `bargeInWindowFrames`.
    private var levels: [Int] = []
    /// The level of the voice of the user, from the utterances with words. Up at
    /// once, down by a quarter of the difference; the key sets it. 0: not known.
    public private(set) var userLevel = 0
    private var quietFrames = 0
    private var quietLevel = 0
    private var quietSince: Duration = .zero
    /// Frames below the gate since the last loud one.
    private var quietRun = 0
    /// The newest utterance ended in the middle of a sound.
    private var cutAt: Duration?
    /// Another voice goes on since the newest request.
    private var hasOtherVoice = false
    private var hold: Hold?
    private var utterances: [Utterance] = []
    private var turn: Turn?
    private var history = VoiceTextHistory()
    private var cardSince: Duration?
    private var cardAnswer: CardAnswer?
    private var localCalls: Set<String> = []
    private var commentary: [String] = []
    /// Sentences that play or wait for their sound.
    private var speaking: [(id: Int, text: String, isStarted: Bool)] = []
    /// What Rafu said a moment ago, for the filter.
    private var spoken: [(texts: [String], endedAt: Duration)] = []
    /// Sounds of the wait that play or wait for their sound.
    private var playingFills: [(id: Int, texts: [String], isStarted: Bool)] = []
    private var picker = VoiceFillPicker()
    private var lastSentence = ""
    private var fillEndedAt: Duration?
    /// Counts the committed turns.
    private var turnNumber = 0
    private var lastThinkingTurn = -1
    /// The first answer of a session comes with no sound of the wait. Tests set 0.
    public var turnsWithoutFills = 1
    private var lastCardTurn = -2
    private var speechStartedAt: Duration?
    private var speechEndedAt: Duration?
    private var lastID = 0
    private var effects: [Effect] = []

    public init() {}

    public var phase: Phase {
        if isClosed { return .closed }
        if cardSince != nil { return .cardWaits }
        if let last = utterances.last {
            return last.finishedAt != nil || (loudRun == 0 && !last.text.isEmpty && !last.isHeld)
                ? .pauseWait : .hearing
        }
        if let turn, !turn.isCommitted { return .asking }
        return turn != nil || isSpeaking ? .committed : .quiet
    }

    private var isSpeaking: Bool { !speaking.isEmpty }

    private mutating func newID() -> Int {
        lastID += 1
        return lastID
    }

    // MARK: Events

    public mutating func handle(_ event: Event, at now: Duration) -> [Effect] {
        guard !isClosed else { return [] }
        instant = max(instant, now)
        effects = []
        switch event {
        case .microphone(let mode): microphone(mode)
        case .frame(let isLoud, let level): frame(isLoud, level)
        case .hearing(let id, let isStepped):
            if let index = utterances.firstIndex(where: { $0.id == id }) {
                utterances[index].isStepped = isStepped
            }
        case .partial(let id, let text): partial(id, text)
        case .final(let id, let heard): final(id, heard)
        case .response(let request, let event): response(request, event)
        case .toolOutput(let callID, let output): toolOutput(callID, output)
        case .confirmCard(let isWaiting):
            cardSince = isWaiting ? instant : nil
            cardAnswer = nil
            if isWaiting {
                lastCardTurn = turnNumber
                dropFills()
            }
        case .commentary(let text):
            commentary.append(text)
            if commentary.count > Self.maximumCommentary { commentary.removeFirst() }
            emit(.commentaryAppended)
        case .sentenceStarted(let id): sentenceStarted(id)
        case .sentenceEnded(let id): sentenceEnded(id)
        case .interrupt: interrupt()
        case .tick: break
        case .close:
            close()
            return take()
        }
        advance()
        return take()
    }

    private mutating func take() -> [Effect] {
        defer { effects = [] }
        return effects
    }

    private mutating func emit(_ event: VoiceLiveServerEvent) { effects.append(.emit(event)) }

    private mutating func close() {
        if let request = turn?.request { effects.append(.cancelRequest(id: request)) }
        effects += utterances.map { .dropHearing(utterance: $0.id) }
        if isSpeaking || !playingFills.isEmpty { effects.append(.stopSpeaking) }
        utterances = []
        turn = nil
        speaking = []
        spoken = []
        playingFills = []
        commentary = []
        cardSince = nil
        cardAnswer = nil
        hold = nil
        history = VoiceTextHistory()
        isClosed = true
    }

    // MARK: Microphone

    private mutating func microphone(_ mode: VoiceMicMode) {
        guard mode != mic else { return }
        let old = mic
        mic = mode
        // With no stop by voice an open microphone would hear it.
        if mode == .latched, !stopsByVoice { dropFills() }
        switch mode {
        case .off:
            resetLoudness()
            for index in utterances.indices {
                utterances[index].isReleased = true
                finishHearing(index)
            }
            // Nothing can follow, so a turn that waits need not wait longer.
            if let turn, !turn.isCommitted { self.turn?.commitAt = min(turn.commitAt, instant) }
            if let answer = cardAnswer { cardAnswer?.commitAt = min(answer.commitAt, instant) }
        case .held:
            // The key is a sure sign: Rafu stops at once.
            interruptForUser()
            startHearing(at: instant, earlier: .zero)
        case .latched:
            if old == .held {
                for index in utterances.indices where utterances[index].finishedAt == nil {
                    utterances[index].isHeld = false
                }
            } else {
                resetLoudness()
            }
        }
    }

    private mutating func resetLoudness() {
        loudRun = 0
        loudWindow = 0
        soundWindow = 0
        maxLevel = 0
        levels = []
    }

    // MARK: The level of the user

    /// A quieter frame is not the user. 0 when no level is known.
    public var gate: Int {
        max(userLevel, openUtterance.map { utterances[$0].level } ?? 0) / Self.gateShare
    }

    /// Rafu has a request of the user, or makes a sound. A Confirm card keeps its
    /// own rules: a no of anybody is safe.
    private var isOwed: Bool {
        cardSince == nil && (turn != nil || isSpeaking || !playingFills.isEmpty)
    }

    /// The voice that asked can always stop its answer, also when it is softer
    /// than an earlier one.
    private func isNear(_ level: Int) -> Bool {
        let asked = turn?.level ?? 0
        let share = isSpeaking && !hasOtherVoice ? Self.answerShare : Self.requestShare
        return Double(level) >= Double(asked > 0 ? min(asked, userLevel) : userLevel) * share
    }

    /// Another voice while Rafu owes or speaks an answer: it changes nothing.
    private func isOther(_ utterance: Utterance) -> Bool {
        cardSince == nil && (isOwed || utterance.wasOther) && !utterance.beganHeld
            && !utterance.isUser && !isNear(utterance.level)
    }

    private mutating func noteOtherVoices() {
        for index in utterances.indices
        where instant >= utterances[index].startedAt + Self.levelWait && isOther(utterances[index])
        {
            utterances[index].wasOther = true
            hasOtherVoice = true
        }
    }

    /// The loudest 100 ms of the last 300 ms.
    private var soundLevel: Int {
        guard levels.count > Self.levelFrames else { return newestLevel }
        return (0...levels.count - Self.levelFrames).map {
            levels[$0..<$0 + Self.levelFrames].reduce(0, +) / Self.levelFrames
        }.max() ?? 0
    }

    private var newestLevel: Int { levels.suffix(Self.levelFrames).reduce(0, +) / Self.levelFrames }

    /// Sound below the gate starts nothing and holds nothing open. Only for the
    /// numbers, it is counted.
    private mutating func noteQuietSound(_ level: Int) {
        if quietFrames == 0 || instant >= quietSince + Self.quietSoundWindow {
            quietFrames = 0
            quietLevel = 0
            quietSince = instant
        }
        quietRun += 1
        quietFrames += 1
        quietLevel = max(quietLevel, level)
        guard quietFrames == Self.quietSoundFrames else { return }
        var facts = VoiceHearingFacts(decision: .quietSound)
        facts.loudMS = quietFrames * 20
        facts.maxRMS = quietLevel
        facts.level = soundLevel
        emit(facts)
    }

    /// With the key down it is surely the user. Else it can be a loud TV, so one
    /// loud request does not count for long.
    private mutating func learnLevel(_ utterance: Utterance) {
        guard utterance.level > 0 else { return }
        if utterance.beganHeld || utterance.level > userLevel {
            userLevel = utterance.level
        } else {
            userLevel -= (userLevel - utterance.level) / 4
        }
    }

    /// Facts that belong to the level of the user of now.
    private mutating func emit(_ facts: VoiceHearingFacts) {
        var facts = facts
        facts.userLevel = userLevel
        facts.gate = gate
        emit(.hearingFacts(facts))
    }

    private var openUtterance: Int? { utterances.firstIndex { $0.finishedAt == nil } }

    private mutating func frame(_ isLoud: Bool, _ level: Int) {
        guard mic != .off else { return }
        // In a hold Rafu is silent, so there is nothing to be deaf for.
        if mic == .latched, !stopsByVoice, (isSpeaking && hold == nil) || isDeaf {
            return resetLoudness()
        }
        levels.append(level)
        if levels.count > Self.bargeInWindowFrames { levels.removeFirst() }
        // The key says that it is the user.
        let isUser = level == 0 || level >= gate || mic == .held
        soundWindow = (soundWindow << 1 | (isLoud ? 1 : 0)) & Self.bargeInWindow
        if isLoud, !isUser { noteQuietSound(level) }
        let isLoud = isLoud && isUser
        if loudWindow == 0 { maxLevel = 0 }
        if isLoud {
            if loudRun == 0 { loudRunStart = instant }
            loudRun += 1
            quietRun = 0
            maxLevel = max(maxLevel, level)
            // The key can go down while another voice has an open one.
            for index in utterances.indices where utterances[index].finishedAt == nil {
                utterances[index].lastLoud = instant
                utterances[index].loudFrames += 1
                utterances[index].maxLevel = max(utterances[index].maxLevel, level)
                utterances[index].level = max(utterances[index].level, newestLevel)
                if Double(newestLevel) >= Double(utterances[index].level) * Self.requestShare {
                    utterances[index].lastVoice = instant
                }
                if isOwed, isNear(newestLevel) { utterances[index].isUser = true }
            }
            if var hold {
                hold.loudFrames += 1
                hold.maxLevel = max(hold.maxLevel, level)
                hold.level = max(hold.level, newestLevel)
                if instant >= hold.since + Self.holdEcho {
                    hold.loudAfterEcho += .milliseconds(20)
                }
                self.hold = hold
            }
        } else {
            loudRun = 0
        }
        loudWindow = (loudWindow << 1 | (isLoud ? 1 : 0)) & Self.bargeInWindow
        let isOverOther = openUtterance.map { utterances[$0].wasOther } ?? false
        guard mic == .latched, openUtterance == nil || isOverOther else { return }
        let isFilling = playingFills.contains(where: \.isStarted)
        if hold == nil, isSpeaking || isFilling {
            guard soundWindow.nonzeroBitCount >= Self.bargeInFrames, loudWindow != 0,
                cardSince != nil || isNear(soundLevel)
            else { return }
            // Else the recognition of the other voice hears the user too.
            if !isOverOther {
                startHearing(
                    at: instant - .milliseconds(20 * Self.bargeInWindowFrames),
                    earlier: Self.earlierFrames)
            }
            guard isSpeaking else { return fillEndedByUser() }
            // A fan from long before the speech: words in it can stop Rafu, but
            // it is no reason to be silent.
            let isFan =
                loudRun > 0
                && speechStartedAt.map { loudRunStart + Self.wordlessHold <= $0 } ?? false
            if !isFan { holdSpeech() }
        } else if !isOverOther, loudRun >= VoiceAudioFormat.localSpeechFrames {
            startHearing(at: loudRunStart, earlier: earlierNow)
        }
    }

    private var isDeaf: Bool {
        speechEndedAt.map { instant < $0 + Self.deafAfterSpeech } ?? false
    }

    /// Not so far back that Rafu's own voice is in it, or a sound that the
    /// utterance before has already.
    private var earlierNow: Duration {
        let earlier = cutAt.map { min(Self.earlierFrames, instant - $0) } ?? Self.earlierFrames
        guard !stopsByVoice, let speechEndedAt else { return earlier }
        return min(earlier, instant - speechEndedAt - Self.deafAfterSpeech)
    }

    private mutating func startHearing(at start: Duration, earlier: Duration) {
        let id = newID()
        utterances.append(
            Utterance(
                id: id, beganHeld: mic == .held, startedAt: start, isForCard: cardSince != nil,
                isHeld: mic == .held, lastLoud: instant, lastVoice: instant,
                textChangedAt: instant,
                loudFrames: loudWindow.nonzeroBitCount, maxLevel: maxLevel,
                // What came before the key is not the user.
                level: mic == .held ? 0 : soundLevel,
                isUser: isOwed && isNear(soundLevel),
                isInHold: hold.map { instant < $0.since + Self.holdLimit } ?? false,
                isNearFill: fillEndedAt.map { instant < $0 + Self.deafAfterSpeech } ?? false))
        effects.append(.startHearing(utterance: id, earlier: earlier))
    }

    private mutating func finishHearing(_ index: Int) {
        guard utterances[index].finishedAt == nil else { return }
        utterances[index].finishedAt = instant
        cutAt = loudRun > 0 ? instant : nil
        effects.append(.finishHearing(utterance: utterances[index].id))
    }

    /// The utterances with no word. A stepped one can have a word that did not
    /// show yet: it ends here, and its final text decides.
    private mutating func dropLatchedUtterances() {
        for index in utterances.indices
        where utterances[index].isWordless && utterances[index].isStepped {
            finishHearing(index)
        }
        for utterance in utterances where utterance.isWordless && !utterance.isStepped {
            effects.append(.dropHearing(utterance: utterance.id))
            report(utterance, .noText)
        }
        utterances.removeAll { $0.isWordless && !$0.isStepped }
    }

    // MARK: Words

    private mutating func partial(_ id: Int, _ text: String) {
        guard let index = utterances.firstIndex(where: { $0.id == id }) else { return }
        if text != utterances[index].rawText {
            utterances[index].rawText = text
            // New words of another voice must not keep the turn of the user open.
            if quietRun < Self.otherSoundFrames { utterances[index].textChangedAt = instant }
        }
        utterances[index].text = userWords(text, utterances[index])
        guard !utterances[index].text.isEmpty else { return }
        let recognizer = utterances[index].isStepped ? .nemotron : VoiceHeard.Recognizer.apple
        noteHeard(VoiceHeard(text, recognizer: recognizer), utterances[index])
        userSpoke(utterances[index])
    }

    private mutating func final(_ id: Int, _ heard: VoiceHeard, isTimedOut: Bool = false) {
        guard let index = utterances.firstIndex(where: { $0.id == id }) else { return }
        var utterance = utterances.remove(at: index)
        utterance.rawText = heard.text
        utterance.heard = heard
        utterance.text = userWords(heard, utterance)
        noteHeard(heard, utterance)
        guard !utterance.text.isEmpty else {
            let hasWords = !VoiceTextWords.words(heard.text).isEmpty
            if hold == nil || !utterance.isInHold {
                let decision: VoiceHearingFacts.Decision =
                    !hasWords ? .noText : isOther(utterance) ? .otherVoice : .ownVoice
                report(utterance, isTimedOut ? .timedOut : decision, heard.recognizer)
            }
            if utterance.beganHeld, utterance.isReleased, turn == nil, cardSince == nil {
                emit(.error(code: VoiceEngineProblem.noWords.rawValue, message: nil))
            }
            // The partial words were wrong: ask again with the text of before.
            let isTalking = utterances.contains { !$0.text.isEmpty }
            if let turn, turn.needsAsk, !turn.isCommitted, !isTalking { ask() }
            return
        }
        learnLevel(utterance)
        reportHeard(utterance)
        userSpoke(utterance)
        if isLateAnswer(utterance) { return }
        if cardSince != nil { answerCard(utterance) } else { addWords(utterance) }
    }

    /// The same for a final text, with what the second recognition heard.
    private func userWords(_ heard: VoiceHeard, _ utterance: Utterance) -> String {
        let text = userWords(heard.text, utterance)
        guard let other = heard.other, !utterance.beganHeld else { return text }
        let otherText = userWords(other, utterance)
        switch sound(of: utterance) {
        case .noHold: return text
        // To stop Rafu, one recognition is enough.
        case .wentOnAfterHold: return text.isEmpty ? otherText : text
        // The sound ended with the echo. When one of the two heard only Rafu, it
        // was Rafu, unless the other one heard a command.
        case .hold:
            let found = [text, otherText].filter { !$0.isEmpty }
            return found.count == 2
                ? text
                : found.first { VoiceOwnVoiceFilter.hasCommand(VoiceTextWords.words($0)) } ?? ""
        }
    }

    private func sound(of utterance: Utterance) -> VoiceOwnVoiceFilter.Sound {
        utterance.isInHold ? hold?.sound ?? utterance.sound : utterance.sound
    }

    /// The heard text, or "" when it has no word, or is Rafu or another voice.
    private func userWords(_ text: String, _ utterance: Utterance) -> String {
        guard !isOther(utterance) else { return "" }
        guard !utterance.beganHeld else {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return VoiceTextWords.words(text).isEmpty ? "" : text
        }
        let played = playedTexts(utterance)
        // A sound such as "uh" can be heard as one of several words.
        return (0..<max(1, played.map(\.count).max() ?? 1)).map { index in
            VoiceOwnVoiceFilter.userText(
                heard: text,
                played: played.compactMap { $0.isEmpty ? nil : $0[min(index, $0.count - 1)] },
                sound: sound(of: utterance))
        }.min { $0.count < $1.count } ?? text
    }

    /// What Rafu said and the microphone can have heard in this utterance. Not a
    /// sentence that waits: its sound is made up to 10 s early. Each part has one
    /// text, or several for a sound of the wait.
    private func playedTexts(_ utterance: Utterance) -> [[String]] {
        spoken.filter {
            // Said a moment ago, or still in the air when the sound began.
            instant <= $0.endedAt + Self.ownVoiceWindow
                || utterance.startedAt <= $0.endedAt + Self.answerAfterSpeech
        }.map(\.texts) + playingFills.filter(\.isStarted).map(\.texts)
            + speaking.filter(\.isStarted).map { [$0.text] }
    }

    /// Heard words, and how many of them Rafu said.
    private func ownCounts(_ utterance: Utterance) -> (words: Int, own: Int) {
        let words = VoiceTextWords.words(utterance.rawText).count
        guard !isOther(utterance) else { return (words, 0) }
        guard !utterance.text.isEmpty else { return (words, words) }
        let user = VoiceTextWords.words(userWords(utterance.rawText, utterance)).count
        return (words, words - user)
    }

    // MARK: Hold

    /// Loud sound over a sound of the wait. There is nothing to go on with, so
    /// there is no hold.
    private mutating func fillEndedByUser() {
        dropFills(isFlushed: true)
        utterances[utterances.count - 1].isNearFill = true
        var facts = VoiceHearingFacts(decision: .fillDropped)
        facts.isBargeIn = true
        facts.loudMS = loudWindow.nonzeroBitCount * 20
        facts.maxRMS = maxLevel
        facts.level = soundLevel
        facts.holdAfterMS = loudWindowAge
        emit(facts)
    }

    /// From the first loud frame of the window until now.
    private var loudWindowAge: Int {
        20 * (UInt32.bitWidth - 1 - loudWindow.leadingZeroBitCount)
    }

    /// Loud sound over Rafu: not one sample more, and then look who it was.
    private mutating func holdSpeech() {
        dropFills(isFlushed: true)
        hold = Hold(
            since: instant, after: .milliseconds(loudWindowAge),
            loudFrames: loudWindow.nonzeroBitCount, maxLevel: maxLevel, level: soundLevel)
        utterances[utterances.count - 1].isInHold = true
        effects.append(.holdSpeaking)
    }

    /// What a recognition found in a sound of the hold.
    private mutating func noteHeard(_ heard: VoiceHeard, _ utterance: Utterance) {
        guard var hold, utterance.isInHold else { return }
        let counts = ownCounts(utterance)
        hold.words += counts.words
        hold.ownWords += counts.own
        hold.recognizer = heard.recognizer
        hold.secondLook = heard.secondLook
        if counts.words > 0 { hold.hasOwnWords = true }
        // An empty text of Nemotron, or the words of a recognition that failed.
        if heard.recognizer == .none || counts.words == 0 && !heard.recognizer.findsShortWords {
            hold.isSure = false
        }
        self.hold = hold
    }

    /// No word of the user in the sounds of the hold. Rafu goes on by itself only
    /// when it is sure that nobody spoke. Else it stops and stays silent: to talk
    /// over the user is the worse error, and "go on" brings the answer back.
    private mutating func decideHold() {
        guard let hold, !utterances.contains(where: \.isInHold) else { return }
        let isUnclear = !hold.isSure || hold.loudAfterEcho > Self.unclearSound
        // A new sound can become words.
        guard isUnclear || (loudRun == 0 && openUtterance == nil) else { return }
        if isUnclear {
            endHold(.stoppedUnclear)
            interruptForUser()
        } else {
            endHold(hold.hasOwnWords ? .resumedOwnVoice : .resumedNoSound)
            effects.append(.resumeSpeaking)
        }
    }

    /// The caller stops or resumes the speech.
    private mutating func endHold(_ decision: VoiceHearingFacts.Decision) {
        guard let hold else { return }
        self.hold = nil
        for index in utterances.indices where utterances[index].isInHold {
            utterances[index].isInHold = false
            utterances[index].sound = hold.sound
        }
        var facts = VoiceHearingFacts(decision: decision)
        facts.isBargeIn = true
        facts.loudMS = hold.loudFrames * 20
        facts.loudAfterHoldMS = Self.milliseconds(hold.loudAfterEcho)
        facts.maxRMS = hold.maxLevel
        facts.level = hold.level
        facts.holdAfterMS = Self.milliseconds(hold.after)
        facts.decidedAfterMS = Self.milliseconds(instant - hold.since)
        facts.recognizer = hold.recognizer
        facts.words = hold.words
        facts.ownWords = hold.ownWords
        facts.secondLook = hold.secondLook
        emit(facts)
    }

    private mutating func report(
        _ utterance: Utterance, _ decision: VoiceHearingFacts.Decision,
        _ recognizer: VoiceHeard.Recognizer = .none
    ) {
        var facts = VoiceHearingFacts(decision: decision)
        facts.loudMS = utterance.loudFrames * 20
        facts.maxRMS = utterance.maxLevel
        facts.level = utterance.level
        facts.recognizer = recognizer
        facts.secondLook = utterance.heard.secondLook
        (facts.words, facts.ownWords) = ownCounts(utterance)
        emit(facts)
    }

    /// Words of the user: how loud they were.
    private mutating func reportHeard(_ utterance: Utterance) {
        guard utterance.level > 0 else { return }
        report(utterance, .heard, utterance.heard.recognizer)
    }

    /// "Yes" that ends after the click on the card: the click was the answer.
    private func isLateAnswer(_ utterance: Utterance) -> Bool {
        utterance.isForCard && cardSince == nil && VoiceSpokenAnswer(utterance.text) != nil
    }

    /// Real words arrived. Called again for each change of them.
    private mutating func userSpoke(_ utterance: Utterance) {
        let isHeld = hold != nil
        endHold(.userWords)
        if isLateAnswer(utterance) {
            // Only the voice: the click answered the card, and the turn goes on.
            if isHeld, stopSpeech() { emit(.outputCleared) }
            return
        }
        if cardSince == nil, var turn, !turn.isCommitted {
            // The user goes on before the commit point. Nothing ran yet.
            if let request = turn.request { effects.append(.cancelRequest(id: request)) }
            turn.request = nil
            turn.held = []
            turn.items = []
            turn.needsAsk = true
            self.turn = turn
            return
        }
        interruptForUser()
    }

    private mutating func addWords(_ utterance: Utterance) {
        let commitAt = commitInstant(utterance)
        let note = [VoiceTextNotes.doubt(utterance.heard)].compactMap(\.self)
        if var turn, !turn.isCommitted {
            turn.text += " " + utterance.text
            turn.notes += note
            turn.joins += 1
            turn.commitAt = commitAt
            turn.level = max(turn.level, utterance.level)
            self.turn = turn
            heard(" " + utterance.text, utterance)
        } else {
            turn = Turn(
                text: utterance.text, commitAt: commitAt, level: utterance.level, notes: note,
                interruption: history.takeInterruption())
            heard(utterance.text, utterance)
        }
        ask()
    }

    private func commitInstant(_ utterance: Utterance) -> Duration {
        if utterance.isReleased { return instant }
        return (isOtherVoiceOnly(utterance) ? utterance.lastVoice : utterance.lastLoud)
            + Self.commitWait
    }

    private mutating func heard(_ text: String, _ utterance: Utterance) {
        emit(
            .inputTranscriptDelta(
                text, startMS: Self.milliseconds(utterance.startedAt),
                endMS: Self.milliseconds(max(utterance.startedAt, utterance.lastLoud))))
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration / .milliseconds(1))
    }

    // MARK: Card

    private mutating func answerCard(_ utterance: Utterance) {
        let before = cardAnswer
        func joined(_ old: String?, _ new: String) -> String {
            [old, new].compactMap(\.self).joined(separator: " ")
        }
        let text = joined(before?.text, utterance.text)
        let other = joined(before?.other, utterance.heard.other ?? utterance.text)
        let canApprove = (before?.canApprove ?? true) && utterance.heard.canApprove
        heard(utterance.text, utterance)
        cardAnswer = nil
        // One no is enough. A yes needs both recognitions.
        let answers = [VoiceSpokenAnswer(text), VoiceSpokenAnswer(other)]
        let isYes = canApprove && answers.allSatisfy { $0 == .yes }
        let answer = answers.contains(.no) ? VoiceSpokenAnswer.no : isYes ? .yes : nil
        // A no is always safe. A yes must be about this card, and it must not
        // be the voice of Rafu.
        let isTooEarly =
            cardSince.map { utterance.startedAt < $0 } ?? true
            || (!utterance.beganHeld
                && (speechEndedAt.map { utterance.startedAt < $0 + Self.answerAfterSpeech }
                    ?? false))
        guard let answer, answer == .no || !isTooEarly else {
            return emit(.error(code: VoiceEngineProblem.answerCard.rawValue, message: nil))
        }
        cardAnswer = CardAnswer(
            text: text, other: other, canApprove: canApprove, answer: answer,
            commitAt: commitInstant(utterance))
    }

    private mutating func sendCardAnswer(_ answer: VoiceSpokenAnswer) {
        cardAnswer = nil
        let id = newID()
        let callID = "local_answer_\(id)"
        localCalls.insert(callID)
        emit(.delegationCreated(id: "local_turn_\(id)", target: nil))
        emit(
            .functionCall(
                callID: callID, name: answer == .yes ? "voice_confirm" : "voice_cancel",
                argumentsJSON: "{}"))
    }

    // MARK: Requests

    private mutating func ask() {
        guard var turn else { return }
        let notes = [turn.interruption].compactMap(\.self) + turn.notes
        turn.items = [.user((notes + [turn.text]).joined(separator: " "))]
        turn.needsAsk = false
        turn.rounds = 0
        self.turn = turn
        // One for each request of the user, so that a later spoken yes always
        // needs new speech.
        emit(.delegationCreated(id: "local_turn_\(newID())", target: nil))
        startRequest()
    }

    private mutating func startRequest() {
        let id = newID()
        guard turn != nil else { return }
        turn?.request = id
        turn?.requestedAt = instant
        turn?.hasAnswer = false
        turn?.rounds += 1
        turn?.responseHadCalls = false
        turn?.replyItem = nil
        turn?.splitter = VoiceSentenceSplitter()
        effects.append(.request(id: id, items: history.items(with: turn?.items ?? [])))
    }

    private mutating func response(_ request: Int, _ event: VoiceResponsesEvent) {
        guard turn?.request == request else { return }
        turn?.hasAnswer = true
        // Tokens cost money also when the user goes on and nothing is used.
        if case .completed(let usage?) = event { tokens(usage) }
        if case .incomplete(let usage?) = event { tokens(usage) }
        if event.isLast { turn?.request = nil }
        if turn?.isCommitted == true { release(event) } else { turn?.held.append(event) }
    }

    private mutating func tokens(_ usage: VoiceResponsesUsage) {
        emit(
            .tokenUsage(
                input: usage.input, cached: usage.cached, written: usage.written,
                output: usage.output, model: usage.model))
    }

    /// Lets one event out. Only for a committed turn.
    private mutating func release(_ event: VoiceResponsesEvent) {
        switch event {
        case .textDelta(let delta):
            guard var turn else { return }
            turn.hasText = true
            let item = turn.replyItem ?? turn.items.count
            if turn.replyItem == nil {
                turn.items.append(.assistant(""))
                turn.replyItem = item
            }
            if case .assistant(let text) = turn.items[item] {
                turn.items[item] = .assistant(text + delta)
            }
            for piece in turn.splitter.push(delta) { turn.add(piece, to: item) }
            self.turn = turn
        case .callStarted(let itemID, let callID, let name):
            emit(.functionCallStarted(itemID: itemID, callID: callID, name: name))
        case .callArgumentsDelta(let itemID, let delta):
            emit(.functionCallArgumentsDelta(itemID: itemID, delta: delta))
        case .call(let callID, let name, let text):
            // The tags are for the voice, not for a message to an agent.
            let arguments = playsEffects ? VoiceEffectTags.removed(from: text) : text
            guard turn?.openCalls.insert(callID).inserted == true else { return }
            turn?.responseHadCalls = true
            if turn?.firstCallAt == nil { turn?.firstCallAt = instant }
            turn?.items.append(.call(callID: callID, name: name, argumentsJSON: arguments))
            emit(.functionCall(callID: callID, name: name, argumentsJSON: arguments))
        case .completed(let usage):
            endResponse(usage)
        case .incomplete(let usage):
            endResponse(usage)
            turn?.isQuiet = true
            emit(.error(code: VoiceEngineProblem.answerCut.rawValue, message: nil))
        case .failed(let problem):
            emit(.error(code: problem.rawValue, message: nil))
            endTurn()
        case .ignored:
            break
        }
    }

    private mutating func endResponse(_ usage: VoiceResponsesUsage?) {
        guard var turn else { return }
        if let item = turn.replyItem {
            if let last = turn.splitter.finish() { turn.add(last, to: item) }
            if case .assistant(let text) = turn.items[item] {
                turn.items[item] = .assistant(VoiceEffectTags.removed(from: text))
            }
        }
        self.turn = turn
        emit(.responseCompleted(inputTokens: usage?.input, outputTokens: usage?.output))
        // An answer with no word and no call would leave the user with nothing.
        if !turn.responseHadCalls, turn.unspoken.isEmpty, turn.sentences.isEmpty {
            emit(.error(code: VoiceEngineProblem.serverError.rawValue, message: nil))
        }
    }

    private mutating func toolOutput(_ callID: String, _ output: String) {
        if localCalls.remove(callID) != nil { return }
        if turn?.openCalls.remove(callID) != nil {
            turn?.items.append(.output(callID: callID, output: output))
        } else {
            // The user went on while it ran. The next request knows the result.
            history.add(output: output, callID: callID)
        }
    }

    // MARK: Speech

    private mutating func sentenceStarted(_ id: Int) {
        if let index = playingFills.firstIndex(where: { $0.id == id }) {
            playingFills[index].isStarted = true
        }
        guard let index = speaking.firstIndex(where: { $0.id == id }) else { return }
        speaking[index].isStarted = true
        var text = speaking[index].text
        lastSentence = text
        if let index = turn?.sentences.firstIndex(where: { $0.id == id }) {
            turn?.sentences[index].isStarted = true
            if index > 0 { text = " " + text }
        } else {
            history.add(spoken: text)
        }
        emit(.outputTranscriptDelta(text, startMS: nil, endMS: nil))
    }

    private mutating func sentenceEnded(_ id: Int) {
        if let index = playingFills.firstIndex(where: { $0.id == id }) {
            let fill = playingFills.remove(at: index)
            if fill.isStarted { fillEnded([fill.texts]) }
        }
        guard let index = speaking.firstIndex(where: { $0.id == id }) else { return }
        let sentence = speaking.remove(at: index)
        if let index = turn?.sentences.firstIndex(where: { $0.id == id }) {
            turn?.sentences[index].isStarted = true
            turn?.sentences[index].isEnded = true
        }
        remember([[sentence.text]])
        if speaking.isEmpty { speechEnded() }
    }

    // MARK: Sounds of the wait

    /// At most one of each kind in a turn, and only when nobody talks and no
    /// word of the answer is there.
    private mutating func fillTheWait() {
        guard let turn, let due = fillDue(turn), instant >= due.at, canFill else { return }
        let question = lastSentence.last { !"\"')]”’ ".contains($0) } == "?"
        let mayAnswer = !question && turnNumber - lastCardTurn > 1
        switch due.kind {
        case .thinking: self.turn?.hadThinkingFill = true
        case .tool: self.turn?.hadToolFill = true
        }
        guard let fill = picker.next(due.kind, mayAnswer: mayAnswer) else { return }
        if due.kind == .thinking { lastThinkingTurn = turnNumber }
        let id = newID()
        playingFills.append((id, fill.texts, false))
        effects.append(.fill(id: id, fill))
    }

    private func fillDue(_ turn: Turn) -> (kind: VoiceFill.Kind, at: Duration)? {
        guard !picker.fills.isEmpty, turnNumber > turnsWithoutFills, turn.isCommitted,
            !turn.hasText, !turn.isQuiet,
            turn.sentences.isEmpty, turn.unspoken.isEmpty
        else { return nil }
        if let firstCallAt = turn.firstCallAt {
            return turn.hadToolFill ? nil : (.tool, firstCallAt + Self.toolFillWait)
        }
        guard !turn.hadThinkingFill, lastThinkingTurn != turnNumber - 1,
            VoiceTextWords.words(turn.text).count >= Self.fillWords
        else { return nil }
        return (.thinking, turn.committedAt + Self.fillWait)
    }

    /// A latched microphone with no stop by voice would hear the sound.
    private var canFill: Bool {
        cardSince == nil && !isSpeaking && utterances.isEmpty && loudRun == 0 && mic != .held
            && (mic == .off || stopsByVoice)
    }

    private mutating func dropFills(isFlushed: Bool = false) {
        guard !playingFills.isEmpty else { return }
        effects.append(.dropFills(isFlushed: isFlushed))
        let started = playingFills.filter(\.isStarted).map(\.texts)
        playingFills = []
        if !started.isEmpty { fillEnded(started) }
    }

    /// It is a sound of Rafu, so a yes directly after it does not count.
    private mutating func fillEnded(_ texts: [[String]]) {
        remember(texts)
        fillEndedAt = instant
        if !isSpeaking { speechEndedAt = instant }
    }

    private mutating func remember(_ texts: [[String]]) {
        spoken.removeAll { instant > $0.endedAt + Self.longestUtterance }
        spoken += texts.map { ($0, instant) }
    }

    private mutating func speechEnded() {
        speechEndedAt = instant
        speechStartedAt = nil
    }

    private mutating func speak(_ text: String, effect: VoiceSoundEffect? = nil) -> Int {
        let id = newID()
        if !isSpeaking, !stopsByVoice, mic == .latched {
            // Half duplex: a sound with no word yet must not hear Rafu.
            dropLatchedUtterances()
            resetLoudness()
        }
        if !isSpeaking { speechStartedAt = instant }
        speaking.append((id, text, false))
        if let effect { effects.append(.soundEffect(sentence: id, effect)) }
        effects.append(.speak(sentence: id, text: text))
        return id
    }

    /// True when speech started.
    private mutating func stopSpeech() -> Bool {
        guard isSpeaking else { return false }
        endHold(.stoppedByHand)
        effects.append(.stopSpeaking)
        remember(speaking.filter(\.isStarted).map { [$0.text] })
        for index in (turn?.sentences ?? []).indices { turn?.sentences[index].isEnded = true }
        speaking = []
        speechEnded()
        return true
    }

    // MARK: Interruption

    /// The key went down, or words came. A card keeps its turn: only the voice
    /// stops, because the words can be the answer.
    private mutating func interruptForUser() {
        dropFills(isFlushed: true)
        if cardSince != nil {
            turn?.isQuiet = true
            if stopSpeech() { emit(.outputCleared) }
        } else if turn?.isCommitted != false {
            interrupt()
        } else if stopSpeech() {
            emit(.outputCleared)
        }
    }

    /// Stops the voice and the answer. A tool that runs is not cancelled.
    private mutating func interrupt() {
        dropFills(isFlushed: true)
        let heard = turn?.sentences.filter(\.isStarted) ?? []
        let texts = turn == nil ? speaking.filter(\.isStarted).map(\.text) : heard.map(\.text)
        // Between two sentences the voice can be quiet, and the answer goes on.
        let isCut = isSpeaking || turn?.request != nil || turn?.unspoken.isEmpty == false
        var didStop = stopSpeech()
        if cardSince == nil, isCut, !texts.isEmpty { history.interrupted(after: texts) }
        if cardSince == nil, let turn {
            if let request = turn.request { effects.append(.cancelRequest(id: request)) }
            archive(playedItems(of: turn))
            didStop = true
        } else {
            turn?.unspoken = []
            turn?.isQuiet = true
        }
        if didStop { emit(.outputCleared) }
    }

    /// The items with only the text that the user heard. The sentence that was
    /// playing counts as heard.
    private func playedItems(of turn: Turn) -> [VoiceTextItem] {
        guard turn.isCommitted else { return [] }
        return turn.items.enumerated().compactMap { index, item in
            guard case .assistant = item else { return item }
            let heard = turn.sentences.filter { $0.item == index && $0.isStarted }.map(\.text)
            return heard.isEmpty ? nil : .assistant(heard.joined(separator: " "))
        }
    }

    /// After a failure. What Rafu said and did stays in the history; a request
    /// with no answer does not, because the user says it again.
    private mutating func endTurn() {
        guard let turn else { return }
        if turn.items.count > 1 {
            archive(playedItems(of: turn))
        } else {
            archive([])
        }
    }

    private mutating func archive(_ items: [VoiceTextItem]) {
        // The request goes, and the next one still has to know it.
        if items.isEmpty { history.keep(interruption: turn?.interruption) }
        turn = nil
        history.add(turn: items)
    }

    // MARK: Time

    /// Everything that is due now, in one pass.
    private mutating func advance() {
        noteOtherVoices()
        endUtterances()
        decideHold()
        if let answer = cardAnswer, instant >= answer.commitAt, !isUserTalking {
            sendCardAnswer(answer.answer)
        }
        // Loud frames that are not an utterance yet can become one.
        let isLoud = loudRun > 0 && openUtterance == nil
        if let turn, !turn.isCommitted, !turn.needsAsk, instant >= turn.commitAt, !isLoud,
            !isUserTalking
        {
            self.turn?.isCommitted = true
            hasOtherVoice = false
            self.turn?.committedAt = instant
            turnNumber += 1
            self.turn?.held = []
            for event in turn.held { release(event) }
        }
        endSlowRequest()
        speakWhatWaits()
        continueTurn()
        fillTheWait()
        if turn == nil, !isSpeaking, cardSince == nil, !isUserTalking, !commentary.isEmpty {
            reply += 1
            _ = speak(commentary.removeFirst())
        }
    }

    /// An utterance that can still change the turn. Sound with no word counts
    /// only for a short time, so that a fan cannot hold an answer back. Another
    /// voice counts only until its level is clear.
    private var isUserTalking: Bool {
        utterances.contains {
            $0.isHeld || !$0.text.isEmpty
                || instant < $0.startedAt + (isOther($0) ? Self.levelWait : Self.wordlessHold)
        }
    }

    private mutating func endUtterances() {
        for index in utterances.indices where utterances[index].finishedAt == nil {
            if let end = pauseEnd(utterances[index]), instant >= end { finishHearing(index) }
        }
        // A recognition that does not answer: its last partial text counts.
        while let late = utterances.first(where: { utterance in
            utterance.finishedAt.map { instant >= $0 + Self.finalLimit } ?? false
        }) {
            effects.append(.dropHearing(utterance: late.id))
            final(late.id, VoiceHeard(late.rawText, recognizer: .none), isTimedOut: true)
        }
    }

    /// The loud frames since the last words are all of another voice.
    private func isOtherVoiceOnly(_ utterance: Utterance) -> Bool {
        utterance.lastLoud >= utterance.lastVoice + Self.otherVoiceWait
    }

    private func pauseEnd(_ utterance: Utterance) -> Duration? {
        guard !utterance.isHeld else { return nil }
        if let hold, utterance.isInHold {
            return min(utterance.lastLoud + Self.holdEnd, hold.since + Self.holdLimit)
        }
        if isOtherVoiceOnly(utterance) { return utterance.lastVoice + Self.otherVoiceWait }
        let pause =
            VoiceTextPause.end(
                lastLoud: utterance.lastLoud, textChanged: utterance.textChangedAt,
                text: utterance.rawText, joins: turn?.isCommitted == false ? turn?.joins ?? 0 : 0,
                isStepped: utterance.isStepped)
            ?? utterance.lastLoud + (utterance.isNearFill ? Self.holdEnd : Self.wordlessEnd)
        return min(pause, utterance.startedAt + Self.longestUtterance)
    }

    private mutating func endSlowRequest() {
        guard let turn, let request = turn.request, let limit = requestLimit(turn),
            instant >= limit
        else { return }
        effects.append(.cancelRequest(id: request))
        self.turn?.request = nil
        let event = VoiceResponsesEvent.failed(.timeout)
        if turn.isCommitted { release(event) } else { self.turn?.held.append(event) }
    }

    private func requestLimit(_ turn: Turn) -> Duration? {
        guard turn.request != nil else { return nil }
        return turn.requestedAt + (turn.hasAnswer ? Self.roundLimit : Self.firstEventLimit)
    }

    private mutating func speakWhatWaits() {
        guard let waiting = turn?.unspoken, !waiting.isEmpty, isSpeaking || !isUserTalking
        else { return }
        turn?.unspoken = []
        if turn?.sentences.isEmpty == true { reply += 1 }
        for piece in waiting {
            let id = speak(piece.text, effect: playsEffects ? piece.effect : nil)
            turn?.sentences.append(Sentence(id: id, item: piece.item, text: piece.text))
        }
    }

    /// The next request when all results are here, or the end of the turn when
    /// the last sentence ended.
    private mutating func continueTurn() {
        guard let turn, turn.isCommitted, turn.request == nil, turn.openCalls.isEmpty,
            turn.held.isEmpty
        else { return }
        if turn.responseHadCalls {
            guard turn.rounds >= Self.maximumRounds else { return startRequest() }
            self.turn?.responseHadCalls = false
            self.turn?.unspoken.append((turn.items.count, Self.roundsText, nil))
            self.turn?.items.append(.assistant(Self.roundsText))
            speakWhatWaits()
        } else if turn.unspoken.isEmpty, turn.sentences.allSatisfy(\.isEnded) {
            archive(playedItems(of: turn))
        }
    }

    /// When the engine must send `.tick`, if nothing else happens before. It is
    /// always later than the last event, so a timer for it never spins.
    public var nextDeadline: Duration? {
        guard !isClosed else { return nil }
        var times: [Duration] = []
        for utterance in utterances {
            if let finishedAt = utterance.finishedAt {
                times.append(finishedAt + Self.finalLimit)
            } else if let end = pauseEnd(utterance) {
                times.append(end)
            }
            if !utterance.isHeld { times.append(utterance.startedAt + Self.wordlessHold) }
        }
        if let cardAnswer { times.append(cardAnswer.commitAt) }
        if let turn {
            if !turn.isCommitted { times.append(turn.commitAt) }
            if let limit = requestLimit(turn) { times.append(limit) }
            if let fill = fillDue(turn) { times.append(fill.at) }
        }
        return times.filter { $0 > instant }.min()
    }
}
