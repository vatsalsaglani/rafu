import RafuCore
import SwiftUI

/// The content when nothing is selected and nothing records: a centred
/// column with the title, one large round record button, and the "Before
/// you start" list with the three facts of the next recording.
struct MeetingsStartView: View {
    let feature: MeetingsFeature
    let commands: MeetingsWindowCommands
    let onDownload: () -> Void
    let microphoneReader: any MeetingsMicrophoneReading

    @State private var microphone: MeetingsMicrophoneSummary?
    @State private var engineLine: MeetingsEngineLine?
    @Environment(\.openSettings) private var openSettings
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        // Centred in both directions; it scrolls only when the window is
        // shorter than the column.
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .center, spacing: RafuMetrics.space5) {
                    VStack(spacing: RafuMetrics.space1) {
                        Text("New recording")
                            .font(.rafu(22, weight: .semibold))
                            .foregroundStyle(theme.palette.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text("Rafu records your microphone and the sound of this Mac.")
                            .font(.rafu(13))
                            .foregroundStyle(theme.palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MeetingsStartRecordingButton(feature: feature, commands: commands)
                    MeetingsStartChecklistCard(
                        rows: MeetingsStartChecklist.rows(
                            microphone: microphone, engineLine: engineLine,
                            canDownload: feature.modelDownloadSheet != nil),
                        perform: perform)
                    Text(
                        "Headphones are best. Rafu uses the Mac microphone when a headset is in call mode."
                    )
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .rafuFrame(maxWidth: 420)
                .padding(RafuMetrics.space5)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .task {
            microphone = await microphoneReader.read()
            engineLine = await loadEngineLine()
        }
    }

    private func perform(_ action: MeetingsStartCheckRow.Action) {
        switch action {
        case .changeMicrophone:
            SettingsPaneRouter.shared.request(.meetings, row: .meetingMicrophone)
            openSettings()
        case .downloadModel:
            onDownload()
        }
    }

    private func loadEngineLine() async -> MeetingsEngineLine {
        var availability: [MeetingTextEngineID: MeetingEngineAvailability] = [:]
        for (id, engine) in feature.textEngines {
            availability[id] = await engine.availability()
        }
        let preference = UserDefaultsMeetingPreferences().speechPreferences().textEngine
        return MeetingsWindowPresentation.engineLine(
            preference: preference, availability: availability)
    }
}

/// The "Before you start" card: one row for the call sound, the microphone
/// and the text engine.
private struct MeetingsStartChecklistCard: View {
    let rows: [MeetingsStartCheckRow]
    let perform: (MeetingsStartCheckRow.Action) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("BEFORE YOU START")
                .font(.rafu(11, weight: .semibold))
                .kerning(0.4)
                .foregroundStyle(theme.palette.textMuted)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, RafuMetrics.space4)
                .padding(.top, RafuMetrics.space3)
                .padding(.bottom, RafuMetrics.space2)
            ForEach(rows) { row in
                if row.id != rows.first?.id {
                    Rectangle()
                        .fill(theme.palette.borderSubtle)
                        .frame(height: RafuMetrics.hairline)
                        .padding(.leading, RafuMetrics.space4 + 28)
                }
                MeetingsStartCheckRowView(row: row, perform: perform)
            }
        }
        .padding(.bottom, RafuMetrics.space1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.palette.cardBackground,
            in: RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .strokeBorder(
                    contrast == .increased
                        ? theme.palette.borderStrong : theme.palette.borderSubtle,
                    lineWidth: RafuMetrics.hairline)
        )
    }
}

