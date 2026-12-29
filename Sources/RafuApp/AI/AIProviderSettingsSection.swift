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

/// Settings > Providers & keys: a provider list with "+" and "−" beneath it (the macOS
/// list-edit convention) beside a detail form with right-aligned labels.
struct AIProviderSettingsSection: View {
    @Environment(\.rafuTheme) private var theme
    @State private var model: AIProviderSettingsModel

    init(model: AIProviderSettingsModel = AIProviderSettingsModel()) {
        _model = State(initialValue: model)
    }

    var body: some View {
        @Bindable var model = model

        Section {
            HStack(alignment: .top, spacing: 16) {
                providerList(model: model)
                    .rafuFrame(width: 180)
                VStack(alignment: .leading, spacing: 14) {
                    providerFields(model: model)
                    actionRow(model: model)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            .settingsAnchor(.aiProviders)
        } header: {
            Text("Commit Message Providers").rafuFormHeader()
        } footer: {
            Text(
                "Keys stay in this Mac’s Keychain. Only explicitly selected diffs are sent when "
                    + "you ask Rafu to generate a commit message."
            ).rafuFormFooter()
        }
        .task { await model.load() }
    }

    // MARK: Provider list

    private func providerList(model: AIProviderSettingsModel) -> some View {
        VStack(spacing: 0) {
            List(
                model.configurations,
                selection: Binding<UUID?>(
                    get: { model.selectedID },
                    set: { id in
                        guard let id, id != model.selectedID else { return }
                        model.beginSelect(id)
                    }
                )
            ) { configuration in
                VStack(alignment: .leading, spacing: 1) {
                    Text(configuration.name).rafuListText().lineLimit(1)
                    Text(configuration.displayModelName)
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .listStyle(.bordered)
            .rafuFrame(height: 190)
            .accessibilityLabel("Providers")

            HStack(spacing: 0) {
                Menu {
                    ForEach(AIProviderKind.allCases) { kind in
                        Button(kind.title) { model.add(kind) }
                    }
                } label: {
                    Image(systemName: "plus")
                        .rafuFrame(width: 24, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add Provider")
                .accessibilityLabel("Add Provider")

                Button {
                    model.beginDelete()
                } label: {
                    Image(systemName: "minus")
                        .rafuFrame(width: 24, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(model.selectedID == nil)
                .help("Remove Selected Provider")
                .accessibilityLabel("Remove Selected Provider")

                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
    }

    // MARK: Detail form

    private func providerFields(model: AIProviderSettingsModel) -> some View {
        @Bindable var model = model

        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            fieldRow("Name") {
                TextField("Name", text: $model.draftName, prompt: prompt("Provider name"))
            }
            fieldRow("Provider") {
                Picker("Provider", selection: $model.draftKind) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: model.draftKind) { oldValue, newValue in
                    if oldValue != newValue { model.applyKindDefaults(newValue) }
                }
            }
            fieldRow("Base URL") {
                TextField("Base URL", text: $model.draftBaseURL, prompt: prompt("https://…"))
            }
            fieldRow("Model ID") {
                VStack(alignment: .leading, spacing: 2) {
                    TextField(
                        "Model ID", text: $model.draftModel,
                        prompt: prompt("Exact model identifier, e.g. gpt-5.2"))
                    Text("Sent to the provider exactly as typed.")
                        .font(.rafu(.caption2)).foregroundStyle(.tertiary)
                }
            }
            fieldRow("Alias") {
                VStack(alignment: .leading, spacing: 2) {
                    TextField(
                        "Alias", text: $model.draftModelAlias,
                        prompt: prompt("Optional display name, e.g. \u{201C}Fast drafts\u{201D}"))
                    Text("Shown in Rafu instead of the model ID. Never sent to the provider.")
                        .font(.rafu(.caption2)).foregroundStyle(.tertiary)
                }
            }
            if model.draftKind == .openAI || model.draftKind == .openAICompatible {
                fieldRow("API") {
                    Picker("API", selection: $model.draftTransport) {
                        ForEach(OpenAICompatibleTransport.allCases) { transport in
                            Text(transport.title).tag(transport)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            fieldRow("API Key") {
                HStack {
                    SecureField(
                        "API Key", text: $model.apiKey,
                        prompt: prompt(model.hasStoredAPIKey ? "Stored in Keychain" : "Required")
                    )
                    if model.hasStoredAPIKey {
                        Button("Remove API Key") { model.beginRemoveAPIKey() }
                            .buttonStyle(.link)
                    }
                }
            }
        }
        .rafuKeepsHeight()
    }

    // MARK: Actions

    private func actionRow(model: AIProviderSettingsModel) -> some View {
        HStack {
            statusView(model.status)
            Spacer()
            Button("Test Connection") { model.beginTest() }
            if hasChanges(model: model) {
                Button("Save") { model.beginSave() }
                    .buttonStyle(RafuProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Save") { model.beginSave() }
            }
        }
    }

    /// A provider that was added but never saved also counts as changed, so
    /// Save is the default action until it has been written once.
    private func hasChanges(model: AIProviderSettingsModel) -> Bool {
        guard let id = model.selectedID else { return false }
        guard model.persistedIDs.contains(id),
            let saved = model.configurations.first(where: { $0.id == id })
        else { return true }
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
    private func statusView(_ status: AIProviderSettingsModel.Status) -> some View {
        switch status {
        case .idle:
            EmptyView()
        case .working(let message):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(message).foregroundStyle(.secondary)
            }
        case .success(let message):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failure(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    /// Quieter than a value in the same field.
    private func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(theme.palette.textMuted)
    }

    /// Right-aligned label column, left-aligned controls.
    private func fieldRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
