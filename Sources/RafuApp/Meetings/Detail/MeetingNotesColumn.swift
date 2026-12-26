import RafuCore
import SwiftUI

/// The Notes column: the people row, the summary block, and the
/// transcript under its pinned bar. The text column is at most 680 pt
/// wide and leading aligned.
struct MeetingNotesColumn: View {
    @Bindable var model: MeetingDetailModel
    let summary: MeetingSummaryContext
    /// Goes up when Command-F asks for the transcript search field.
    let searchFocusRequest: Int

    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let textColumnWidth: CGFloat = 680

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    VStack(alignment: .leading, spacing: RafuMetrics.space5) {
                        // The people come first: their pills are the legend
                        // of the conversation map above.
                        MeetingSpeakerStrip(model: model)
                        MeetingSummaryBlock(model: model, context: summary)
                    }
                    .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
                    .padding(.horizontal, RafuMetrics.space5)
                    .padding(.top, RafuMetrics.space5)
                    .padding(.bottom, RafuMetrics.space4)
                    Section {
                        MeetingTranscriptSection(model: model)
                            .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
                            .padding(.horizontal, RafuMetrics.space5)
                            .padding(.bottom, RafuMetrics.space5)
                    } header: {
                        MeetingTranscriptBar(model: model, focusRequest: searchFocusRequest)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.revealRequest) { scrollToTarget(proxy) }
            .onAppear { scrollToTarget(proxy) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: model.highlightedTurn) {
            guard model.highlightedTurn != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            model.highlightedTurn = nil
        }
    }

    /// Scrolls to the group of the turn that a citation or a search asked
    /// for. With Reduce Motion it jumps.
    private func scrollToTarget(_ proxy: ScrollViewProxy) {
        guard let target = model.revealTarget,
            let group = model.groupID(containing: target)
        else { return }
        model.revealTarget = nil
        if reduceMotion {
            proxy.scrollTo(group, anchor: .center)
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(group, anchor: .center) }
        }
    }
}

/// What the summary block needs from the session: the state, the agent
/// that writes it, and the actions.
struct MeetingSummaryContext {
    var state: MeetingSummaryState
    var writingCLI: MeetingAgentCLI
    var make: () -> Void
    var cancel: () -> Void
}

/// A small upper-case label over a part of the Notes column: "SUMMARY",
/// "PEOPLE", "TRANSCRIPT".
struct MeetingSectionLabel: View {
    let title: String

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(title)
            .font(.rafu(11, weight: .semibold))
            .kerning(0.4)
            .foregroundStyle(theme.palette.textMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - People

/// The people of the meeting: a wrapped row of pills (avatar, name, talk
/// share) and "Suggest names". A pill opens the rename popover. A speaker
/// with no name has a dashed avatar.
struct MeetingSpeakerStrip: View {
    let model: MeetingDetailModel

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let overview = model.overview, !overview.shownSpeakers.isEmpty {
            let badges = model.badges
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                MeetingSectionLabel(title: "PEOPLE")
                MeetingFlowLayout(spacing: RafuMetrics.space2) {
                    ForEach(overview.shownSpeakers) { speaker in
                        MeetingSpeakerPill(
                            model: model, speaker: speaker,
                            badge: badges[speaker.speaker] ?? model.badge(for: speaker.speaker))
                    }
                    if model.canAsk, !model.namesToCheck.isEmpty {
                        Button {
                            model.requestNameSuggestions()
                        } label: {
                            Label("Suggest names", systemImage: "sparkles")
                        }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .disabled(model.suggestState.isRunning)
                        .help(
                            "Ask \(model.agent.displayName) for names. Nothing changes until you accept a name."
                        )
                    }
                }
                suggestionState
                if !model.suggestions.isEmpty {
                    MeetingNameSuggestionList(model: model, badges: badges)
                }
                if let error = model.renameError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textPrimary)
                }
            }
        }
    }

    @ViewBuilder
    private var suggestionState: some View {
        switch model.suggestState {
        case .running(let cli):
            HStack(spacing: RafuMetrics.space2) {
                MeetingWorkingDots()
                Text(MeetingDetailPresentation.runningText(cli: cli))
                    .foregroundStyle(theme.palette.textSecondary)
                Button("Cancel") { model.cancelSuggestions() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
            .font(.rafu(12))
        case .failed(let message):
            Label {
                Text(message).foregroundStyle(theme.palette.textPrimary)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.palette.warning)
            }
            .font(.rafu(12))
        case .busy:
            Text(MeetingAgentError.busy.message)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
        case .idle:
            if case .noNamesFound(let cli) = model.suggestOutcome {
                HStack(spacing: RafuMetrics.space2) {
                    Text(MeetingDetailPresentation.noNamesText(cli: cli))
                        .foregroundStyle(theme.palette.textSecondary)
                    Button("Dismiss") { model.dismissSuggestOutcome() }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                }
                .font(.rafu(12))
            }
        }
    }

}

/// One speaker pill: the avatar, "Shilpa" and "57%". It opens the rename
/// popover.
private struct MeetingSpeakerPill: View {
    let model: MeetingDetailModel
    let speaker: MeetingSpeakerStats
    let badge: MeetingSpeakerBadge

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isRenaming = false
    @State private var isHovering = false

