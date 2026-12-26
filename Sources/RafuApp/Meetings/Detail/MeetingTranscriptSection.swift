import AppKit
import RafuCore
import SwiftUI

/// The pinned bar over the transcript: "TRANSCRIPT", the search field, the
/// match count with up and down, and the repeated-lines menu.
struct MeetingTranscriptBar: View {
    @Bindable var model: MeetingDetailModel
    /// Goes up when Command-F asks for the search field.
    let focusRequest: Int

    @Environment(\.rafuTheme) private var theme
    @FocusState private var searchFocused: Bool

    private struct SearchKey: Equatable {
        var query: String
        var showsRepeated: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            HStack(spacing: RafuMetrics.space2) {
                MeetingSectionLabel(title: "TRANSCRIPT")
                Spacer(minLength: RafuMetrics.space2)
                searchField
                if !model.searchQuery.isEmpty {
                    matchControls
                }
                repeatedMenu
            }
            if model.searchHitLimit, !model.searchQuery.isEmpty {
                Text(MeetingDetailPresentation.searchLimitNote)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .frame(maxWidth: MeetingNotesColumn.textColumnWidth, alignment: .leading)
        .padding(.horizontal, RafuMetrics.space5)
        .padding(.vertical, RafuMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rafuDeckFill(theme.palette.editorBackground, .deck)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
        }
        .onChange(of: focusRequest) { searchFocused = true }
        .task(
            id: SearchKey(
                query: model.searchQuery, showsRepeated: model.showsRepeated)
        ) {
            // A short pause, so the search runs once the user stops typing.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await model.runSearch()
        }
    }

    private var searchField: some View {
        HStack(spacing: RafuMetrics.space1) {
            Image(systemName: "magnifyingglass")
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textMuted)
                .accessibilityHidden(true)
            TextField("Search the transcript", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .font(.rafu(12))
                .focused($searchFocused)
                .onSubmit { model.nextMatch() }
                .onKeyPress(.escape) {
                    guard !model.searchQuery.isEmpty else { return .ignored }
                    model.searchQuery = ""
                    return .handled
                }
                .accessibilityLabel("Search the transcript")
        }
        .rafuField(isFocused: searchFocused)
        .rafuFrame(maxWidth: 220)
    }

    private var matchControls: some View {
        HStack(spacing: 2) {
            Text(
                MeetingDetailPresentation.searchCountText(
                    current: model.searchIndex, total: model.searchMatches.count)
            )
            .font(.rafu(11).monospacedDigit())
            .foregroundStyle(theme.palette.textMuted)
            .fixedSize()
            Button("Previous Match", systemImage: "chevron.up") { model.previousMatch() }
                .buttonStyle(RafuIconButtonStyle(size: 22, iconSize: 10))
                .labelStyle(.iconOnly)
                .disabled(model.searchMatches.isEmpty)
                .help("Previous match")
            Button("Next Match", systemImage: "chevron.down") { model.nextMatch() }
                .buttonStyle(RafuIconButtonStyle(size: 22, iconSize: 10))
                .labelStyle(.iconOnly)
                .disabled(model.searchMatches.isEmpty)
                .help("Next match (Return)")
        }
    }

    @ViewBuilder
    private var repeatedMenu: some View {
        if let count = model.overview?.repeatedCount, count > 0 {
            Menu {
                Toggle(
                    MeetingDetailPresentation.repeatedToggleTitle(count: count),
                    isOn: $model.showsRepeated)
            } label: {
                Label("Transcript Options", systemImage: "line.3.horizontal.decrease")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .buttonStyle(RafuIconButtonStyle(isActive: model.showsRepeated, size: 22, iconSize: 11))
            .menuIndicator(.hidden)
            .fixedSize()
            .help(MeetingDetailPresentation.repeatedHelp)
            .accessibilityLabel("Transcript options")
        }
    }
}

/// The transcript rows: one group for each run of one speaker, the "Load
/// more" button, and the empty text.
struct MeetingTranscriptSection: View {
    let model: MeetingDetailModel

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let groups = model.groups
        let badges = model.badges
        let matches = Set(model.searchMatches)
        VStack(alignment: .leading, spacing: RafuMetrics.space5) {
            if model.isReady, groups.isEmpty, !model.hasMoreTurns {
                MeetingTranscriptEmptyNote()
            }
            ForEach(groups) { group in
                MeetingTurnGroupView(
                    model: model, group: group,
                    badge: badges[group.speaker] ?? model.badge(for: group.speaker),
                    matches: matches
                )
                .id(group.id)
            }
            if model.hasMoreTurns {
                Button("Load More") { Task { await model.loadMoreTurns() } }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .frame(maxWidth: .infinity)
                    .help("Show the next lines of the transcript")
            }
        }
        .padding(.top, RafuMetrics.space4)
    }
}

/// A ready meeting with no line: a quiet note in place of the transcript.
private struct MeetingTranscriptEmptyNote: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label {
            Text("This meeting has no text.")
                .foregroundStyle(theme.palette.textSecondary)
        } icon: {
            Image(systemName: "text.badge.xmark")
                .foregroundStyle(theme.palette.textMuted)
        }
        .font(.rafu(13))
    }
}

