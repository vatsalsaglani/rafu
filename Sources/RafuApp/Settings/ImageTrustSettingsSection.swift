import SwiftUI

/// What the Add field shows for the text typed so far. Pure, so a test can
/// pin the enabled state of the Add button.
nonisolated enum ImageTrustAddState: Equatable, Sendable {
    case empty
    /// The Public Suffix List has not loaded yet.
    case loading
    case invalid(String)
    case duplicate
    case valid(HostPattern)

    var canAdd: Bool {
        if case .valid = self { return true }
        return false
    }

    /// The line under the field, or nil when there is nothing to say.
    var message: String? {
        switch self {
        case .empty, .valid, .loading: nil
        case .invalid(let reason): reason
        case .duplicate: "This host is already on the list"
        }
    }

    static func evaluate(
        _ text: String, suffixes: (any PublicSuffixProviding)?, existing: [ImageTrustEntry]
    ) -> ImageTrustAddState {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        guard let suffixes else { return .loading }
        do {
            let pattern = try HostPattern.parse(text, suffixes: suffixes)
            return existing.contains(where: { $0.pattern == pattern.text })
                ? .duplicate : .valid(pattern)
        } catch {
            return .invalid(error.message)
        }
    }
}

/// Settings ▸ Ensemble ▸ Images from the web: Off, Ask or Always allow, and
/// the trust list of image hosts. Building the view does no file I/O; the list
/// loads when the section appears.
struct ImageTrustSettingsSection: View {
    @Environment(\.rafuTheme) private var theme
    let model: RemoteImageTrustModel
    @State private var newPattern = ""
    @State private var isConfirmingRemoveAll = false

    init(model: RemoteImageTrustModel = .shared) {
        self.model = model
    }

    var body: some View {
        SettingsSection(SettingsRowID.webImages.info.section) {
            SettingsChoiceRow(
                .webImages,
                choices: CanvasRemoteImageMode.allCases.map {
                    CustomizeSegment(id: $0.rawValue, title: $0.title)
                }, selection: model.mode.rawValue,
                text: EnsembleSettingsPresentation.webImages(model.mode),
                leavesNow: model.mode != .off
            ) { raw in
                if let mode = CanvasRemoteImageMode(rawValue: raw) { model.setMode(mode) }
            }
            // In view also while Advanced is closed.
            if let problem = model.writeProblem ?? model.loadNote {
                SettingsNoticeLine(symbol: "exclamationmark.triangle", text: problem)
                    .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 8))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SettingsAdvanced([.trustedImageHosts]) { hosts }
        }
        .task { await model.ensureLoaded() }
        .sheet(isPresented: $isConfirmingRemoveAll) {
            RafuConfirmPopup(
                title: "Remove all trusted image hosts?",
                message:
                    "Images from these hosts will ask for consent again. You can undo this in Settings until you close it.",
                actions: [
                    .init("Remove All", isDestructive: true) {
                        isConfirmingRemoveAll = false
                        Task { await model.removeAll() }
                    }
                ]
            ) {
                isConfirmingRemoveAll = false
            }
        }
    }

    private var hosts: some View {
        SettingsRow(
            .trustedImageHosts,
            text: model.isLoaded
                ? EnsembleSettingsPresentation.trustedImageHosts(isEmpty: model.entries.isEmpty)
                : nil,
            control: { EmptyView() },
            actions: {
                RafuIconButton(
                    "Undo the last change to this list", icon: "arrow.uturn.backward",
                    tooltip: "Undo the last change to this list in this session", size: 24,
                    iconSize: 12
                ) { Task { await model.undo() } }
                .disabled(!model.canUndo)
                Button("Remove All…", role: .destructive) { isConfirmingRemoveAll = true }
                    .buttonStyle(RafuDestructiveButtonStyle())
                    .disabled(model.entries.isEmpty)
            }, below: { hostList })
    }

    private var hostList: some View {
        let addState = ImageTrustAddState.evaluate(
            newPattern, suffixes: model.suffixes, existing: model.entries)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SettingsTextField(
                    "Image host to trust", prompt: "images.example.com or *.example.com",
                    text: $newPattern
                ) { add(addState) }
                Button("Add") { add(addState) }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!addState.canAdd)
            }
            if let message = addState.message {
                SettingsNoticeLine(symbol: "exclamationmark.circle", text: message)
                    .accessibilityLabel("Cannot add: \(message)")
            }
            ForEach(model.entries) { entry in
                ImageTrustEntryRow(entry: entry) {
                    Task { await model.remove(entry.pattern) }
                }
            }
        }
    }

    private func add(_ state: ImageTrustAddState) {
        guard case .valid(let pattern) = state else { return }
        newPattern = ""
        Task { await model.add(pattern, source: .settings) }
    }
}

/// One line of text in the colours of the page, with a visible focus.
private struct SettingsTextField: View {
    @Environment(\.rafuTheme) private var theme
    @FocusState private var isFocused: Bool
    private let title: String
    private let prompt: String
    @Binding private var text: String
    private let submit: () -> Void

    init(
        _ title: String, prompt: String, text: Binding<String>, submit: @escaping () -> Void
    ) {
        self.title = title
        self.prompt = prompt
        _text = text
        self.submit = submit
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(theme.palette.textMuted))
            .labelsHidden()
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            .font(.rafu(12.5))
            .foregroundStyle(theme.palette.textPrimary)
            .focused($isFocused)
            .onSubmit(submit)
            .padding(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
            .background(theme.palette.editorBackground, in: shape)
            .overlay {
                shape.strokeBorder(
                    isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                    lineWidth: isFocused ? 1.5 : 1)
            }
            .accessibilityLabel(title)
    }
}

private struct ImageTrustEntryRow: View {
    @Environment(\.rafuTheme) private var theme
    let entry: ImageTrustEntry
    let remove: () -> Void

    var body: some View {
        let pattern = HostPattern(
            kind: entry.pattern.hasPrefix("*.") ? .wildcard : .exact,
            base: entry.pattern.hasPrefix("*.") ? String(entry.pattern.dropFirst(2)) : entry.pattern
        )
        HStack(spacing: 10) {
            Text(entry.pattern)
                .font(.rafu(12, design: .monospaced))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(
                "\(entry.source == .confirm ? "From a prompt" : "Added here") · \(entry.addedAt.formatted(.dateTime.day().month().year()))"
            )
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textSecondary)
            RafuIconButton(
                "Remove \(pattern.spoken)", icon: "trash", tooltip: "Remove \(entry.pattern)",
                size: 24, iconSize: 12, action: remove)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "Trusted image host, \(pattern.spoken), added \(entry.addedAt.formatted(.dateTime.day().month(.wide)))"
        )
    }
}