/// One row: an icon, the title and the detail, a warning line when the row
/// needs attention, and an optional link button.
private struct MeetingsStartCheckRowView: View {
    let row: MeetingsStartCheckRow
    let perform: (MeetingsStartCheckRow.Action) -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space3) {
            Image(systemName: row.symbol)
                .font(.rafu(13))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(width: 16, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.rafu(13, weight: .medium))
                    .foregroundStyle(theme.palette.textPrimary)
                Text(row.detail)
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = row.note {
                    Label {
                        Text(note)
                            .foregroundStyle(theme.palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.palette.warning)
                    }
                    .font(.rafu(12))
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityLabel)
            if let action = row.action {
                Button(action.title) { perform(action) }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .help(action.help)
            }
        }
        .padding(.horizontal, RafuMetrics.space4)
        .padding(.vertical, RafuMetrics.space3)
    }
}

/// The large round record button with "Start Recording" and the Return key
/// under it. It is not active when a recording cannot start, with the
/// reason as help text and hint. It never starts a second recording. The
/// icon takes the on-accent colour (no red on the accent fill).
private struct MeetingsStartRecordingButton: View {
    let feature: MeetingsFeature
    let commands: MeetingsWindowCommands

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let session = feature.session
        let reason = MeetingsWindowPresentation.recordDisabledReason(
            availability: feature.availability, recorderState: session.recorderState,
            isDriverInstalled: session.isDriverInstalled)
        let isEnabled = reason == nil && session.canStartRecording
        VStack(spacing: RafuMetrics.space3) {
            Button {
                commands.record()
            } label: {
                Image(systemName: "mic.fill")
            }
            .buttonStyle(MeetingsRecordHeroButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!isEnabled)
            .help(reason ?? "Start a new recording (Return)")
            .accessibilityLabel("Start recording")
            .accessibilityHint(reason ?? "Starts a new recording")
            HStack(spacing: RafuMetrics.space2) {
                Text("Start Recording")
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(
                        isEnabled ? theme.palette.textPrimary : theme.palette.textMuted)
                if isEnabled {
                    RafuKeyHint("Return")
                }
            }
            .accessibilityHidden(true)
            if let reason {
                Text(reason)
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The round record button: an accent disc inside a soft accent ring. The
/// ring grows a little under the pointer and the disc gets smaller while
/// pressed; with Reduce Motion nothing moves. No shadow and no blur.
private struct MeetingsRecordHeroButtonStyle: ButtonStyle {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    static let ringSize: CGFloat = 92
    static let discSize: CGFloat = 68

    func makeBody(configuration: Configuration) -> some View {
        MeetingsRecordHeroButtonBody(
            label: configuration.label, isPressed: configuration.isPressed, isEnabled: isEnabled,
            reduceMotion: reduceMotion, strongBorder: contrast == .increased, theme: theme)
    }
}

private struct MeetingsRecordHeroButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let isEnabled: Bool
    let reduceMotion: Bool
    let strongBorder: Bool
    let theme: RafuTheme

    @State private var isHovering = false

    var body: some View {
        let ring = MeetingsRecordHeroButtonStyle.ringSize
        let disc = MeetingsRecordHeroButtonStyle.discSize
        ZStack {
            Circle()
                .fill(isEnabled ? theme.palette.accentSoft : theme.palette.chipBackground)
                .frame(width: ring, height: ring)
                .scaleEffect(isHovering && isEnabled && !reduceMotion ? 1.06 : 1)
            Circle()
                .fill(fill)
                .frame(width: disc, height: disc)
                .scaleEffect(isPressed && !reduceMotion ? 0.95 : 1)
            if strongBorder {
                Circle()
                    .strokeBorder(theme.palette.borderStrong, lineWidth: 1)
                    .frame(width: disc, height: disc)
            }
            label
                .font(.rafu(26, weight: .medium))
                .foregroundStyle(isEnabled ? theme.palette.onAccent : theme.palette.textMuted)
        }
        .frame(width: ring, height: ring)
        .contentShape(Circle())
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : RafuMotion.hoverIn, value: isHovering)
        .animation(reduceMotion ? nil : RafuMotion.pressRelease, value: isPressed)
    }

    private var fill: Color {
        guard isEnabled else { return theme.palette.chipBackground }
        return isHovering || isPressed ? theme.palette.accentHover : theme.palette.accent
    }
}
