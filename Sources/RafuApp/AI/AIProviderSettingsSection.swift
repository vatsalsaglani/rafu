import SwiftUI

/// Pure "does the form differ from what is saved" rule behind the Save
/// button's default state. Text is compared trimmed, the way `validated()`
/// normalizes it, so stray whitespace alone does not count as a change.
nonisolated enum AIProviderDraftChange {
    static func hasChanges(
        saved: AIProviderConfiguration,
        name: String,
        kind: AIProviderKind,
        baseURL: String,
        model: String,
        modelAlias: String,
        transport: OpenAICompatibleTransport,
        maxOutputTokens: Int,
        enteredAPIKey: String
    ) -> Bool {
        func trimmed(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !trimmed(enteredAPIKey).isEmpty { return true }
        // Sequential checks keep the type checker fast (one long `||` chain
        // of mixed comparisons risks "expression too complex").
        if trimmed(name) != trimmed(saved.name) { return true }
        if kind != saved.kind { return true }
        if trimmed(baseURL) != saved.baseURL.absoluteString { return true }
        if trimmed(model) != trimmed(saved.model) { return true }
        let savedAlias: String = saved.modelAlias ?? ""
        if trimmed(modelAlias) != trimmed(savedAlias) { return true }
        if transport != saved.openAITransport { return true }
        return maxOutputTokens != saved.maxOutputTokens
    }
}

/// Settings ▸ Providers & keys: what uses a provider, the list of providers and
/// the form of the selected one.
struct AIProviderSettingsSection: View {
    private enum Removal: String, Identifiable {
        case provider, key
        var id: Self { self }
    }

    @State private var model: AIProviderSettingsModel
    @State private var preview: SettingsPreviewModel
    @State private var removal: Removal?
    private let opensAdvanced: Bool

    init(model: AIProviderSettingsModel, preview: SettingsPreviewModel, opensAdvanced: Bool) {
        _model = State(initialValue: model)
        _preview = State(initialValue: preview)
        self.opensAdvanced = opensAdvanced
    }

    var body: some View {
        Group {
            SettingsPictureSection("What uses a provider") {
                ProviderUsePicture(
                    saved: model.savedConfigurations, selectedID: model.storedSelectedID,
                    keyIDs: model.storedKeyIDs)
            }
            SettingsSection(SettingsRowID.aiProviders.info.section) {
                SettingsRow(
                    .aiProviders, text: ProvidersSettingsPresentation.providers,
                    control: {}, actions: {}, below: { editor })
            }
        }
        .environment(preview)
        .onChange(of: model.changeCount) { preview.changed(.aiProviders) }
        .sheet(item: $removal) { confirmation($0) }
        .task { await model.load() }
    }

    private var editor: some View {
        AIProviderEditorLayout {
            AIProviderList(model: model) { removal = .provider }
        } form: {
            // The key field and the fold start again for each provider.
            AIProviderForm(model: model, opensAdvanced: opensAdvanced) { removal = .key }
                .id(model.selectedID)
        }
        .padding(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 2))
    }

    private func confirmation(_ removal: Removal) -> some View {
        let name =
            model.configurations.first { $0.id == model.selectedID }?.name ?? model.draftName
        return switch removal {
        case .provider:
            RafuConfirmPopup(
                title: "Remove the provider?",
                message: ProvidersSettingsPresentation.removeProvider(name),
                actions: [
                    .init("Remove Provider", isDestructive: true) {
                        self.removal = nil
                        model.beginDelete()
                    }
                ]
            ) { self.removal = nil }
        case .key:
            RafuConfirmPopup(
                title: "Remove the API key?",
                message: ProvidersSettingsPresentation.removeKey(name),
                actions: [
                    .init("Remove Key", isDestructive: true) {
                        self.removal = nil
                        model.beginRemoveAPIKey()
                    }
                ]
            ) { self.removal = nil }
        }
    }
}

/// The list beside the form, or above it when there is no room.
private struct AIProviderEditorLayout<List: View, Form: View>: View {
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    @ViewBuilder let list: List
    @ViewBuilder let form: Form

