import Foundation
import RafuCore

/// What an agent asks for in the picture of the Ensemble page.
nonisolated enum SmallEnsembleScene: String, CaseIterable, Sendable {
    case note, channel, trust, fullAccess, image

    var title: String {
        switch self {
        case .note: "A note"
        case .channel: "Claude channel"
        case .trust: "Antigravity trust"
        case .fullAccess: "Full access"
        case .image: "Web image"
        }
    }

    /// Images do not read Agent control.
    var usesAgentControl: Bool { self != .image }
}

/// The part of the picture that shows: a state of the picture only, never
/// stored.
nonisolated struct SmallEnsembleExample: Hashable, Sendable {
    var scene = SmallEnsembleScene.note
    var control = CanvasAgentControlMode.ask

    /// What the user clicked in the picture. It counts until a setting changes.
    struct Pick: Equatable, Sendable {
        let example: SmallEnsembleExample
        let changeSerial: Int
    }

    /// The part that shows what a row does. Allow: the only mode in which
    /// each of these switches has an effect.
    init?(row: SettingsRowID?) {
        switch row {
        case .channelPrompt: self.init(scene: .channel, control: .allow)
        case .antigravityTrust: self.init(scene: .trust, control: .allow)
        case .fullAccess: self.init(scene: .fullAccess, control: .allow)
        case .webImages: self.init(scene: .image, control: .allow)
        default: return nil
        }
    }

    init(scene: SmallEnsembleScene = .note, control: CanvasAgentControlMode = .ask) {
        self.scene = scene
        self.control = control
    }

    /// The row under the pointer first, then the click in the picture, then
    /// the row that the user changed last.
    static func shown(
        pick: Pick?, hovered: SettingsRowID?, shownRow: SettingsRowID?, changeSerial: Int
    ) -> SmallEnsembleExample {
        if let example = SmallEnsembleExample(row: hovered) { return example }
        if let pick, pick.changeSerial == changeSerial { return pick.example }
        return SmallEnsembleExample(row: shownRow) ?? SmallEnsembleExample()
    }
}

/// The settings that the picture shows: stored, or under the pointer.
nonisolated struct SmallEnsembleSettings: Hashable, Sendable {
    var answersChannel = true
    var trustsAntigravity = true
    var allowsFullAccess = false
    var images = CanvasRemoteImagePreference.defaultMode
    var trustedHosts: [HostPattern] = []

    /// The same settings with the one value under the pointer. It writes nothing.
    @MainActor
    func previewed(by preview: SettingsPreviewModel?) -> SmallEnsembleSettings {
        guard let preview else { return self }
        var settings = self
        settings.answersChannel = preview.flag(.channelPrompt, answersChannel)
        settings.trustsAntigravity = preview.flag(.antigravityTrust, trustsAntigravity)
        settings.allowsFullAccess = preview.flag(.fullAccess, allowsFullAccess)
        settings.images = preview.choice(.webImages, images)
        return settings
    }
}

