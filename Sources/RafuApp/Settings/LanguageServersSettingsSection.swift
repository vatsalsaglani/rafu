import SwiftUI

/// Settings ▸ Language Servers: how a server comes to run, the curated
/// servers, the pack, the workspace approvals and the user's own servers.
/// Thin: every list and action lives in `LanguageServersCatalogModel`. A
/// server is downloaded only after a click and the consent sheet, and it runs
/// only in a workspace that the user trusts.
struct LanguageServersSettingsSection: View {
    @State private var model: LanguageServersCatalogModel
    @State private var trust: WorkspaceTrustSettingsModel
    @State private var preview: SettingsPreviewModel
    @State private var removal: LanguageServerRemoval?

    init(
        model: LanguageServersCatalogModel, trust: WorkspaceTrustSettingsModel,
        preview: SettingsPreviewModel
    ) {
        _model = State(initialValue: model)
        _trust = State(initialValue: trust)
        _preview = State(initialValue: preview)
    }

    var body: some View {
        Group {
            SettingsPictureSection("How it works") {
                LanguageServerPicture(rows: model.rows + model.userRows, approvals: trust.rows)
            }
            servers
            more
        }
        .environment(preview)
        .sheet(item: $removal, content: confirmation)
        .modifier(LanguageServerSheets(model: model, trust: trust))
        .task { await model.load() }
        // The user approves a server in a workspace window.
        .onSettingsPageShown { Task { await trust.reload() } }
        .onChange(of: trust.rows) { old, new in
            if new.count < old.count { preview.changed(.trustedWorkspaces) }
        }
    }

    private var servers: some View {
        SettingsSection(SettingsRowID.languageServers.info.section) {
            SettingsRow(
                // A download sends nothing of the user, thus no mark.
                .languageServers, leavesNow: false, control: {}, actions: {},
                below: {
                    LanguageServerTable(
                        row: .languageServers, servers: model.rows, model: model,
                        refresh: {
                            model.beginRefresh()
                            Task { await trust.reload() }
                        }, remove: { removal = $0 })
                })
        }
    }

    private var more: some View {
        SettingsSection(SettingsRowID.serverPack.info.section) {
            ForEach(model.packs) { pack in
                LanguageServerPackSettingsRow(pack: pack, model: model)
            }
            SettingsRow(
                .trustedWorkspaces,
                text: LanguageServersSettingsPresentation.trusted(isEmpty: trust.rows.isEmpty),
                control: {}, actions: {},
                below: {
                    if !trust.rows.isEmpty {
                        WorkspaceTrustList(rows: trust.rows) { trust.revoke($0) }
                    }
                })
            SettingsAdvanced([.customServer]) {
                SettingsRow(
                    .customServer, text: LanguageServersSettingsPresentation.customServer,
                    control: {
                        Button("Add Custom Server…") { model.isPresentingEntryForm = true }
                            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    }, actions: {},
                    below: {
                        if !model.userRows.isEmpty {
                            LanguageServerTable(
                                row: .customServer, servers: model.userRows, model: model,
                                refresh: nil, remove: { removal = $0 }
                            )
                            .padding(.top, 6)
                        }
                    })
            }
        }
    }

    private func confirmation(_ removal: LanguageServerRemoval) -> some View {
        let name = removal.server.descriptor.displayName
        let id = removal.server.id
        return RafuConfirmPopup(
            title: removal.forgets ? "Remove \(name)?" : "Uninstall \(name)?",
            message: removal.forgets
                ? LanguageServersSettingsPresentation.remove(name)
                : LanguageServersSettingsPresentation.uninstall(name),
            actions: [
                .init(removal.forgets ? "Remove" : "Uninstall", isDestructive: true) {
                    self.removal = nil
                    if removal.forgets {
                        model.beginRemoveUserEntry(id: id)
                    } else {
                        model.beginUninstall(id: id)
                    }
                }
            ]
        ) { self.removal = nil }
    }
}

/// What the user must confirm.
private struct LanguageServerRemoval: Identifiable {
    let server: LanguageServersCatalogModel.CatalogRowState
    /// Rafu forgets a custom server. False: it deletes the installed files.
    let forgets: Bool

