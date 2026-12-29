import SwiftUI

/// What the page knows about the permissions now.
nonisolated struct PermissionPageState: Equatable, Sendable {
    var accessibility = PermissionRowStatus.notAllowed
    var screenRecording = PermissionRowStatus.notAllowed
    /// Screen Recording was turned on while this copy of Rafu ran.
    var needsRestart = false
    var microphone = SystemMicrophoneAccess.notAsked
    /// `nil`: macOS cannot tell, for example before the first answer.
    var notifications: SystemMicrophoneAccess?
}

/// The words and the next step of one permission card, for each state.
nonisolated struct PermissionCardContent: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case giveAccess, repair, restart, askMacOS

        var title: String {
            switch self {
            case .giveAccess: "Give Access…"
            case .repair: "Repair…"
            case .restart: "Restart Rafu…"
            case .askMacOS: "Ask macOS"
            }
        }
    }

    /// Who uses the permission, with the page of its settings.
    struct Use: Equatable, Sendable, Identifiable {
        let text: String
        var page: SettingsPane?

        var id: String { text }
    }

    let symbol: String
    let status: PermissionStatusPresentation
    var text: String?
    let uses: [Use]
    /// The one main button, or `nil` when there is nothing to do.
    var step: Step?
    /// What the permission is for.
    let purpose: String
    /// What the next step does, or what works now.
    let next: String

    static func content(
        _ row: SettingsRowID, state: PermissionPageState
    ) -> PermissionCardContent? {
        switch row {
        case .accessibility:
            managed(.accessibility, status: state.accessibility)
        case .screenRecording:
            managed(
                .screenRecording, status: state.screenRecording, needsRestart: state.needsRestart)
        case .automation:
            PermissionCardContent(
                symbol: "arrow.left.arrow.right",
                status: PermissionGuidePolicy.managedInSystemSettingsPresentation,
                uses: [
                    Use(text: "Agents: control other apps"),
                    Use(text: "Now Playing: Music and Spotify"),
                ], purpose: PermissionGuidePolicy.automationDescription,
                next:
                    "macOS does not tell Rafu the state. macOS asks the first time that a program needs it."
            )
        case .microphonePermission:
            PermissionCardContent(
                symbol: "mic",
                status: PermissionGuidePolicy.microphonePresentation(for: state.microphone),
                text: "Only while you talk or record.",
                uses: [
                    Use(text: "Voice", page: .voice),
                    Use(text: "Meetings: your side", page: .meetings),
                ], step: state.microphone == .notAsked ? .askMacOS : nil,
                purpose: PermissionGuidePolicy.microphoneDescription,
                next: next(
                    state.microphone, allowed: "Rafu uses it only while you talk or record.",
                    asks: "you talk or record"))
        case .systemAudioPermission:
            PermissionCardContent(
                symbol: "speaker.wave.2",
                status: PermissionGuidePolicy.managedInSystemSettingsPresentation,
                uses: [Use(text: "Meetings: the call", page: .meetings)],
                purpose: PermissionGuidePolicy.systemAudioDescription,
                next: "macOS asks the first time that you record a call.")
        case .notificationsPermission:
            PermissionCardContent(
                symbol: "bell",
                status: state.notifications.map(PermissionGuidePolicy.microphonePresentation)
                    ?? PermissionGuidePolicy.managedInSystemSettingsPresentation,
                uses: [Use(text: "Alert when a terminal needs you", page: .notch)],
                step: state.notifications == .notAsked ? .askMacOS : nil,
                purpose:
                    "Used when a terminal needs you, if you chose Notification or Both in Notch & Island.",
                next: next(
                    state.notifications, allowed: "macOS can show the notification.",
                    asks: "a terminal needs you"))
        default: nil
        }
    }

    private static func next(
        _ access: SystemMicrophoneAccess?, allowed: String, asks: String
    ) -> String {
        switch access {
        case .allowed: allowed
        case .notAsked:
            "macOS shows its question one time. Rafu also asks the first time that \(asks)."
        case .denied: "Turn it on in System Settings."
        case nil: "macOS has the state in System Settings."
        }
    }

    private static func managed(
        _ permission: ManagedPermission, status: PermissionRowStatus, needsRestart: Bool = false
    ) -> PermissionCardContent {
        let isScreen = permission == .screenRecording
        let restart = isScreen ? " \(PermissionGuidePolicy.screenRecordingRestartNote)" : ""
        let (step, next): (Step?, String) =
            switch status {
            case .allowed where needsRestart:
                (.restart, "After the restart: agents can take screenshots.")
            case .allowed:
                (nil, "Programs in Rafu terminals can use it now.")
            case .notAllowed:
                (
                    .giveAccess,
                    "Give Access opens a guide beside System Settings. The guide sees when the permission is given."
                        + restart
                )
            case .allowedForOlderCopy:
                (
                    .repair,
                    "macOS has an entry for an older copy of Rafu. The guide shows how to remove it and add this copy."
                        + restart
                )
            }
        return PermissionCardContent(
            symbol: permission.symbolName,
            status: PermissionGuidePolicy.presentation(for: status, needsRestart: needsRestart),
            uses: [
                Use(
                    text: isScreen
                        ? "Agents: screenshots" : "Agents: move the pointer, click and type")
            ], step: step, purpose: permission.purposeText, next: next)
    }
}

