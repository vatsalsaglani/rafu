import RafuCore
import SwiftUI

/// The model and the effort of the agent that gets the message, and the button
/// that opens the picker to change them.
struct ChatModelMenu: View {
    let agent: ChatAgentEntry
    let settings: ChatAgentSettings?
    let board: CanvasBoardState
    let session: WorkspaceSession
    var store: ChatAgentSettingsStore = .shared

    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @State private var confirmation: ChatAgentSettingsActions.Confirmation?
    @State private var isPresented = false
    /// A key made the last choice, so its new label does not fade in.
    @State private var wasKeyChange = false
    /// Rises to look again at a state that ends with no sign.
    @State private var lookCount = 0

    private func actions(_ agent: ChatAgentEntry) -> ChatAgentSettingsActions {
        ChatAgentSettingsActions(
            agent: agent, settings: settings, board: board, session: session, store: store)
    }

    var body: some View {
        let _ = lookCount
        let availability = actions(agent).availability()
        let change = store.change(for: agent.id)
        let next = actions(agent).nextStart
        let label = label(change, next)
        let help = help(availability, change, next)
        // The words of a new choice have its speed.
        let speed =
            change == nil && next == nil
            ? ChatAgentSettingsText.current(settings, agent)?.speed : nil
        ChatModelChip(
            title: label, cli: agent.cli, speed: speed, fadesChange: !wasKeyChange
        ) {
            isPresented = true
        }
        .disabled(isDisabled(availability, change))
        .help(help)
        .accessibilityLabel("Model of \(agent.name)")
        .accessibilityValue(ChatAgentSettingsText.withSpeed(label, speed))
        .accessibilityHint(help)
        // Not under `disabled`: a change that waits can be cancelled there.
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            RafuModelPickerPopover(
                content: content(availability, change, next),
                choose: { choose($0, isNextStart: availability == .atNextStart) })
        }
        .onChange(of: label) { wasKeyChange = false }
        .task(id: isPresented) {
            if agent.cli == .codex { await CodexSpeedStore.current.refresh() }
        }
        .task(id: isBrieflyBlocked(availability)) {
            guard isBrieflyBlocked(availability) else { return }
            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(CanvasAgentConfigureReadiness.quietInterval))
                lookCount += 1
            }
        }
        .sheet(item: $confirmation) { confirmation in
            RafuConfirmPopup(
                symbol: "arrow.clockwise", title: confirmation.title,
                message: confirmation.message,
                actions: [
                    .init("Restart", isDestructive: true) {
                        self.confirmation = nil
                        actions(confirmation.agent).apply(confirmation.request)
                    }
                ]
            ) {
                self.confirmation = nil
            }
        }
    }

    // MARK: The picker

    private func content(
        _ availability: ChatAgentSettingsActions.Availability,
        _ change: ChatAgentSettingsStore.Change?, _ next: CanvasAgentConfigureRequest?
    ) -> RafuModelPickerPopover.Content {
        let isNextStart = availability == .atNextStart
        var content = RafuModelPickerPopover.Content(
            headline: headline(availability), tint: style.tint(agent.cli),
            values: Self.values(
                cli: agent.cli, reported: ChatAgentSettingsText.current(settings, agent),
                // The choice that did not run yet, if there is one.
                choice: next ?? change?.request, isNextStart: isNextStart))
        if let change, change.isWaiting {
            content.waiting = .init(title: "Changes to \(change.title)") {
                actions(agent).cancel()
            }
        }
        if isNextStart, next != nil {
            content.actions = [
                .init(title: "Default model") { store.clearNextStart(for: agent.id) }
            ]
        }
        return content
    }

    private func headline(_ availability: ChatAgentSettingsActions.Availability) -> String {
        switch availability {
        case .blocked(let reason, _): reason
        case .atNextStart: "Applies at the next start"
        case .ready, .atTurnEnd:
            ChatAgentSettingsActions.restarts(agent.cli)
                ? "Restarts and keeps the conversation"
                : availability == .atTurnEnd ? "Applies when the turn ends" : "Applies now"
        }
    }

    /// - Parameters:
    ///   - reported: What the conversation says now.
    ///   - choice: What the user chose, while it waits.
    static func values(
        cli: ConductorCLIID, reported: ChatAgentSettings?, choice: CanvasAgentConfigureRequest?,
        isNextStart: Bool, speeds: CodexSpeedCatalog = CodexSpeedStore.current.catalog
    ) -> ModelPickerValues {
        let listed = ModelPickerCatalog.rows(ChatAgentSettingsActions.models(for: cli), for: cli)
        var rows = listed
        for model in [reported?.model, choice?.model].compactMap(\.self) {
            rows = ModelPickerCatalog.adding(
                model, named: ChatAgentSettingsText.modelName(model), to: rows, cli: cli,
                note: "Not in the list", reportedNote: isNextStart ? "Last used:" : "Running as")
        }
        // An unlisted model makes Antigravity quit at its start.
        let disabled = rows.filter { row in
            !listed.contains { $0.id == row.id }
                && (!CanvasAgentConfigurePlan.isValidModel(row.id)
                    || (isNextStart && cli == .antigravity))
        }
        let model = choice?.model ?? reported?.model
        if reported == nil, isNextStart || model == nil {
            rows.insert(
                isNextStart
                    ? .programDefault("Default model")
                    : .programDefault(
                        "Current model", note: "Rafu does not know which one it is yet"),
                at: 0)
        }
        return ModelPickerValues(
            rows: rows, currentModel: model, currentEffort: choice?.effort ?? reported?.effort,
            efforts: isNextStart
                ? ChatAgentSettingsActions.nextStartEfforts(for: cli)
                : ChatAgentSettingsActions.efforts(for: cli),
            isGrouped: cli == .antigravity, disabledRows: Set(disabled.map(\.id)),
            speeds: cli == .codex ? speeds : nil, currentSpeed: choice?.speed ?? reported?.speed)
    }

    /// At the next start, the picker stays open: a choice there costs nothing.
    private func choose(_ choice: ModelPickerChoice, isNextStart: Bool) {
        wasKeyChange = !choice.isPointer
        if !isNextStart { isPresented = false }
        var model: String?
        switch choice.model {
        case .id(let id): model = id
        case .programDefault: if isNextStart { store.clearNextStart(for: agent.id) }
        case .unchanged: break
        }
        guard model != nil || choice.effort != nil || choice.speed != nil else { return }
        let answer = actions(agent).choose(
            model: model, effort: choice.effort, speed: choice.speed)
        if case .needsConfirmation(let new) = answer {
            isPresented = false
            confirmation = new
        }
    }

    // MARK: Words

    private func label(
        _ change: ChatAgentSettingsStore.Change?, _ next: CanvasAgentConfigureRequest?
    ) -> String {
        if change == nil, let next {
            return listedTitle(next.model, next.effort).map {
                [$0, next.speed.map { "\($0.displayName) speed" }].compactMap(\.self)
                    .joined(separator: " · ") + " at next start"
            }
                ?? ChatAgentSettingsText.nextStart(
                    next, choices: ChatAgentSettingsActions.models(for: agent.cli))
        }
        let settings = ChatAgentSettingsText.current(settings, agent)
        let current =
            listedTitle(settings?.model, settings?.effort)
            ?? ChatAgentSettingsText.shown(settings, agent)
        guard let change else { return current ?? "Model" }
        guard change.isWaiting else { return "Changes to \(change.title)…" }
        return (current.map { "\($0) → " } ?? "") + "\(change.title) when the turn ends"
    }

    /// The same words as the row of the picker.
    private func listedTitle(_ model: String?, _ effort: String?) -> String? {
        guard let model else { return nil }
        return ModelPickerCatalog.title(
            of: model, effort: effort,
            in: ModelPickerCatalog.rows(
                ChatAgentSettingsActions.models(for: agent.cli), for: agent.cli))
    }

    private func help(
        _ availability: ChatAgentSettingsActions.Availability,
        _ change: ChatAgentSettingsStore.Change?, _ next: CanvasAgentConfigureRequest?
    ) -> String {
        if let change {
            return change.isWaiting
                ? "Rafu makes this change when the turn of \(agent.name) ends"
                : "Rafu makes the change now"
        }
        let verb =
            ChatAgentSettingsActions.efforts(for: agent.cli).isEmpty
            ? "Change the model of \(agent.name)"
            : agent.cli == .codex
                ? "Change the model, the effort or the speed of \(agent.name)"
                : "Change the model or the effort of \(agent.name)"
        switch availability {
        case .ready: return verb
        case .atTurnEnd: return verb + ". The change runs when the turn ends."
        case .atNextStart:
            return next == nil
                ? verb + ". Rafu uses it at the next start."
                : "Rafu uses this at the next start of \(agent.name). It does not keep the choice when you quit Rafu."
        case .blocked(let reason, _): return reason
        }
    }

    /// A change that waits can always be taken back.
    private func isDisabled(
        _ availability: ChatAgentSettingsActions.Availability,
        _ change: ChatAgentSettingsStore.Change?
    ) -> Bool {
        if let change { return !change.isWaiting }
        if case .blocked = availability { return true }
        return false
    }

    private func isBrieflyBlocked(_ availability: ChatAgentSettingsActions.Availability) -> Bool {
        if case .blocked(_, isBrief: true) = availability { return true }
        return false
    }
}

