import RafuCore
import SwiftUI

/// Settings ▸ Voice ▸ "Recognition": what hears the user with the engine of this
/// Mac. The text always names the recognition that listens now.
struct VoiceHearingRow: View {
    @Environment(\.rafuTheme) private var theme
    let files: VoiceNemotronFiles
    let speechFiles: VoiceSpeechFiles
    @AppStorage(VoicePreferences.localHearingKey) private var saved = VoiceHearingChoice.automatic
        .rawValue

    var body: some View {
        let choice = VoiceHearingChoice(saved: saved)
        let words = VoiceSettingsPresentation.self
        let text = words.hearing(
            choice, state: files.state, health: files.health,
            isAppleMissing: speechFiles.state.isMissing)
        let offersDownload = words.offersHearingDownload(choice, state: files.state)
        SettingsRow(
            .localHearing, text: text, moreMarks: offersDownload ? [.needsDownload] : [],
            control: {
                SettingsNameMenu(
                    title: SettingsRowID.localHearing.title,
                    items: VoiceHearingChoice.allCases.map {
                        .init(raw: $0.rawValue, title: words.hearingName($0))
                    }, selection: choice.rawValue, hint: "Applies to the next voice session."
                ) { saved = $0 }
            },
            actions: { actions(offersDownload) },
            below: {
                if case .downloading(let part) = files.state {
                    ProgressView(value: part)
                        .accessibilityLabel("Download of Nemotron English")
                        .accessibilityValue(text)
                }
                if offersDownload {
                    HStack(spacing: 4) {
                        MeetingModelLicence(entry: VoiceNemotronFiles.entry)
                        Text("From huggingface.co. Meetings uses the same files.")
                            .font(.rafu(.caption))
                            .foregroundStyle(theme.palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(VoiceNemotronFiles.entry.attribution)
                        .font(.rafu(.caption))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let warning = words.hearingWarning(
                    choice, state: files.state, health: files.health)
                {
                    SettingsWarningLine(text: warning)
                }
            }
        )
        .task { await files.follow() }
    }

    @ViewBuilder
    private func actions(_ offersDownload: Bool) -> some View {
        if case .downloading = files.state {
            RafuIconButton(
                "Cancel the download of Nemotron English", icon: "xmark",
                tooltip: "Cancel the download", size: 24, iconSize: 11
            ) { files.cancelDownload() }
        } else if offersDownload {
            let size = VoiceNemotronFiles.entry.totalSizeText
            Button(files.state?.failure == nil ? "Download" : "Try Again") { files.startDownload() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Download Nemotron English (\(size))")
                .accessibilityLabel("Download Nemotron English, \(size)")
        }
    }
}

nonisolated extension MeetingModelInstallState {
    fileprivate var failure: MeetingModelInstallFailure? {
        if case .failed(let failure) = self { failure } else { nil }
    }
}

nonisolated extension VoiceSettingsPresentation {
    static func hearingName(_ choice: VoiceHearingChoice) -> String {
        switch choice {
        case .automatic: "Automatic"
        case .nemotron: "Nemotron English"
        case .apple: "Apple speech"
        }
    }

    /// - Parameter state: `nil` before Rafu looked for the files.
    static func hearing(
        _ choice: VoiceHearingChoice, state: MeetingModelInstallState?,
        health: VoiceWorkerSession.Health?, isAppleMissing: Bool
    ) -> String {
        let size = VoiceNemotronFiles.entry.totalSizeText
        switch state {
        case .downloading(let part): return "Downloading. \(Int(part * 100))% of \(size)"
        case .verifying: return "Checking the files…"
        case nil where choice.wantsNemotron: return "Rafu looks for the files…"
        default: break
        }
        guard choice.listener(isNemotronInstalled: state?.isInstalled == true) == .apple else {
            if health == .stopped {
                return "Rafu tries Nemotron English again in the next voice session."
            }
            if isAppleMissing {
                return
                    "Nemotron English listens. Speech for English is not installed, so there is no second recognition."
            }
            return health == .preparing
                ? "Nemotron English gets ready. Until then, Apple speech listens."
                : "Nemotron English listens, on this Mac."
        }
        if choice.wantsNemotron {
            return "Apple speech listens until Nemotron English is installed. \(size) download."
        }
        return choice == .apple
            ? "Apple speech listens, on this Mac."
            : "Apple speech listens. Nemotron English is another recognition, also on this Mac."
    }

    static func offersHearingDownload(
        _ choice: VoiceHearingChoice, state: MeetingModelInstallState?
    ) -> Bool {
        guard choice.wantsNemotron, let state else { return false }
        return !state.isInstalled && !state.isBusy
    }

    static func hearingWarning(
        _ choice: VoiceHearingChoice, state: MeetingModelInstallState?,
        health: VoiceWorkerSession.Health?
    ) -> String? {
        guard choice.wantsNemotron else { return nil }
        if let failure = state?.failure { return failure.message }
        return state?.isInstalled == true && health == .stopped
            ? "Nemotron English stopped in the last voice session." : nil
    }
}