/// A titled group of permission cards.
struct PermissionCardGroup<Cards: View>: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    var note: String?
    @ViewBuilder let cards: Cards

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
                .padding(.horizontal, 5)
                .accessibilityAddTraits(.isHeader)
            cards
            if let note {
                Text(note)
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5)
            }
        }
    }
}

/// One permission: its state, who uses it, the risk, and one main button for
/// the next step. `menu` has the rare actions.
struct PermissionCard<MenuItems: View>: View {
    @Environment(\.rafuTheme) private var theme
    @State private var showsNext: Bool
    let row: SettingsRowID
    let content: PermissionCardContent
    var notice: PermissionActionNotice?
    var isWorking = false
    let perform: (PermissionCardContent.Step) -> Void
    let openSystemSettings: () -> Void
    let menu: MenuItems

    init(
        row: SettingsRowID, content: PermissionCardContent, notice: PermissionActionNotice? = nil,
        isWorking: Bool = false, showsNext: Bool = false,
        perform: @escaping (PermissionCardContent.Step) -> Void,
        openSystemSettings: @escaping () -> Void,
        @ViewBuilder menu: () -> MenuItems = { EmptyView() }
    ) {
        self.row = row
        self.content = content
        self.notice = notice
        self.isWorking = isWorking
        _showsNext = State(initialValue: showsNext)
        self.perform = perform
        self.openSystemSettings = openSystemSettings
        self.menu = menu()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    words.rafuFrame(minWidth: 250, idealWidth: 250, maxWidth: .infinity)
                    controls
                }
                VStack(alignment: .trailing, spacing: 6) {
                    words
                    controls
                }
            }
            if isWorking {
                ProgressView("Removing old entry…").controlSize(.small).font(.rafu(11.5))
            }
            if let notice { PermissionNoticeLine(notice: notice) }
            if showsNext { next }
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
        .settingsAnchor(row)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.title)
    }

    private var words: some View {
        HStack(spacing: 10) {
            Image(systemName: content.symbol)
                .font(.rafu(13))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(width: 30, height: 30)
                .background(theme.palette.hover, in: .rect(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                MeetingFlowLayout(spacing: 6, lineSpacing: 3) {
                    Text(row.title)
                        .font(.rafu(13, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                    SettingsMarkView(mark: content.status.mark)
                    // "Restart needed" says it already.
                    ForEach(
                        row.info.marks().filter { $0.tone != .risk && content.step != .restart }
                    ) {
                        SettingsMarkView(mark: $0)
                    }
                }
                if let text = content.text {
                    Text(text).font(.rafu(11.5)).foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                MeetingFlowLayout(spacing: 6, lineSpacing: 3) {
                    ForEach(content.uses) { PermissionUseChip(use: $0) }
                    ForEach(row.info.marks().filter { $0.tone == .risk }) {
                        SettingsMarkView(mark: $0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            if let step = content.step {
                Button(step.title) { perform(step) }
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .accessibilityLabel("\(step.title) \(row.title)")
            }
            RafuIconButton(
                "Open System Settings for \(row.title)", icon: "gearshape",
                tooltip: "Open System Settings at this list", size: 24, iconSize: 13,
                action: openSystemSettings)
            if MenuItems.self != EmptyView.self {
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .rafuFrame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("More actions")
                .accessibilityLabel("More actions for \(row.title)")
            }
            RafuIconButton(
                "What happens next for \(row.title)", icon: "info.circle",
                tooltip: showsNext ? "Hide what happens next" : "What happens next",
                isActive: showsNext, size: 24, iconSize: 13
            ) { showsNext.toggle() }
            .accessibilityValue(showsNext ? "Open" : "Closed")
        }
        .fixedSize()
    }

    private var next: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(content.purpose)
            Text("\(Text("Next:").fontWeight(.semibold)) \(content.next)")
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Who uses the permission. A use with a page of its own goes there.
private struct PermissionUseChip: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let use: PermissionCardContent.Use

    var body: some View {
        if let page = use.page {
            Button {
                PermissionUsePage.open(page)
            } label: {
                chip(symbol: "chevron.right")
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help("Show the settings in \(page.title)")
            .accessibilityHint("Shows the settings in \(page.title)")
        } else {
            chip(symbol: nil)
        }
    }

    private func chip(symbol: String?) -> some View {
        HStack(spacing: 4) {
            Text(use.text).font(.rafu(10.5, weight: .medium)).lineLimit(1)
            if let symbol { Image(systemName: symbol).font(.rafu(8, weight: .semibold)) }
        }
        .foregroundStyle(theme.palette.textPrimary)
        .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
        .background(isHovering ? theme.palette.tabActiveBackground : .clear, in: .capsule)
        .overlay { Capsule().strokeBorder(theme.palette.borderSubtle) }
        .contentShape(Capsule())
    }
}

/// The outcome of an action, with an icon and words.
struct PermissionNoticeLine: View {
    @Environment(\.rafuTheme) private var theme
    let notice: PermissionActionNotice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.isError ? theme.palette.warning : theme.palette.success)
                .accessibilityHidden(true)
            Text(notice.message)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .accessibilityElement(children: .combine)
    }
}
