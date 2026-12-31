import RafuCore
import SwiftUI

/// One picture in the conversation. It has the same frame before and after its
/// picture comes, and also when there is no picture to show.
struct ChatSharedTile: View {
    let request: ChatSharedFileRequest
    let number: Int
    let count: Int
    let size: CGSize
    /// More than zero for the last tile of a long list.
    var hiddenCount = 0
    let isVisible: Bool
    let isSelected: Bool
    let isFocused: Bool
    let open: () -> Void
    let show: () -> Void
    let always: (String) -> Void
    let notify: (String) -> Void

    @State private var loaded: Loaded?
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    private struct Loaded {
        let key: Key
        let result: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>
    }

    private struct Key: Equatable {
        let request: ChatSharedFileRequest
        let side: Int
    }

    private var key: Key {
        Key(request: request, side: ChatSharedTileSize.side(for: request.file, in: size))
    }

    /// Nil while the picture is on its way.
    private var result: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>? {
        if let refusal = request.refusal { return .failure(refusal) }
        // A tile that nobody sees holds no picture.
        guard isVisible else { return nil }
        if let loaded, loaded.key.request == request { return loaded.result }
        return ChatAttachmentThumbnails.shared.cachedTile(request).map { .success($0) }
    }

    var body: some View {
        let result = result
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: open) {
            ZStack {
                switch result {
                case .success(let tile):
                    ChatSharedPictureFill(tile: tile, file: request.file, size: size)
                        .transition(.opacity)
                case .failure: Color.clear
                case nil:
                    if isVisible { ChatSharedSheen() }
                }
            }
            .chatMotion(.easeOut(duration: 0.28), on: result.map(\.isPicture))
            .frame(width: size.width, height: size.height)
            .background(isEmpty(result) ? Color.clear : theme.palette.hover)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(ChatSharedPressStyle())
        .overlay {
            // Below the count the words are not readable. VoiceOver has them.
            if case .failure(let refusal) = result, hiddenCount == 0 {
                ChatSharedNoPicture(
                    name: request.file.name, refusal: refusal, isSmall: isSmall,
                    hasButtons: refusal == .needsClick
                ) {
                    ChatSharedShowButtons(
                        choices: choices, isSmall: isSmall, show: show, always: always)
                }
            }
            if hiddenCount > 0 { more }
        }
        .overlay { border(shape, isEmpty: isEmpty(result)) }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            open()
            return .handled
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open Beside the Chat", action: open)
            if request.refusal == .needsClick {
                Button("Show Picture", action: show)
                ForEach(choices, id: \.self) { folder in
                    Button(ChatSharedFolderText.always(folder)) { always(folder) }
                }
            }
            Divider()
            ChatSharedFileMenu(request: request, notify: notify)
        }
        .help(request.file.name)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(result))
        .accessibilityHint("Opens beside the chat")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            if request.refusal == .needsClick {
                Button("Show Picture", action: show)
                ForEach(choices, id: \.self) { folder in
                    Button(ChatSharedFolderText.always(folder)) { always(folder) }
                }
            }
        }
        .task(id: isVisible ? key : nil) { await load() }
    }

    private func load() async {
        guard isVisible else {
            loaded = nil
            return
        }
        let key = key
        guard key.request.refusal == nil,
            let result = await ChatAttachmentThumbnails.shared.tile(key.request, side: key.side),
            !Task.isCancelled
        else { return }
        loaded = Loaded(key: key, result: result)
    }

    private var isSmall: Bool { size.width < 150 || size.height < 96 }

    private var choices: [String] {
        ChatSharedFolders.choices(forFile: request.file.path, home: request.places.home)
    }

    private func isEmpty(_ result: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>?)
        -> Bool
    {
        if case .failure = result { true } else { false }
    }

    @ViewBuilder private func border(_ shape: RoundedRectangle, isEmpty: Bool) -> some View {
        Group {
            if isSelected || isFocused {
                shape.strokeBorder(
                    isFocused ? theme.palette.focusRing : theme.palette.accent, lineWidth: 2)
            } else if isEmpty {
                shape.strokeBorder(
                    theme.palette.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            } else {
                shape.strokeBorder(
                    isHovering || style.isFlat
                        ? theme.palette.borderStrong : theme.palette.textPrimary.opacity(0.14),
                    lineWidth: isHovering ? 1.5 : 1)
            }
        }
        .allowsHitTesting(false)
    }

    private var more: some View {
        Text("+\(hiddenCount + 1)")
            .font(.rafu(20, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ChatSharedColors.cover, in: .rect(cornerRadius: 8, style: .continuous))
            .allowsHitTesting(false)
    }

    /// "Picture 2 of 4, usage-chart.png, Gone"
    private func label(_ result: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>?)
        -> String
    {
        let state: String? =
            switch result {
            case .failure(let refusal): refusal.title
            case .success(let tile) where tile.isChanged(from: request.file):
                "Changed after the agent shared it"
            case .success, nil: nil
            }
        return [
            "Picture \(number) of \(count)", request.file.name, request.file.caption, state,
            hiddenCount > 0 ? "and \(hiddenCount) more" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}

extension Result where Success == ChatAttachmentThumbnails.Tile {
    fileprivate nonisolated var isPicture: Bool { if case .success = self { true } else { false } }
}

/// The pixels that a picture needs for its tile.
nonisolated enum ChatSharedTileSize {
    static func side(for file: ChatSharedFile, in size: CGSize) -> Int {
        // A tall picture fills the width and shows only its top.
        let aspect = file.aspect ?? Double(size.width / max(size.height, 1))
        let height = max(Double(size.height), Double(size.width) / max(aspect, 0.01))
        return ChatAttachmentThumbnails.tileSide(max(Double(size.width), height) * 2)
    }
}

/// The dark parts over a picture have the same colour in each theme.
enum ChatSharedColors {
    static let cover = Color(red: 10 / 255, green: 12 / 255, blue: 18 / 255).opacity(0.62)
    static let ink = Color(red: 20 / 255, green: 24 / 255, blue: 33 / 255)
    static let mark = Color(red: 10 / 255, green: 12 / 255, blue: 18 / 255).opacity(0.78)
}

private struct ChatSharedPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// The picture in its tile. It fills the tile when its shape is the recorded one,
/// and fits in it when the shape is not known or not right now.
private struct ChatSharedPictureFill: View {
    let tile: ChatAttachmentThumbnails.Tile
    let file: ChatSharedFile
    let size: CGSize

    private var fills: Bool {
        guard let recorded = file.aspect, tile.pixelSize.height > 0 else { return false }
        let now = Double(tile.pixelSize.width / tile.pixelSize.height)
        // A line of 44 points shows a much wider picture in full.
        return abs(now / recorded - 1) < 0.02 && now <= Double(size.width / size.height) * 1.05
    }

    private var isTall: Bool { file.aspect.map { $0 < ChatSharedFileLayout.tallAspect } ?? false }

    var body: some View {
        Image(decorative: tile.picture, scale: 1)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: fills ? .fill : .fit)
            .frame(width: size.width, height: size.height, alignment: isTall ? .top : .center)
            .overlay(alignment: .bottom) { if fills, isTall { tallMark } }
            .overlay(alignment: .topTrailing) {
                if tile.isChanged(from: file) { ChatSharedChangedMark().padding(6) }
            }
    }

    private var tallMark: some View {
        Label(size.width < 96 ? "Tall" : "Tall picture", systemImage: "arrow.down")
            .labelStyle(ChatSharedMarkLabelStyle())
            .lineLimit(1)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: 34, alignment: .bottom)
            .background(
                LinearGradient(
                    colors: [.clear, ChatSharedColors.mark], startPoint: .top, endPoint: .bottom))
    }
}

struct ChatSharedChangedMark: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(theme.isDark ? theme.palette.warning : .orange)
            Text("Changed").foregroundStyle(.white)
        }
        .font(.rafu(10.5, weight: .semibold))
        .padding(.horizontal, 6)
        .rafuFrame(minHeight: 18)
        .background(ChatSharedColors.mark, in: .capsule)
    }
}

