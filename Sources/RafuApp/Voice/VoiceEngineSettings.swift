import RafuCore
import SwiftUI

/// Settings ▸ Voice ▸ Engine: GPT-Live or speech on this Mac, and the speech
/// files that the second one needs.
struct VoiceEngineSettingsSection: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let engine: VoiceEngineKind
    let isLocalSupported: Bool
    let files: VoiceSpeechFiles
    let nemotron: VoiceNemotronFiles
    let select: (VoiceEngineKind) -> Void

    var body: some View {
        SettingsSection(SettingsRowID.voiceEngine.info.section) {
            SettingsRow(
                .voiceEngine, text: VoiceSettingsPresentation.engine,
                control: { EmptyView() }, actions: { EmptyView() },
                below: {
                    VoiceEngineCards(engine: engine, isLocalSupported: isLocalSupported) {
                        guard $0 != engine else { return }
                        select($0)
                        preview?.changed(.voiceEngine)
                    }
                })
            if engine == .local {
                VoiceHearingRow(files: nemotron, speechFiles: files)
                VoiceSpeechFilesRow(files: files, nemotron: nemotron)
                    .onSettingsPageActive { Task { await files.refresh() } }
            }
        }
    }
}

/// The two engines, as two radio buttons with a picture.
struct VoiceEngineCards: View {
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    let engine: VoiceEngineKind
    let isLocalSupported: Bool
    let select: (VoiceEngineKind) -> Void

    var body: some View {
        let isStacked = !SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale)
        let layout =
            isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout {
            ForEach(VoiceEngineKind.allCases) { kind in
                VoiceEngineCard(
                    description: VoiceEngineDescription(kind, isLocalSupported: isLocalSupported),
                    isSelected: kind == engine
                ) { select(kind) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SettingsRowID.voiceEngine.title)
    }
}

private struct VoiceEngineCard: View {
    @Environment(\.rafuTheme) private var theme
    let description: VoiceEngineDescription
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let isAvailable = description.isAvailable
        let text = isAvailable ? theme.palette.textPrimary : theme.palette.textMuted
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(
                            isSelected ? theme.palette.accent : theme.palette.textMuted)
                    Text(description.title).font(.rafu(13, weight: .semibold))
                        .foregroundStyle(text)
                    Spacer(minLength: 0)
                }
                .font(.rafu(13))
                VoiceEngineDrawing(description: description)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(description.facts) { line($0, color: theme.palette.textSecondary) }
                    if !isAvailable {
                        line(
                            .init(symbol: "lock", text: VoiceEngineDescription.needsSystem),
                            color: theme.palette.textPrimary)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(VoiceEngineCardStyle(isSelected: isSelected))
        .disabled(!isAvailable)
        .settingsPreviewed(
            isSelected || !isAvailable ? nil : .voiceEngine,
            value: .choice(description.kind.rawValue)
        )
        .help(isAvailable ? "" : VoiceEngineDescription.needsSystem)
        .accessibilityLabel(description.title)
        .accessibilityValue(description.spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func line(_ fact: VoiceEngineDescription.Fact, color: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: fact.symbol)
                .foregroundStyle(theme.palette.textMuted)
                .rafuFrame(width: 14, height: 14)
            Text(fact.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .foregroundStyle(color)
    }
}

private struct VoiceEngineCardStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isSelected: isSelected)
    }

    private struct StyleBody: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false
        let configuration: Configuration
        let isSelected: Bool

        var body: some View {
            let palette = theme.palette
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            let isLit = isEnabled && (isHovering || configuration.isPressed)
            configuration.label
                .background(
                    isSelected || !isLit ? palette.editorBackground : palette.hover, in: shape
                )
                .overlay {
                    if isFocused {
                        shape.strokeBorder(palette.focusRing, lineWidth: 2)
                    } else if isSelected {
                        shape.strokeBorder(palette.accent, lineWidth: 1.5)
                    } else {
                        shape.strokeBorder(isLit ? palette.borderStrong : palette.borderSubtle)
                    }
                }
                .contentShape(shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// This Mac, what goes, and OpenAI. The marks are those of the larger picture
/// below: a filled one leaves this Mac, a dashed one stays.
private struct VoiceEngineDrawing: View {
    @Environment(\.rafuTheme) private var theme
    let description: VoiceEngineDescription

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 4) {
                end("desktopcomputer", "This Mac")
                // Both cards keep this line, so that their facts align.
                mark(
                    description.stays ?? .init(symbol: "waveform", text: "Sound stays"), goes: false
                )
                .opacity(description.stays == nil ? 0 : 1)
            }
            VStack(spacing: 4) {
                mark(description.goes, goes: true)
                VoiceEngineArrow()
                    .stroke(
                        goesColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                    )
                    .rafuFrame(height: 8)
            }
            .frame(maxWidth: .infinity)
            end("cloud", "OpenAI")
        }
        .frame(maxWidth: .infinity)
        .opacity(description.isAvailable ? 1 : 0.55)
        .accessibilityHidden(true)
    }

    private var goesColor: Color {
        description.isAvailable ? theme.palette.info : theme.palette.textMuted
    }

    private func end(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.rafu(20))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(height: 24)
            Text(title).font(.rafu(11, weight: .medium))
                .foregroundStyle(theme.palette.textPrimary)
        }
        .fixedSize()
    }

    private func mark(_ fact: VoiceEngineDescription.Fact, goes: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: fact.symbol)
                .foregroundStyle(goes ? goesColor : theme.palette.textMuted)
            Text(fact.text).foregroundStyle(
                goes ? theme.palette.textPrimary : theme.palette.textSecondary)
        }
        .font(.rafu(10.5, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .padding(EdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7))
        .background(goes ? goesColor.opacity(0.14) : .clear, in: .capsule)
        .overlay {
            Capsule().strokeBorder(
                goes ? goesColor.opacity(0.65) : theme.palette.borderStrong,
                style: StrokeStyle(lineWidth: 1, dash: goes ? [] : [3, 3]))
        }
    }
}