    var id: String { "\(server.id)-\(forgets)" }
}

/// The consent before a download, the form for a custom server, and errors.
private struct LanguageServerSheets: ViewModifier {
    @Bindable var model: LanguageServersCatalogModel
    @Bindable var trust: WorkspaceTrustSettingsModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: isThere($trust.presentedError)) {
                RafuMessagePopup(
                    title: "Workspace Trust Error", message: trust.presentedError ?? ""
                ) {
                    trust.presentedError = nil
                }
            }
            .sheet(isPresented: $model.isPresentingEntryForm) {
                UserServerEntryForm(model: model)
            }
            .sheet(item: $model.presentedConsent) { consent in
                ServerInstallConsentView(
                    request: consent,
                    onCancel: { model.presentedConsent = nil },
                    onInstall: {
                        switch consent.subject {
                        case .server: model.confirmInstall()
                        case .pack: model.confirmInstallPack()
                        }
                    }
                )
            }
            .sheet(isPresented: isThere($model.presentedError)) {
                RafuMessagePopup(
                    title: "Language Server Error", message: model.presentedError ?? ""
                ) {
                    model.presentedError = nil
                }
            }
    }

    private func isThere(_ error: Binding<String?>) -> Binding<Bool> {
        Binding(
            get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })
    }
}

/// Server, languages, state, size and the next step. In a narrow window with
/// the largest text, each server has two lines in place of columns.
private struct LanguageServerTable: View {
    private typealias Words = LanguageServersSettingsPresentation

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let row: SettingsRowID
    let servers: [LanguageServersCatalogModel.CatalogRowState]
    let model: LanguageServersCatalogModel
    let refresh: (() -> Void)?
    let remove: (LanguageServerRemoval) -> Void

    var body: some View {
        Group {
            if isNarrow || scale >= RafuInterfaceTextSize.larger.scale { lines } else { columns }
        }
        .padding(.leading, 6)
        .onHover { if !$0 { preview?.leave(row) } }
    }