/// The button of the picker, in the colour of the program.
struct ChatModelChip: View {
    let title: String
    let cli: ConductorCLIID
    var speed: CodexSpeed?
    var fadesChange = true
    let open: () -> Void
    @Environment(\.chatStyle) private var style

    var body: some View {
        let tint = style.tint(cli)
        RafuModelPickerChip(
            title: title, tag: speed.flatMap { $0 == .normal ? nil : $0.displayName }, tint: tint,
            fill: style.fill(tint, ChatStyle.cardFill),
            hoverFill: style.fill(tint, ChatStyle.markFill), lineOpacity: style.isFlat ? 1 : 0.35,
            lineWidth: style.lineWidth, fadesChange: fadesChange, open: open)
    }
}

/// The result of a change, in one line.
struct ChatModelNoticeLine: View {
    let agent: ChatAgentEntry
    let settings: ChatAgentSettings?
    var store: ChatAgentSettingsStore = .shared
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let notice = store.notice(for: agent.id, settings: settings) {
            HStack(spacing: RafuMetrics.space2) {
                if notice.isProblem {
                    ChatTag(text: "Not changed", symbol: "exclamationmark.triangle", tone: .error)
                }
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                Button("Close", systemImage: "xmark") { store.dismissNotice(for: agent.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 9))
                    .help("Close this message")
                    .accessibilityLabel("Close this message")
            }
            .font(.system(size: 12))
            .foregroundStyle(
                notice.isProblem ? theme.palette.textPrimary : theme.palette.textSecondary)
        }
    }
}