private struct ChatSharedMarkLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
        .font(.rafu(10.5, weight: .semibold))
        .foregroundStyle(.white)
    }
}

/// What a tile says in the place of a picture: an icon, the name and one
/// sentence.
private struct ChatSharedNoPicture<Buttons: View>: View {
    let name: String
    let refusal: ChatSharedRefusal
    let isSmall: Bool
    let hasButtons: Bool
    @ViewBuilder let buttons: Buttons
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        VStack(spacing: 4) {
            words.allowsHitTesting(false)
            if hasButtons { buttons }
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var words: some View {
        VStack(spacing: 4) {
            Image(systemName: refusal.symbol)
                .font(.rafu(14))
                .foregroundStyle(
                    refusal.isProblem ? style.mark(.warning) : theme.palette.textMuted)
            Text(verbatim: name)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            if !isSmall {
                Text(refusal.sentence).lineLimit(2).multilineTextAlignment(.center)
            } else if !hasButtons {
                Text(refusal.title).lineLimit(1)
            }
        }
    }
}

/// "Show", and the folders to show always.
private struct ChatSharedShowButtons: View {
    let choices: [String]
    let isSmall: Bool
    let show: () -> Void
    let always: (String) -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Button(action: show) {
                Text(isSmall ? "Show" : "Show Picture").modifier(ChatSharedPill())
            }
            .buttonStyle(.plain)
            .help("Show this picture in this conversation")
            .accessibilityLabel("Show Picture")
            if !choices.isEmpty {
                Menu {
                    ForEach(choices, id: \.self) { folder in
                        Button(ChatSharedFolderText.always(folder)) { always(folder) }
                    }
                } label: {
                    Image(systemName: "folder.badge.plus").modifier(ChatSharedPill())
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Always show from this folder")
                .accessibilityLabel("Always show from this folder")
            }
        }
    }
}

