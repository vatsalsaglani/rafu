import RafuCore
import SwiftUI

/// Settings ▸ Voice ▸ "Natural voice": the files of Supertonic 3, their size
/// and their licence.
struct VoiceNaturalVoiceRow: View {
    let files: VoiceNaturalVoiceFiles
    let samples: VoiceSamplePlayer
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case download, licence, remove
        var id: String { rawValue }
    }

    var body: some View {
        let state = files.state
        let text = VoiceSettingsPresentation.naturalVoice(state, health: files.health)
        SettingsRow(
            .naturalVoice, text: text,
            moreMarks: state == .notInstalled ? [.needsDownload] : [],
            control: { control(state) },
            actions: { actions(state) },
            below: {
                if case .downloading(let part) = state {
                    ProgressView(value: part)
                        .accessibilityLabel("Download of the natural voice")
                        .accessibilityValue(text)
                }
                if case .failed(let failure) = state {
                    SettingsWarningLine(text: failure.message)
                }
                if state == .installed, files.health == .stopped {
                    SettingsWarningLine(text: VoiceSettingsPresentation.naturalVoiceStopped)
                }
            }
        )
        .onSettingsPageActive { Task { await files.refresh() } }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .download:
                VoiceNaturalVoiceLicencePopup(
                    agree: {
                        self.sheet = nil
                        files.startDownload()
                    }, close: { self.sheet = nil })
            case .licence:
                VoiceNaturalVoiceLicencePopup(agree: nil) { self.sheet = nil }
            case .remove:
                RafuConfirmPopup(
                    symbol: "trash", title: "Remove the natural voice?",
                    message: VoiceSettingsPresentation.removeNaturalVoice,
                    actions: [
                        .init("Remove", isDestructive: true) {
                            self.sheet = nil
                            samples.stop()
                            Task { await files.remove() }
                        }
                    ]
                ) { self.sheet = nil }
            }
        }
    }

    @ViewBuilder
    private func control(_ state: VoiceNaturalVoiceFiles.State) -> some View {
        switch state {
        case .looking: EmptyView()
        case .notInstalled, .failed:
            Button(state == .notInstalled ? "Download…" : "Try Again…") { sheet = .download }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Shows the size and the licence first")
                .accessibilityLabel("Download the natural voice")
        case .downloading:
            RafuIconButton(
                "Cancel the download", icon: "xmark", tooltip: "Cancel the download", size: 24,
                iconSize: 11
            ) { files.cancelDownload() }
        case .checking, .preparing:
            ProgressView().controlSize(.small).accessibilityLabel(
                VoiceSettingsPresentation.naturalVoice(state, health: nil))
        case .installed:
            SettingsMarkView(
                mark: SettingsMark(text: "Installed", symbol: "checkmark.circle", tone: .good))
        }
    }

    @ViewBuilder
    private func actions(_ state: VoiceNaturalVoiceFiles.State) -> some View {
        if state == .installed {
            let isInUse = samples.block == .voiceSession
            RafuIconButton(
                "Read the licence of the natural voice", icon: "doc.text",
                tooltip: "Read the licence", size: 24, iconSize: 11
            ) { sheet = .licence }
            RafuIconButton(
                "Remove the natural voice", icon: "trash",
                tooltip: isInUse
                    ? VoiceSettingsPresentation.naturalVoiceInUse
                    : "Remove the files from this Mac", size: 24, iconSize: 11
            ) { sheet = .remove }
            .disabled(isInUse)
            .accessibilityHint(isInUse ? VoiceSettingsPresentation.naturalVoiceInUse : "")
        }
    }
}

/// "Sound effects": only a natural voice has them.
struct VoiceSoundEffectsRow: View {
    let files: VoiceNaturalVoiceFiles
    @AppStorage(VoicePreferences.localSoundEffectsKey) private var isOn = true
    @AppStorage(VoicePreferences.localVoiceIDKey) private var saved = ""

    var body: some View {
        let isNatural =
            files.state.hasFiles && VoiceNaturalVoiceCatalog.voice(savedID: saved) != nil
        SettingsSwitchRow(
            .soundEffects, isOn: $isOn, text: VoiceSettingsPresentation.soundEffects,
            reason: isNatural || files.state == .looking
                ? nil : VoiceSettingsPresentation.needsNaturalVoice)
    }
}

/// What the user agrees to before the download. The whole licence is one click
/// away and needs no network.
struct VoiceNaturalVoiceLicencePopup: View {
    @Environment(\.rafuTheme) private var theme
    /// `nil`: only to read it again.
    let agree: (() -> Void)?
    let close: () -> Void
    @State var showsAll = false
    @State private var licence = ""