    var body: some View {
        if SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale) {
            HStack(alignment: .top, spacing: 12) {
                list.rafuFrame(width: isNarrow ? 140 : 176)
                form
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                list
                form
            }
        }
    }
}

private struct AIProviderList: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let model: AIProviderSettingsModel
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.configurations) { configuration in
                    AIProviderListRow(
                        configuration: configuration,
                        isSaved: model.persistedIDs.contains(configuration.id),
                        isSelected: configuration.id == model.selectedID
                    ) {
                        if configuration.id != model.selectedID {
                            model.beginSelect(configuration.id)
                        }
                    }
                }
            }
            .onHover { if !$0 { preview?.leave(.aiProviders) } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Providers")
            HStack(spacing: 2) {
                AIProviderAddMenu { model.add($0) }
                RafuIconButton(
                    "Remove the selected provider", icon: "minus",
                    tooltip: "Remove the selected provider…", size: 24, iconSize: 12, action: remove
                )
                .disabled(model.selectedID == nil)
            }
        }
    }
}

/// A click selects the provider. The features then use it, thus the pointer
/// shows that in the picture first.
private struct AIProviderListRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @State private var isHovering = false
    let configuration: AIProviderConfiguration
    let isSaved: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 1) {
                Text(configuration.name)
                    .font(.rafu(12.5, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                Text(ProvidersSettingsPresentation.detail(configuration, isSaved: isSaved))
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(EdgeInsets(top: 4, leading: 7, bottom: 5, trailing: 7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? theme.palette.selection : isHovering ? theme.palette.hover : Color.clear,
                in: .rect(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isInside in
            isHovering = isInside
            guard !isSelected, isSaved else { return }
            preview?.hover(
                .aiProviders, value: .choice(configuration.id.uuidString), isInside: isInside)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct AIProviderAddMenu: View {
    @Environment(\.rafuTheme) private var theme
    let add: (AIProviderKind) -> Void

    var body: some View {
        Menu {
            ForEach(AIProviderKind.allCases) { kind in
                Button(kind.title) { add(kind) }
            }
        } label: {
            Image(systemName: "plus")
                .font(.rafu(12, weight: .medium))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Add a provider")
        .accessibilityLabel("Add a provider")
    }
}

/// The fields of the selected provider. Nothing is stored before Save.
private struct AIProviderForm: View {
    @Environment(\.rafuTheme) private var theme
    @Bindable var model: AIProviderSettingsModel
    let removeKey: () -> Void
    @State private var showsAdvanced: Bool
    /// A new key in place of the stored one.
    @State private var replacesKey = false

    init(model: AIProviderSettingsModel, opensAdvanced: Bool, removeKey: @escaping () -> Void) {
        self.model = model
        self.removeKey = removeKey
        _showsAdvanced = State(initialValue: opensAdvanced)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 7) {
                row("Name") {
                    SettingsFormField(
                        title: "Name", prompt: "Provider name", text: $model.draftName)
                }
                row("Provider") {
                    SettingsNameMenu(
                        title: "Provider",
                        items: AIProviderKind.allCases.map {
                            .init(raw: $0.rawValue, title: $0.title)
                        }, selection: model.draftKind.rawValue
                    ) { raw in
                        guard let kind = AIProviderKind(rawValue: raw), kind != model.draftKind
                        else { return }
                        model.draftKind = kind
                        model.applyKindDefaults(kind)
                    }
                }
                if ProvidersSettingsPresentation.showsBaseURLFirst(model.draftKind) { baseURL }
                row("Model ID", note: "Sent to the provider exactly as typed.") {
                    SettingsFormField(
                        title: "Model ID", prompt: "for example gpt-5.2", text: $model.draftModel)
                }
                row("API key") { key }
                if showsAdvanced { advanced }
            }
            actions
            status
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: model.changeCount) { replacesKey = false }
    }

    @ViewBuilder
    private var advanced: some View {
        if !ProvidersSettingsPresentation.showsBaseURLFirst(model.draftKind) { baseURL }
        row("Alias", note: "Shown in Rafu in place of the model ID. Never sent to the provider.") {
            SettingsFormField(
                title: "Alias", prompt: "for example Fast drafts", text: $model.draftModelAlias)
        }
        if ProvidersSettingsPresentation.hasTransport(model.draftKind) {
            row("API") {
                SettingsNameMenu(
                    title: "API",
                    items: OpenAICompatibleTransport.allCases.map {
                        .init(raw: $0.rawValue, title: $0.title)
                    }, selection: model.draftTransport.rawValue
                ) { raw in
                    if let transport = OpenAICompatibleTransport(rawValue: raw) {
                        model.draftTransport = transport
                    }
                }
            }
        }
    }

    private var baseURL: some View {
        row("Base URL") {
            SettingsFormField(title: "Base URL", prompt: "https://…", text: $model.draftBaseURL)
        }
    }

    /// It says only that a key exists. The key never comes back to the page.
    @ViewBuilder
    private var key: some View {
        if model.hasStoredAPIKey, !replacesKey {
            MeetingFlowLayout(spacing: 5, lineSpacing: 4) {
                SettingsMarkView(
                    mark: SettingsMark(
                        text: "Stored in the Keychain", symbol: "lock", tone: .good)
                )
                .rafuFrame(minHeight: 22)
                Button("Remove Key…", action: removeKey)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                RafuIconButton(
                    "Replace the API key", icon: "pencil", tooltip: "Replace the key", size: 24,
                    iconSize: 12
                ) { replacesKey = true }
            }
        } else {
            HStack(spacing: 5) {
                if !model.hasStoredAPIKey { SettingsMarkView(mark: .needsKey).fixedSize() }
                SettingsFormField(
                    title: "API key", prompt: replacesKey ? "Paste the new key" : "Paste the key",
                    text: $model.apiKey, isSecret: true)
                if replacesKey {
                    RafuIconButton(
                        "Keep the stored key", icon: "xmark", tooltip: "Keep the stored key",
                        size: 24, iconSize: 11
                    ) {
                        model.apiKey = ""
                        replacesKey = false
                    }
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button {
                showsAdvanced.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.rafu(9.5, weight: .semibold))
                        .rotationEffect(.degrees(showsAdvanced ? 90 : 0))
                        .rafuFrame(width: 12)
                    Text("Advanced · \(advancedCount)").font(.rafu(12))
                }
                .foregroundStyle(theme.palette.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Advanced, \(advancedCount) fields")
            .accessibilityValue(showsAdvanced ? "Open" : "Closed")
            Spacer(minLength: 4)
            Button("Test Connection") { model.beginTest() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Sends one request to the provider")
            if hasChanges {
                Button("Save") { model.beginSave() }
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Save") { model.beginSave() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
        }
    }

    private var advancedCount: Int {
        ProvidersSettingsPresentation.advancedCount(model.draftKind)
    }

    /// A provider that was added but never saved also counts as changed, so
    /// Save is the default action until it has been written once.
    private var hasChanges: Bool {
        guard let id = model.selectedID else { return false }
        guard let saved = model.savedConfigurations.first(where: { $0.id == id }) else {
            return true
        }
        return AIProviderDraftChange.hasChanges(
            saved: saved,
            name: model.draftName,
            kind: model.draftKind,
            baseURL: model.draftBaseURL,
            model: model.draftModel,
            modelAlias: model.draftModelAlias,
            transport: model.draftTransport,
            maxOutputTokens: model.draftMaxOutputTokens,
            enteredAPIKey: model.apiKey)
    }

    @ViewBuilder
    private var status: some View {
        switch model.status {
        case .idle: EmptyView()
        case .working(let message):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(message)
            }
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textSecondary)
        case .success(let message):
            statusLine(message, symbol: "checkmark.circle", tint: theme.palette.success)
        case .failure(let message):
            statusLine(message, symbol: "exclamationmark.triangle", tint: theme.palette.error)
        }
    }

    private func statusLine(_ message: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(message)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .accessibilityElement(children: .combine)
    }

    /// The name at the right of its column, the control at the left of its own.
    private func row(
        _ title: String, note: String? = nil, @ViewBuilder content: () -> some View
    ) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
                .font(.rafu(12.5))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize()
                .gridColumnAlignment(.trailing)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                content()
                if let note {
                    Text(note)
                        .font(.rafu(11))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
