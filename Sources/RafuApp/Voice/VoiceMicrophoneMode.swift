import AVFoundation
import SwiftUI

/// The microphone mode that the user selected in Control Centre. Only macOS can
/// change it, and only for an app that uses its voice processing.
enum VoiceMicrophoneMode: Equatable {
    case standard, wideSpectrum, voiceIsolation

    init?(_ mode: AVCaptureDevice.MicrophoneMode) {
        switch mode {
        case .standard: self = .standard
        case .wideSpectrum: self = .wideSpectrum
        case .voiceIsolation: self = .voiceIsolation
        @unknown default: return nil
        }
    }

    /// The names of macOS.
    var title: String {
        switch self {
        case .standard: "Standard"
        case .wideSpectrum: "Wide Spectrum"
        case .voiceIsolation: "Voice Isolation"
        }
    }

    var text: String {
        "Microphone mode: \(title)."
            + (self == .voiceIsolation ? "" : " Voice Isolation removes other voices.")
    }
}

/// Settings ▸ Voice ▸ "Microphone": the mode, and the way to the panel of macOS.
struct VoiceMicrophoneModeLine: View {
    let mode: VoiceMicrophoneMode
    let change: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: mode == .voiceIsolation ? "person.wave.2.fill" : "person.wave.2")
                .accessibilityHidden(true)
            Text(mode.text).fixedSize(horizontal: false, vertical: true)
            Button("Change…", action: change)
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Show the microphone modes of macOS")
                .accessibilityLabel("Change the microphone mode")
        }
        .font(.rafu(.caption))
        .foregroundStyle(theme.palette.textSecondary)
    }
}