    var body: some View {
        let words = VoiceSettingsPresentation.self
        VStack(alignment: .leading, spacing: 0) {
            RafuPopupHeader(
                symbol: "waveform",
                title: agree == nil
                    ? "Licence of the natural voice" : "Download the natural voice?",
                subtitle: words.naturalVoiceSource
            ) { EmptyView() }
            VStack(alignment: .leading, spacing: 10) {
                if agree != nil {
                    line("arrow.down.circle", words.naturalVoiceDownload)
                    line("desktopcomputer", words.naturalVoiceStays)
                }
                HStack(spacing: 6) {
                    Image(systemName: "doc.text").foregroundStyle(theme.palette.textMuted)
                        .rafuFrame(width: 16)
                        .accessibilityHidden(true)
                    Text("Licence: \(VoiceNaturalVoiceCatalog.licenseName)")
                        .foregroundStyle(theme.palette.textPrimary)
                    Spacer(minLength: 8)
                    Button(showsAll ? "Show the Short List" : "Show the Full Licence") {
                        showsAll.toggle()
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                }
                if showsAll { fullLicence } else { shortList }
            }
            .font(.rafu(12.5))
            .padding(16)
            RafuPopupFooter {
                Button(agree == nil ? "Close" : "Cancel", action: close)
                    .buttonStyle(RafuSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                if let agree {
                    Button("Agree and Download", action: agree)
                        .buttonStyle(RafuProminentButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .rafuFrame(width: 500, alignment: .top)
        .rafuPopupSurface(.sheet)
        .onExitCommand(perform: close)
        .task { licence = await VoiceNaturalVoiceLicence.text() }
    }

    private var shortList: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("You agree not to use this voice:")
                .foregroundStyle(theme.palette.textPrimary)
                .fontWeight(.medium)
            ForEach(VoiceSettingsPresentation.naturalVoiceRules, id: \.self) { rule in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").accessibilityHidden(true)
                    Text(rule).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .foregroundStyle(theme.palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(theme.palette.hover, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private var fullLicence: some View {
        ScrollView {
            Text(licence)
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textSecondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .rafuFrame(height: 260)
        .background(theme.palette.hover, in: .rect(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("The full licence")
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(theme.palette.textMuted)
                .rafuFrame(width: 16)
                .accessibilityHidden(true)
            Text(text).foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

nonisolated extension VoiceSettingsPresentation {
    static func naturalVoice(
        _ state: VoiceNaturalVoiceFiles.State, health: VoiceNaturalSpeaker.Health?
    ) -> String {
        let size = VoiceNaturalVoiceCatalog.totalSizeText
        return switch state {
        case .looking: "Rafu looks for the files…"
        case .notInstalled, .failed:
            "Sounds more like a person, with ten voices to select. Made on this Mac. \(size) download."
        case .downloading(let part): "Downloading. \(Int(part * 100))% of \(size)"
        case .checking: "Checking the files…"
        case .preparing: "Preparing the voice. This can take a minute the first time."
        case .installed:
            health == .preparing
                ? "Preparing the voice. Until then, the voice of macOS speaks."
                : "Ten voices to select above. The files take \(size)."
        }
    }

    static let naturalVoiceStopped = "The natural voice stopped. Rafu used the voice of macOS."
    static let soundEffects =
        "Lets the voice laugh, sigh or breathe, and make a short sound while it thinks."
    static let needsNaturalVoice = "Select a natural voice first."
    static let naturalVoiceInUse = "End the voice session first."
    static let removeNaturalVoice =
        "Rafu deletes \(VoiceNaturalVoiceCatalog.totalSizeText) from this Mac and speaks with a voice of macOS. You can download it again."
    static let naturalVoiceSource =
        "\(VoiceNaturalVoiceCatalog.displayName) by Supertone Inc. Core ML files by Fluid Inference."
    static let naturalVoiceDownload =
        "\(VoiceNaturalVoiceCatalog.totalSizeText) from huggingface.co, only this one time."
    static let naturalVoiceStays = "After that, the voice works on this Mac and sends nothing."

    /// Attachment A of the licence, in short. All 13 points are here.
    static let naturalVoiceRules = [
        "against a law",
        "to harm or exploit children, or people who are vulnerable",
        "to spread false information, or personal data, that harms someone",
        "for published content that does not say that a machine made it",
        "to defame or harass someone, or to imitate a person without consent",
        "for automatic decisions that harm the legal rights of a person",
        "to discriminate against people or groups",
        "for medical advice, or to explain medical results",
        "for justice, law enforcement, immigration or asylum",
    ]
}