    private var columns: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                header("Server")
                header("Languages")
                header("State")
                header("Size")
                refreshButton.gridColumnAlignment(.trailing)
            }
            ForEach(servers) { server in
                hairline.gridCellUnsizedAxes(.horizontal)
                GridRow {
                    name(server).padding(.vertical, 3).layoutPriority(1)
                    text(languages(server)).help(
                        server.descriptor.languageIDs.joined(separator: ", "))
                    text(Words.state(server.installState)).layoutPriority(1)
                    text(Words.size(server.descriptor.source)).fixedSize()
                    actions(server)
                }
                .rafuFrame(minHeight: 32)
                .accessibilityElement(children: .contain)
            }
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            if refresh != nil {
                HStack {
                    header("Server")
                    Spacer(minLength: 0)
                    refreshButton
                }
            }
            ForEach(servers) { server in
                hairline
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        name(server)
                        Text(
                            [
                                languages(server), Words.state(server.installState),
                                Words.size(server.descriptor.source),
                            ].filter { $0 != "—" }.joined(separator: " · ")
                        )
                        .font(.rafu(11.5))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    actions(server)
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .contain)
            }
        }
    }

    private var hairline: some View {
        theme.palette.borderSubtle.frame(height: RafuMetrics.hairline)
    }

    @ViewBuilder
    private var refreshButton: some View {
        if let refresh {
            RafuIconButton(
                "Read the list of servers again", icon: "arrow.clockwise",
                tooltip: "Read the list again", size: 24, iconSize: 12, action: refresh)
        } else {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.rafu(11.5, weight: .semibold))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
    }

    private func name(_ server: LanguageServersCatalogModel.CatalogRowState) -> some View {
        Text(server.descriptor.displayName)
            .font(.rafu(12.5, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func text(_ value: String) -> some View {
        Text(value)
            .font(.rafu(12.5))
            .foregroundStyle(theme.palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func languages(_ server: LanguageServersCatalogModel.CatalogRowState) -> String {
        Words.languages(server.descriptor.languageIDs)
    }

    // MARK: The next step

    private func actions(_ server: LanguageServersCatalogModel.CatalogRowState) -> some View {
        let name = server.descriptor.displayName
        return HStack(spacing: 5) {
            if server.progressActive {
                LanguageServerProgress(name: name) { model.cancelInstall(id: server.id) }
            } else {
                switch server.installState {
                case .notInstalled where Words.isLocalFile(server.descriptor):
                    need(("File not found", "Rafu did not find the file of \(name)."))
                case .notInstalled:
                    Button("Install…") {
                        preview?.leave(row)
                        model.beginInstall(id: server.id)
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityLabel("Install \(name)")
                    .onHover { hover(server, $0) }
                case .installed where Words.isLocalFile(server.descriptor): ready
                case .installed:
                    RafuIconButton(
                        "Update \(name)", icon: "arrow.down.circle",
                        tooltip: "Update: download it again…", size: 24, iconSize: 12
                    ) { model.beginUpdate(id: server.id) }
                    Button("Uninstall…") {
                        preview?.leave(row)
                        remove(.init(server: server, forgets: false))
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityLabel("Uninstall \(name)")
                    .onHover { hover(server, $0) }
                case .availableViaToolchain: ready
                case .unavailableToolchain, .prerequisiteMissing:
                    need(Words.need(server.descriptor))
                }
                if row == .customServer {
                    Button("Remove…") { remove(.init(server: server, forgets: true)) }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .accessibilityLabel("Remove \(name)")
                }
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var ready: some View {
        SettingsMarkView(mark: SettingsMark(text: "Ready", symbol: "checkmark", tone: .good))
    }

    private func need(_ need: (mark: String, help: String)) -> some View {
        SettingsMarkView(mark: SettingsMark(text: need.mark, symbol: "lock"))
            .help(need.help)
            .accessibilityHint(need.help)
    }

    private func hover(_ server: LanguageServersCatalogModel.CatalogRowState, _ isInside: Bool) {
        preview?.hover(row, value: .choice(server.id), isInside: isInside)
    }
}

private struct LanguageServerProgress: View {
    let name: String
    let cancel: () -> Void

    var body: some View {
        ProgressView().controlSize(.small).accessibilityLabel("\(name) is in progress")
        Button("Cancel", action: cancel)
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            .accessibilityLabel("Cancel \(name)")
    }
}

private struct LanguageServerPackSettingsRow: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let pack: LanguageServersCatalogModel.PackRowState
    let model: LanguageServersCatalogModel

    var body: some View {
        SettingsRow(
            .serverPack, title: pack.pack.displayName,
            text: LanguageServersSettingsPresentation.pack(
                pack.pack.serverIDs, states: pack.memberStates)
        ) {
            if pack.progressActive {
                LanguageServerProgress(name: pack.pack.displayName) {
                    model.cancelInstall(id: pack.id)
                }
            } else {
                Button("Install Pack…") {
                    preview?.leave(.serverPack)
                    model.beginInstallPack(id: pack.id)
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .settingsPreviewed(.serverPack, value: .choice(pack.id))
            }
        }
    }
}

/// One line for each approval of a server in a workspace.
private struct WorkspaceTrustList: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let rows: [WorkspaceTrustSettingsModel.TrustApprovalRow]
    let revoke: (WorkspaceTrustSettingsModel.TrustApprovalRow) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.workspaceDisplayName)
                            .font(.rafu(12.5, weight: .semibold))
                            .foregroundStyle(theme.palette.textPrimary)
                        HStack(spacing: 0) {
                            Text(row.workspaceKey)
                                .font(.rafu(11, design: .monospaced))
                                .truncationMode(.middle)
                            Text(" · \(row.serverID)").font(.rafu(11.5)).fixedSize()
                        }
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(1)
                        .help(row.workspaceKey)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.workspaceDisplayName), approved \(row.serverID)")
                    .accessibilityValue(row.workspaceKey)
                    Spacer(minLength: 0)
                    Button("Revoke") {
                        preview?.leave(.trustedWorkspaces)
                        revoke(row)
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityLabel(
                        "Revoke \(row.serverID) in \(row.workspaceDisplayName)"
                    )
                    .onHover {
                        preview?.hover(
                            .trustedWorkspaces, value: .choice(row.id), isInside: $0)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .onHover { if !$0 { preview?.leave(.trustedWorkspaces) } }
    }
}