private nonisolated struct VoiceEngineArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let head = rect.height / 2
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.move(to: CGPoint(x: rect.maxX - head, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - head, y: rect.maxY))
        }
    }
}

/// The state of the speech files, and the one button that downloads them.
private struct VoiceSpeechFilesRow: View {
    let files: VoiceSpeechFiles
    let nemotron: VoiceNemotronFiles
    @AppStorage(VoicePreferences.localHearingKey) private var hearing = ""

    var body: some View {
        let state = files.state
        let listener = VoiceHearingChoice(saved: hearing)
            .listener(isNemotronInstalled: nemotron.isInstalled)
        let words = VoiceSettingsPresentation.speechFiles(
            state, hasNemotron: listener == .nemotron)
        SettingsRow(
            .speechFiles, text: words, moreMarks: state == .missing ? [.needsDownload] : [],
            control: { control(state) }, actions: { EmptyView() },
            below: {
                if case .downloading(let part) = state {
                    ProgressView(value: part)
                        .accessibilityLabel("Download of speech for English")
                        .accessibilityValue(words)
                }
                if state == .failed {
                    SettingsWarningLine(text: VoiceSettingsPresentation.speechFilesFailed)
                }
            })
    }

    @ViewBuilder
    private func control(_ state: VoiceSpeechFiles.State) -> some View {
        switch state {
        case .checking, .downloading, .unsupported: EmptyView()
        case .installed:
            SettingsMarkView(
                mark: SettingsMark(text: "Installed", symbol: "checkmark.circle", tone: .good))
        case .missing, .failed:
            Button(state == .failed ? "Try Again" : "Download") { files.startDownload() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Download speech for English")
                .accessibilityLabel("Download speech for English")
        case .systemDownloads:
            RafuIconButton(
                "Check the speech files", icon: "arrow.clockwise", tooltip: "Check again", size: 24,
                iconSize: 11
            ) { Task { await files.refresh() } }
        }
    }
}

/// The voice that speaks, of macOS or a natural one, with a button to hear it.
struct VoiceMacVoiceRow: View {
    let voices: VoiceMacVoices
    let natural: VoiceNaturalVoiceFiles
    let samples: VoiceSamplePlayer
    /// `""` is the standard voice.
    @AppStorage(VoicePreferences.localVoiceIDKey) private var saved = ""

    var body: some View {
        let choice = VoiceMacVoiceChoice(
            all: voices.all, standardName: voices.standardName, saved: saved,
            hasNatural: natural.state == .looking ? nil : natural.state.hasFiles)
        SettingsRow(
            .macVoice,
            text: choice.isNatural
                ? VoiceSettingsPresentation.naturalVoiceSpeaks : VoiceSettingsPresentation.macVoice,
            control: {
                SettingsNameMenu(
                    title: SettingsRowID.macVoice.title, items: choice.items,
                    selection: choice.selection, otherTitle: "…",
                    hint: "Applies to the next voice session.",
                    group: choice.natural.isEmpty
                        ? nil : ("Natural voices", choice.natural, "Voices of macOS")
                ) {
                    saved = $0
                    samples.selected(macVoice: $0)
                }
            },
            actions: {
                VoiceSampleButton(
                    samples: samples, isPlaying: samples.playingMacVoice == choice.selection
                ) { samples.toggle(macVoice: choice.selection) }
                .disabled(voices.all == nil && !choice.isNatural)
            }
        )
        .task { await voices.follow() }
    }
}

/// What the menu of the voices shows.
nonisolated struct VoiceMacVoiceChoice: Equatable, Sendable {
    let items: [AppearanceChoiceItem]
    /// The ten natural voices, when their files are on this Mac.
    let natural: [AppearanceChoiceItem]
    /// `""` for the standard voice, also when the saved one is gone.
    let selection: String

    var isNatural: Bool { natural.contains { $0.raw == selection } }

    /// - Parameter hasNatural: `nil` before Rafu looked for the files.
    init(all: [VoiceMacVoice]?, standardName: String?, saved: String, hasNatural: Bool? = false) {
        natural =
            hasNatural == true
            ? VoiceNaturalVoiceCatalog.voices.map {
                .init(
                    raw: VoiceNaturalVoiceCatalog.savedID($0),
                    title: "\($0.name) · \($0.voiceDescription)")
            } : []
        let menu = VoiceMacVoice.menu(all ?? [], saved: saved)
        items =
            [
                .init(
                    raw: "",
                    title: ["Standard", standardName].compactMap { $0 }.joined(separator: " · "))
            ]
            + menu.map { .init(raw: $0.id, title: $0.title) }
        // Before the first read, nobody knows if the voice is there.
        if VoiceNaturalVoiceCatalog.isNatural(savedID: saved) {
            selection = hasNatural == nil || natural.contains { $0.raw == saved } ? saved : ""
        } else {
            selection = all == nil || menu.contains { $0.id == saved } ? saved : ""
        }
    }
}

/// "Stop when I speak".
struct VoiceStopByVoiceRow: View {
    @AppStorage(VoicePreferences.localBargeInKey) private var isOn = false

    var body: some View {
        SettingsSwitchRow(
            .stopByVoice, isOn: $isOn, text: VoiceSettingsPresentation.stopByVoice)
    }
}