    var body: some View {
        Button {
            isRenaming = true
        } label: {
            HStack(spacing: RafuMetrics.space2) {
                MeetingSpeakerAvatar(badge: badge, size: 22)
                Text(badge.name)
                    .font(.rafu(12, weight: .medium))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                Text(MeetingDetailPresentation.shareText(speaker.share))
                    .font(.rafu(11).monospacedDigit())
                    .foregroundStyle(theme.palette.textMuted)
            }
            .padding(.leading, 3)
            .padding(.trailing, RafuMetrics.space3)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(isHovering ? theme.palette.hover : theme.palette.chipBackground)
            )
            .overlay(
                // The circular style: a stroked capsule of the default
                // (continuous) style draws a small mark at each end.
                Capsule(style: .circular).strokeBorder(
                    contrast == .increased
                        ? theme.palette.borderStrong : theme.palette.borderSubtle,
                    lineWidth: RafuMetrics.hairline)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(badge.isUnnamed ? "Give \(badge.name) a name" : "Rename \(badge.name)")
        .accessibilityLabel(
            MeetingDetailPresentation.speakerAccessibilityLabel(
                name: badge.name, share: speaker.share)
        )
        .popover(isPresented: $isRenaming, arrowEdge: .bottom) {
            MeetingSpeakerRenamePopover(model: model, label: speaker.speaker) {
                isRenaming = false
            }
        }
    }
}

/// The rename popover: the avatar, "Name for Speaker 1", the field, the
/// name that the agent suggested (one click puts it in the field), Save
/// and Cancel. An empty name clears the name.
struct MeetingSpeakerRenamePopover: View {
    let model: MeetingDetailModel
    let label: MeetingSpeakerLabel
    let onClose: () -> Void

    @Environment(\.rafuTheme) private var theme
    @State private var text = ""
    @State private var isSaving = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let defaultName = MeetingSpeakerNames.defaultName(for: label)
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            HStack(spacing: RafuMetrics.space2) {
                MeetingSpeakerAvatar(badge: model.badge(for: label), size: 28)
                Text("Name for \(defaultName)")
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
            }
            TextField("Name", text: $text)
                .textFieldStyle(.plain)
                .rafuField(isFocused: fieldFocused)
                .focused($fieldFocused)
                .onSubmit(save)
                .onChange(of: text) { _, newValue in
                    if newValue.count > MeetingSpeakerNames.maximumNameLength {
                        text = String(newValue.prefix(MeetingSpeakerNames.maximumNameLength))
                    }
                }
                .accessibilityLabel("Name for \(defaultName)")
            if let suggested = model.suggestions.first(where: { $0.label == label })?.name,
                suggested != text
            {
                Button {
                    text = suggested
                } label: {
                    Label("Use “\(suggested)”", systemImage: "sparkles")
                        .lineLimit(1)
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Put the suggested name in the field. Save keeps it.")
            }
            if let error = model.renameError {
                Text(error)
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            HStack(spacing: RafuMetrics.space2) {
                Text("An empty name clears it.")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
                Spacer()
                Button("Cancel", action: onClose)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving)
            }
        }
        .padding(RafuMetrics.space4)
        .frame(width: 320)
        .onAppear {
            text = model.names.name(for: label) ?? ""
            fieldFocused = true
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            let saved = await model.rename(label, to: text)
            isSaving = false
            if saved { onClose() }
        }
    }
}

/// The names that the agent suggested, as a small card: one row for each
/// name, and "Accept All" for two or more. Nothing changes until the user
/// accepts.
private struct MeetingNameSuggestionList: View {
    let model: MeetingDetailModel
    let badges: [MeetingSpeakerLabel: MeetingSpeakerBadge]

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                Text("Suggested names")
                    .font(.rafu(12, weight: .semibold))
                    .foregroundStyle(theme.palette.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: RafuMetrics.space2)
                if model.suggestions.count > 1 {
                    Button("Accept All") { Task { await model.acceptAllSuggestions() } }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help("Accept each suggested name")
                }
            }
            ForEach(model.suggestions, id: \.label) { suggestion in
                MeetingNameSuggestionRow(
                    suggestion: suggestion, model: model,
                    badge: badges[suggestion.label] ?? model.badge(for: suggestion.label))
            }
        }
        .padding(RafuMetrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.palette.cardBackground,
            in: RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                .strokeBorder(
                    contrast == .increased
                        ? theme.palette.borderStrong : theme.palette.borderSubtle,
                    lineWidth: RafuMetrics.hairline)
        )
    }
}

/// The avatar, "Speaker 1 → Priya", Accept and Dismiss.
struct MeetingNameSuggestionRow: View {
    let suggestion: MeetingSpeakerNameSuggestion
    let model: MeetingDetailModel
    let badge: MeetingSpeakerBadge

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            MeetingSpeakerAvatar(badge: badge, size: 20)
            Text(badge.name)
                .foregroundStyle(theme.palette.textSecondary)
                .lineLimit(1)
            Image(systemName: "arrow.right")
                .font(.rafu(9, weight: .semibold))
                .foregroundStyle(theme.palette.textMuted)
                .accessibilityHidden(true)
            Text(suggestion.name)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: RafuMetrics.space2)
            Button("Accept") { Task { await model.accept(suggestion) } }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .accessibilityLabel("Accept \(suggestion.name) for \(badge.name)")
            Button("Dismiss") { model.dismiss(suggestion) }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .accessibilityLabel("Dismiss \(suggestion.name) for \(badge.name)")
        }
        .font(.rafu(12))
        .accessibilityElement(children: .contain)
    }
}

/// Three small dots that show an agent at work. One dot after the other is
/// bright; with Reduce Motion they stand still.
struct MeetingWorkingDots: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            dots(phase: nil)
        } else {
            TimelineView(.periodic(from: .now, by: 0.3)) { context in
                dots(phase: Int(context.date.timeIntervalSinceReferenceDate / 0.3) % 3)
            }
        }
    }

    private func dots(phase: Int?) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(theme.palette.textSecondary)
                    .frame(width: 4, height: 4)
                    .opacity(phase == nil || phase == index ? 1 : 0.35)
            }
        }
        .accessibilityHidden(true)
    }
}
