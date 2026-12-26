import SwiftUI

extension ConductorSettingsModel {
    /// One app-wide model for the Agents pane of every window, so the
    /// Enabled switch and the default model agree across windows. Its
    /// construction reads two preference stores and starts no process.
    static let shared = ConductorSettingsModel()
}

/// The default model of one agent: the model picker with the known models,
/// Refresh List (for a CLI that can list its models), and Custom… (a small
/// sheet with one field). Made from the former Settings ▸ Agents table cell; the model and
/// its stores are the same.
struct AgentDefaultModelMenu: View {
    let row: ConductorSettingsModel.Row
    let model: ConductorSettingsModel

    @State private var refreshTask: Task<Void, Never>?
    @State private var isCustomSheetPresented = false
    @State private var isPresented = false
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 4) {
                Text(currentName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.rafu(8, weight: .semibold))
                    .foregroundStyle(theme.palette.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(RafuPressButtonStyle(cornerRadius: RafuMetrics.radiusDenseSelection))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            RafuModelPickerPopover(
                content: .init(
                    headline: "Default for new agents",
                    tint: theme.palette.accent, values: values, actions: actions)
            ) { choice in
                switch choice.model {
                case .id(let id): model.setDefaultModel(id, for: row.id)
                case .programDefault: model.setDefaultModel("", for: row.id)
                case .unchanged: break
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0)
        .help("The model \(row.displayName) starts with")
        .accessibilityLabel("\(row.displayName) default model")
        .accessibilityValue(currentName)
        .onDisappear { refreshTask?.cancel() }
        .task(id: isPresented) {
            if row.id == .codex { await CodexSpeedStore.current.refresh() }
        }
        .sheet(isPresented: $isCustomSheetPresented) {
            AgentCustomModelSheet(row: row, model: model)
        }
    }

    private var currentName: String {
        guard let resolved = model.resolvedModelChoice(for: row.id) else {
            return ConductorModelResolution.unsetLabel
        }
        return ModelPickerCatalog.title(of: resolved.id, effort: nil, in: listedRows)
            ?? resolved.displayName
    }

    private var listedRows: [ModelPickerRow] {
        ModelPickerCatalog.rows(model.availableModels(for: row.id), for: row.id)
    }

    private var values: ModelPickerValues {
        let current = model.resolvedModelChoice(for: row.id)
        let rows = ModelPickerCatalog.adding(
            current?.id, named: current?.displayName ?? "", to: listedRows, cli: row.id,
            note: "Custom model ID")
        return ModelPickerValues(
            rows: [.programDefault(ConductorModelResolution.unsetLabel)] + rows,
            currentModel: current?.id, isGrouped: row.id == .antigravity)
    }

    private var actions: [RafuModelPickerPopover.Action] {
        var actions: [RafuModelPickerPopover.Action] = []
        if row.supportsModelDiscovery {
            let isRefreshing = model.modelRefreshState(for: row.id) == .refreshing
            actions.append(
                .init(title: "Refresh List", isEnabled: !isRefreshing, staysOpen: true) {
                    refreshTask?.cancel()
                    refreshTask = Task { await model.refreshModels(for: row.id) }
                })
        }
        actions.append(
            .init(title: "Custom…", closes: true) { isCustomSheetPresented = true })
        return actions
    }
}

/// One field for a model ID that the list does not offer.
private struct AgentCustomModelSheet: View {
    let row: ConductorSettingsModel.Row
    let model: ConductorSettingsModel

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RafuSheetHeader(
                icon: "cpu",
                title: "Custom Model for \(row.displayName)",
                subtitle:
                    "Type the model ID that \(row.displayName) accepts. Rafu does not check that it exists."
            )
            TextField("Model ID", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .accessibilityLabel("\(row.displayName) custom model identifier")
                .onSubmit(save)
            if model.modelRefreshState(for: row.id) == .unsupported {
                Text("This CLI has no model-listing command; enter one by hand instead.")
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(RafuSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Use Model", action: save)
                    .buttonStyle(RafuProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(RafuMetrics.sheetPadding)
        .rafuFrame(width: 400)
        .onAppear {
            draft = model.defaultModel(for: row.id)
            isFocused = true
        }
    }

    private func save() {
        model.setDefaultModel(draft, for: row.id)
        dismiss()
    }
}