private struct ChatSharedPill: ViewModifier {
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.rafu(11, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .rafuFrame(minHeight: 18)
            .background(isHovering ? theme.palette.hover : .clear, in: .capsule)
            .overlay(Capsule().strokeBorder(theme.palette.borderStrong))
            .contentShape(.capsule)
            .onHover { isHovering = $0 }
    }
}

/// A light that goes over an empty tile four times, and not without an end. It
/// starts late, because most pictures come in much less time.
private struct ChatSharedSheen: View {
    @State private var isAtEnd = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    var body: some View {
        if ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed) {
            GeometryReader { geometry in
                LinearGradient(
                    colors: [.clear, theme.palette.textPrimary.opacity(0.07), .clear],
                    startPoint: .leading, endPoint: .trailing
                )
                .offset(x: isAtEnd ? geometry.size.width : -geometry.size.width)
            }
            .onAppear {
                withAnimation(
                    .linear(duration: 1.1).repeatCount(4, autoreverses: false).delay(0.3)
                ) { isAtEnd = true }
            }
            .accessibilityHidden(true)
        }
    }
}

/// A file that is not a picture: its icon, name, kind and size. Rafu does not
/// read it.
struct ChatSharedFileCard: View {
    let file: ChatSharedFile
    let places: ChatSharedFilePlaces
    let isSelected: Bool
    let isFocused: Bool
    let open: () -> Void
    let notify: (String) -> Void
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: ChatSharedFileKind.symbol(file.name))
                    .font(.rafu(15))
                    .foregroundStyle(theme.palette.textSecondary)
                    .rafuFrame(width: 32, height: 40)
                    .background(theme.palette.hover, in: .rect(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4).strokeBorder(theme.palette.borderSubtle))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: file.name)
                        .font(.rafu(12.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .truncationMode(.middle)
                    Text(ChatSharedFileKind.line(file))
                        .font(.rafu(11))
                        .foregroundStyle(theme.palette.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .padding(.trailing, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.palette.elevatedBackground, in: shape)
            .overlay {
                shape.strokeBorder(
                    isFocused
                        ? theme.palette.focusRing
                        : isSelected
                            ? theme.palette.accent
                            : isHovering ? theme.palette.borderStrong : theme.palette.borderSubtle,
                    lineWidth: isFocused || isSelected ? 2 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(ChatSharedPressStyle())
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            open()
            return .handled
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open Beside the Chat", action: open)
            Divider()
            ChatSharedFileMenu(
                request: ChatSharedFileRequest(file: file, places: places, isGranted: false),
                notify: notify)
        }
        .help(file.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("File: \(file.name), \(ChatSharedFileKind.line(file))")
        .accessibilityHint("Opens beside the chat")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The kind of a file by its name. No file access.
nonisolated enum ChatSharedFileKind {
    static func symbol(_ name: String) -> String {
        switch fileExtension(name) {
        case "pdf": "doc.richtext"
        case "csv", "tsv", "xlsx", "numbers": "tablecells"
        case "md", "markdown", "txt", "rtf", "doc", "docx": "doc.text"
        case "mov", "mp4", "m4v", "webm": "film"
        case "wav", "mp3", "m4a", "aac", "flac", "aif", "aiff": "waveform"
        case "html", "htm": "globe"
        case "svg": "photo"
        case "zip", "gz", "tar", "dmg": "doc.zipper"
        case "swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "c", "h", "cpp", "m",
            "java", "kt", "css", "json", "yml", "yaml", "toml", "xml", "sh", "sql":
            "chevron.left.forwardslash.chevron.right"
        default: "doc"
        }
    }

    /// "PDF · 1.4 MB"
    static func line(_ file: ChatSharedFile) -> String {
        [name(file), file.byteCount.map(ChatSharedRefusal.size)]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// "PDF"
    static func name(_ file: ChatSharedFile) -> String {
        let kind = fileExtension(file.name).uppercased()
        return kind.isEmpty ? "File" : kind
    }

    private static func fileExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let text = name[name.index(after: dot)...]
        return text.count <= 8 ? text.lowercased() : ""
    }
}
