import RafuCore
import SwiftUI
import UniformTypeIdentifiers

/// The panel when it does not show the file: what the file is, why, and what the
/// user can do.
struct ChatSharedHold: View {
    let request: ChatSharedFileRequest
    /// Nil for a kind of file that has no preview.
    let refusal: ChatSharedRefusal?
    var byteCount: Int64?
    /// macOS cannot play this sound or video.
    var isNotPlayable = false
    let show: () -> Void
    /// For a folder of pictures. Nil has no such button.
    var always: ((String) -> Void)?
    let askAgain: (() -> Void)?
    let notify: (String) -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.rafu(24))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(3)
            Text(verbatim: message)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isPicture: Bool { request.file.kind == .image }
    private var noun: String { isPicture ? "picture" : "file" }

    private var symbol: String {
        if let refusal { return refusal.symbol }
        return isPicture ? "photo" : ChatSharedFileKind.symbol(request.file.name)
    }

    private var title: String {
        if isNotPlayable { return "Rafu cannot play this file" }
        guard let refusal else { return request.file.name }
        return switch refusal {
        case .needsClick: "This \(noun) is outside the project"
        case .gone: "This file is not there"
        case .tooLarge, .tooManyPixels: "Too large for Chat"
        case .unreadable: "Rafu cannot read this file"
        case .notAPicture: "Rafu cannot \(isPicture ? "draw" : "show") this file"
        case .link: "The path goes through a link"
        case .hidden: "A hidden folder outside the project"
        case .library, .elsewhere, .notYours: "Rafu shows the name only"
        case .remote: "On the remote computer"
        }
    }

    private var message: String {
        if isNotPlayable {
            let noun = ChatMediaKind(path: request.file.path) == .video ? "video" : "sound"
            return
                "The file is not complete, or it is not a \(noun) of a kind that macOS plays. Rafu looks again when the file changes."
        }
        guard let refusal else {
            let kind = UTType(filenameExtension: URL(filePath: request.file.path).pathExtension)?
                .localizedDescription
            let facts = [
                kind ?? ChatSharedFileKind.name(request.file),
                (byteCount ?? request.file.byteCount).map(ChatSharedRefusal.size),
            ].compactMap(\.self).joined(separator: " · ")
            return "\(facts)\nRafu has no preview for this kind of file."
        }
        return switch refusal {
        case .needsClick:
            "It is in \(ChatSharedFileText.folder(request.file)). Rafu loads it only after your click."
                + (ChatSharedFileText.canAskPermission(request)
                    ? " macOS can ask for permission." : "")
        case .gone:
            "There is no file at this path now. Perhaps the agent worked in another folder: ask it for the full path, or to make the file again."
        case .tooLarge(let bytes):
            "\(ChatSharedRefusal.size(bytes)). Chat shows \(noun)s of 25 MB at most."
        case .tooManyPixels: "Chat shows pictures of 40 million pixels at most."
        case .unreadable: "Your account or macOS does not permit it."
        case .notAPicture:
            isPicture
                ? "It is no picture of a kind that Chat shows."
                : "It is damaged, or it is not a normal file."
        case .link: "Rafu does not follow a link from text of an agent."
        case .hidden: "Rafu shows no file from such a folder."
        case .library: "Rafu shows no file from the Library folder."
        case .elsewhere: "Rafu shows no file from this folder."
        case .notYours: "The file in the temporary folder is of another account."
        case .remote: "This path is not a file on this Mac."
        }
    }

    @ViewBuilder private var buttons: some View {
        if refusal == .needsClick {
            Button(action: show) {
                Label(isPicture ? "Show Picture" : "Show File", systemImage: "eye")
            }
            .buttonStyle(RafuProminentButtonStyle())
            // The list of folders is for pictures only.
            if isPicture, let always {
                ForEach(
                    ChatSharedFolders.choices(
                        forFile: request.file.path, home: request.places.home), id: \.self
                ) { folder in
                    Button(ChatSharedFolderText.always(folder)) { always(folder) }
                        .buttonStyle(RafuSecondaryButtonStyle())
                        .help(ChatSharedFolderText.short(folder, home: request.places.home))
                }
            }
        } else if refusal == .gone {
            if let askAgain {
                Button(action: askAgain) { Label("Ask the Agent", systemImage: "bubble.left") }
                    .buttonStyle(RafuSecondaryButtonStyle())
            }
        } else if refusal != .remote {
            Button {
                ChatSharedFileActions.showInFinder(request, notify: notify)
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            .buttonStyle(RafuSecondaryButtonStyle())
        }
    }
}