/// One group, like a paragraph of a document: the speaker's avatar in the
/// margin, the name and the start time, then the lines. The name and the
/// avatar open the rename popover.
struct MeetingTurnGroupView: View {
    let model: MeetingDetailModel
    let group: MeetingTurnGroup
    let badge: MeetingSpeakerBadge
    let matches: Set<MeetingTurnID>

    @Environment(\.rafuTheme) private var theme
    @State private var isRenaming = false

    static let avatarSize: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            MeetingSpeakerAvatar(badge: badge, size: Self.avatarSize)
                .contentShape(Circle())
                .onTapGesture { isRenaming = true }
                .help(renameHelp)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                    Button {
                        isRenaming = true
                    } label: {
                        Text(badge.name)
                            .font(.rafu(13, weight: .semibold))
                            .foregroundStyle(MeetingSpeakerInk.color(badge.tone, theme: theme))
                    }
                    .buttonStyle(.plain)
                    .help(renameHelp)
                    .accessibilityLabel("\(badge.name). Rename")
                    .popover(isPresented: $isRenaming, arrowEdge: .bottom) {
                        MeetingSpeakerRenamePopover(model: model, label: group.speaker) {
                            isRenaming = false
                        }
                    }
                    Text(MeetingsFormat.clock(group.start))
                        .font(.rafu(11).monospacedDigit())
                        .foregroundStyle(theme.palette.textMuted)
                        .accessibilityLabel(MeetingsFormat.spokenDuration(group.start))
                }
                .padding(.leading, MeetingTurnLine.leadingInset)
                // The avatar is 28 pt; the name row sits on its middle.
                .rafuFrame(minHeight: Self.avatarSize, alignment: .center)
                ForEach(group.turns) { turn in
                    MeetingTurnLine(
                        turn: turn,
                        query: matches.contains(turn.id) ? model.searchQuery : nil,
                        isMarked: model.highlightedTurn == turn.id
                            || model.currentSearchMatch == turn.id,
                        onRename: { isRenaming = true })
                }
            }
        }
    }

    private var renameHelp: String {
        badge.isUnnamed ? "Give \(badge.name) a name" : "Rename \(badge.name)"
    }
}

/// One line: the text (14 pt, line spacing 5), the time in the right
/// margin while the pointer is on the line, the "Repeated" chip, the search
/// marks, and the mark of the current line (a fill and a 2 pt accent bar).
private struct MeetingTurnLine: View {
    let turn: MeetingTurn
    /// The search query when this line matches it.
    let query: String?
    let isMarked: Bool
    let onRename: () -> Void

    /// The room for the accent bar of a marked line.
    static let leadingInset: CGFloat = 8
    static let timeWidth: CGFloat = 48

    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
            VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                Text(attributedText)
                    .font(.rafu(14))
                    .lineSpacing(5)
                    .foregroundStyle(
                        turn.isEcho ? theme.palette.textSecondary : theme.palette.textPrimary
                    )
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if turn.isEcho {
                    RafuChip(text: "Repeated")
                        .help(MeetingDetailPresentation.repeatedHelp)
                }
            }
            Text(MeetingsFormat.clock(turn.start))
                .font(.rafu(11).monospacedDigit())
                .foregroundStyle(theme.palette.textMuted)
                .opacity(isHovering || isMarked ? 1 : 0)
                .rafuFrame(width: Self.timeWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.leading, Self.leadingInset)
        .padding(.vertical, 3)
        .background(alignment: .leading) {
            if isMarked {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseSelection)
                        .fill(theme.palette.lineHighlight)
                    Rectangle().fill(theme.palette.accent).frame(width: 2)
                }
                .accessibilityHidden(true)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(turn.text, forType: .string)
            }
            Button("Rename Speaker…", action: onRename)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(MeetingsFormat.spokenDuration(turn.start)). \(turn.isEcho ? "Repeated. " : "")\(turn.text)"
        )
    }

    /// The text with each match of the query on the soft accent.
    private var attributedText: AttributedString {
        var result = AttributedString(turn.text)
        guard let query else { return result }
        for range in MeetingDetailPresentation.matchRanges(of: query, in: turn.text) {
            guard let attributed = Range(range, in: result) else { continue }
            result[attributed].backgroundColor = theme.palette.accentSoft
        }
        return result
    }
}