/// What happens in the picture, in words. Each answer comes from the policy
/// that the app uses for a real call; there is no rule here.
nonisolated struct SmallEnsembleDescription: Hashable, Sendable {
    enum Outcome: Hashable, Sendable {
        /// Rafu does it with no question.
        case done
        case asksUser
        case refused(String)
        /// Rafu does nothing: the user answers in the terminal.
        case leftToUser
    }

    /// The third card on the small board.
    enum Card: Hashable, Sendable {
        case empty
        case request, note
        case terminal(ConductorCLIID, isAnswered: Bool)
        case fullAccess
        case placeholder, imageQuestion, imageLoaded
    }

    static let sampleImage = URL(string: "https://cdn.example.org/plan.png")!

    let outcome: Outcome
    let asked: String
    let rafu: String
    let user: String
    /// One more limit or exception, always there: the picture keeps its height.
    let fact: String
    let card: Card
    /// "Ask"; `nil` for an image.
    let control: String?

    /// For VoiceOver, in place of the drawing.
    var result: String {
        let setting = control.map { "This Ensemble is set to \($0)." }
        return [setting, asked, rafu, user, fact].compactMap { $0 }.joined(separator: " ")
    }

    init(_ example: SmallEnsembleExample, settings: SmallEnsembleSettings) {
        switch example.scene {
        case .note: self.init(note: example.control)
        case .channel: self.init(channel: example.control, isOn: settings.answersChannel)
        case .trust: self.init(trust: example.control, isOn: settings.trustsAntigravity)
        case .fullAccess:
            self.init(fullAccess: example.control, isOn: settings.allowsFullAccess)
        case .image: self.init(images: settings.images, trusted: settings.trustedHosts)
        }
    }

    private init(
        _ outcome: Outcome, control: CanvasAgentControlMode?, asked: String, rafu: String,
        user: String, fact: String, card: Card
    ) {
        self.outcome = outcome
        self.control = control?.title
        self.asked = asked
        self.rafu = rafu
        self.user = user
        self.fact = fact
        self.card = card
    }

    private init(note control: CanvasAgentControlMode) {
        let call = CanvasAgentToolCall(tool: .noteCreate)
        let asked = "Codex asks to add a note to the board."
        let fact = "You set Agent control in the header of each Ensemble."
        switch CanvasAgentPolicy.decide(mode: control, risk: call.risk) {
        case .deny(let reason):
            self.init(
                .refused(reason), control: control, asked: asked, rafu: Self.refusal(reason),
                user: "Nothing changes.", fact: fact, card: .empty)
        case .ask:
            self.init(
                .asksUser, control: control, asked: asked,
                rafu: "Rafu shows the request and waits for you.",
                user: "You approve or refuse. You can undo an approved change.", fact: fact,
                card: .request)
        case .allow:
            self.init(
                .done, control: control, asked: asked, rafu: "Rafu adds the note at once.",
                user: "You see the new note. You can undo it.", fact: fact, card: .note)
        }
    }

    private init(channel control: CanvasAgentControlMode, isOn: Bool) {
        let answers = CanvasChannelPrompt.mayConfirm(
            mode: control, settingOn: isOn, launchedByRafu: true)
        self.init(
            answers ? .done : .leftToUser, control: control,
            asked: "Rafu starts Claude Code. It asks you to confirm the channel of Rafu.",
            rafu: answers ? "Rafu presses Return one time." : Self.noAnswer(isOn: isOn),
            user: answers
                ? "A notice says that Rafu answered." : "You answer the question in the terminal.",
            fact: "Rafu never answers another question of Claude Code.",
            card: .terminal(.claudeCode, isAnswered: answers))
    }

    private init(trust control: CanvasAgentControlMode, isOn: Bool) {
        func answers(_ control: CanvasAgentControlMode?) -> Bool {
            AntigravityTrustPrompt.mayConfirm(
                settingOn: isOn, launchedByRafu: true, boardMode: control)
        }
        let answersHere = answers(control)
        self.init(
            answersHere ? .done : .leftToUser, control: control,
            asked: "Rafu starts Antigravity. It asks: do you trust this folder?",
            rafu: answersHere
                ? "Rafu presses Return one time: “Yes, I trust this folder”."
                : Self.noAnswer(isOn: isOn),
            user: answersHere
                ? "A notice shows. Antigravity can load hooks, MCP servers and plugins from the folder."
                : "You answer the question in the terminal.",
            // An Agent Terminal tab has no Agent control. The picture must not
            // look safer than it is.
            fact: answers(nil)
                ? "In an Agent Terminal tab, Rafu always answers it for you."
                : "In an Agent Terminal tab, you answer it too.",
            card: .terminal(.antigravity, isAnswered: answersHere))
    }

    private init(fullAccess control: CanvasAgentControlMode, isOn: Bool) {
        let asked = "Claude Code asks to start Codex with full access."
        let fact = "A Codex conversation that has full access keeps it when it resumes."
        switch CanvasAgentFullAccess.decide(mode: control, switchIsOn: isOn) {
        case .deny(let reason):
            self.init(
                .refused(reason), control: control, asked: asked, rafu: Self.refusal(reason),
                user: "Nothing starts.", fact: fact, card: .empty)
        case let decision:
            self.init(
                decision == .ask ? .asksUser : .done, control: control, asked: asked,
                rafu: decision == .ask
                    ? "Rafu asks you each time, also in Allow." : "Rafu starts it at once.",
                user: (decision == .ask ? "If you approve: " : "")
                    + "Codex runs with no approval prompts and no sandbox. The card has a \(CanvasFullAccessBadge.full.text) badge.",
                fact: fact, card: .fullAccess)
        }
    }

    private init(images mode: CanvasRemoteImageMode, trusted: [HostPattern]) {
        func decide(_ host: String, trusted: [HostPattern] = [], consented: Bool = false)
            -> RemoteImageDecision
        {
            RemoteImageDecision.evaluate(
                host: host, mode: mode, patterns: trusted, ensemble: Self.ensemble,
                ensembleConsented: consented)
        }
        let host = Self.sampleHost
        let asked = "A view of an agent has an image from \(host)."
        switch decide(host, trusted: trusted) {
        case .deny(let reason):
            self.init(
                .refused(reason), control: nil, asked: asked, rafu: "Rafu sends no request.",
                user: "The view shows a placeholder.", fact: "No request leaves this Mac.",
                card: .placeholder)
        case .ask:
            // The yes is for the Ensemble, not for this host only.
            let loadsEachHost = decide("host.example.net", consented: true) != .ask
            self.init(
                .asksUser, control: nil, asked: asked,
                rafu: "Rafu asks you one time for this Ensemble.",
                user: loadsEachHost
                    ? "After your yes, images from each public https host load here."
                    : "After your yes, the image loads.",
                fact: "After your yes, this leaves the Mac: a request to the image host.",
                card: .imageQuestion)
        case .allow:
            let loadsEachHost = decide("host.example.net") != .ask
            self.init(
                .done, control: nil, asked: asked,
                rafu: "Rafu loads the image with no question.",
                user: loadsEachHost
                    ? "Each public https host can get a request." : "\(host) is a trusted host.",
                fact: "This leaves the Mac: a request to the image host.", card: .imageLoaded)
        }
    }

    private static let ensemble = CanvasID()

    /// `cdn.example.org`, as the real check of an address gives it.
    static let sampleHost: String = {
        guard case .allowed(let host) = RemoteImageFetchPolicy.classify(sampleImage) else {
            preconditionFailure("The sample image must pass the address check")
        }
        return host
    }()

    private static func refusal(_ reason: String) -> String {
        switch reason {
        case CanvasAgentPolicy.offMessage: "Rafu refuses: Agent control is Off."
        case CanvasAgentFullAccess.switchOffMessage:
            "Rafu refuses: Full access agents are not allowed."
        default: "Rafu refuses."
        }
    }

    private static func noAnswer(isOn: Bool) -> String {
        isOn ? "Rafu does nothing: this Ensemble is not set to Allow." : "Rafu does nothing."
    }

    /// Each description, so that the picture can hold the height of the
    /// tallest one. A picture that changes its height moves the rows below the
    /// pointer, and the preview then goes on and off.
    static let all: [SmallEnsembleDescription] = {
        var all: [SmallEnsembleDescription] = []
        let trusted = HostPattern(kind: .exact, base: sampleHost)
        for scene in SmallEnsembleScene.allCases {
            for control in CanvasAgentControlMode.allCases {
                for isOn in [false, true] {
                    for mode in CanvasRemoteImageMode.allCases {
                        let settings = SmallEnsembleSettings(
                            answersChannel: isOn, trustsAntigravity: isOn, allowsFullAccess: isOn,
                            images: mode, trustedHosts: isOn ? [trusted] : [])
                        let description = SmallEnsembleDescription(
                            SmallEnsembleExample(scene: scene, control: control),
                            settings: settings)
                        if !all.contains(description) { all.append(description) }
                    }
                }
            }
        }
        return all
    }()
}
