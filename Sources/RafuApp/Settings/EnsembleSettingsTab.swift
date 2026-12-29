import RafuCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Ensemble ▸ What agents may do: the two questions that Rafu can
/// answer, and the switch for agents with full access. The two risky rows
/// keep their marks and are never in Advanced.
struct EnsembleRulesSettingsSection: View {
    @AppStorage(CanvasChannelPromptPreference.key) private var confirmsChannelPrompt = true
    @AppStorage(CanvasFullAccessPreference.key) private var allowsFullAccessAgents = false
    @AppStorage(AntigravityFolderTrustPreference.key) private var trustsAntigravityFolder = true
    @AppStorage(MeetingPreferenceKeys.agentAccess) private var meetingAccess = MeetingAgentAccess
        .defaultValue

    var body: some View {
        SettingsSection(SettingsRowID.agentControl.info.section) {
            SettingsRow(.agentControl, text: EnsembleSettingsPresentation.agentControl) {
                SettingsValueText(EnsembleSettingsPresentation.agentControlValue).fixedSize()
            }
            SettingsSwitchRow(
                .channelPrompt, isOn: $confirmsChannelPrompt,
                text: EnsembleSettingsPresentation.channelPrompt(confirmsChannelPrompt))
            SettingsSwitchRow(
                .antigravityTrust, isOn: $trustsAntigravityFolder,
                text: EnsembleSettingsPresentation.antigravityTrust(trustsAntigravityFolder))
            SettingsSwitchRow(
                .fullAccess, isOn: $allowsFullAccessAgents,
                text: EnsembleSettingsPresentation.fullAccess(allowsFullAccessAgents))
            SettingsLinkRow(
                .agentsReadMeetings,
                value: EnsembleSettingsPresentation.value(meetingAccess == .on))
        }
    }
}

/// Settings ▸ Agents ▸ Skills: the Rafu skills for the skills folder of
/// another agent. Claude Code, Codex and Antigravity get them (and
/// Antigravity its tool entry) with Connect in the Agents pane.
struct AgentSkillSettingsSection: View {
    @State private var model = EnsembleSettingsModel()
    @State private var isFolderImporterPresented = false
    @State private var installTask: Task<Void, Never>?

    var body: some View {
        SettingsSection(SettingsRowID.agentSkills.info.section) {
            SettingsAdvanced([.agentSkills]) { row }
        }
        // On the section and not on the row: a closed fold must not stop an
        // install, and must not take the question away.
        .task { await model.load() }
        .onDisappear { installTask?.cancel() }
        .fileImporter(
            isPresented: $isFolderImporterPresented,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let directory = urls.first else { return }
                startInstall(at: .custom(directory), requiresSecurityScope: true)
            case .failure(let error):
                model.reportFileImporterError(error)
            }
        }
        .fileDialogMessage(
            "Choose a skills folder. Rafu creates \(AgentsSettingsPresentation.skillList) inside it."
        )
        .fileDialogConfirmationLabel("Install Here")
        .sheet(isPresented: pendingReplacementPresented) {
            if let pending = model.pendingReplacement {
                RafuConfirmPopup(
                    title: "Replace existing skill files?",
                    message:
                        "Rafu replaces only the \(AgentsSettingsPresentation.skillList) skill files after this confirmation.",
                    actions: [
                        .init(
                            "Replace \(pending.conflicts.count) Existing File(s)",
                            isDestructive: true
                        ) {
                            startInstall(
                                at: pending.destination,
                                replaceConfirmed: true,
                                requiresSecurityScope: pending.requiresSecurityScope)
                            // The confirmation is answered; the install task
                            // owns the outcome.
                            model.clearPendingReplacement()
                        }
                    ]
                ) {
                    model.clearPendingReplacement()
                }
            }
        }
    }

    private var row: some View {
        SettingsRow(
            .agentSkills, text: AgentsSettingsPresentation.agentSkills,
            control: {
                HStack(spacing: 6) {
                    if model.loadState == .loading || model.isInstalling {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(
                                model.isInstalling
                                    ? "Installing agent skills" : "Reading the skills of Rafu")
                    }
                    Button("Install to Folder…") { isFolderImporterPresented = true }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help(
                            "Choose the skills folder of another agent. Rafu creates \(AgentsSettingsPresentation.skillList) inside it."
                        )
                        .disabled(model.loadState != .ready || model.isInstalling)
                }
            }, actions: { EmptyView() },
            below: {
                if let message = model.operationMessage {
                    SettingsNoticeLine(symbol: "checkmark.circle", text: message)
                }
                if let message = model.errorMessage {
                    SettingsNoticeLine(symbol: "exclamationmark.triangle", text: message)
                }
            })
    }

    private var pendingReplacementPresented: Binding<Bool> {
        Binding(
            get: { model.pendingReplacement != nil },
            set: { presented in
                if !presented {
                    model.clearPendingReplacement()
                }
            })
    }

    private func startInstall(
        at destination: ConductorSkillDestination,
        replaceConfirmed: Bool = false,
        requiresSecurityScope: Bool = false
    ) {
        installTask?.cancel()
        installTask = Task {
            await model.install(
                at: destination,
                replaceConfirmed: replaceConfirmed,
                requiresSecurityScope: requiresSecurityScope)
        }
    }
}

/// The result of an action, or a problem, below a row.
struct SettingsNoticeLine: View {
    @Environment(\.rafuTheme) private var theme
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textPrimary)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
@Observable
final class EnsembleSettingsModel {
    typealias CatalogProvider = @MainActor () throws -> ConductorBundledSkillCatalog
    typealias CatalogsProvider = @MainActor () throws -> [ConductorBundledSkillCatalog]

    enum LoadState: Equatable {
        case idle
        case loading
        case ready
        case failed
    }

    struct PendingReplacement: Equatable {
        let destination: ConductorSkillDestination
        let conflicts: [String]
        let requiresSecurityScope: Bool
    }

    private(set) var loadState = LoadState.idle
    private(set) var metadata: ConductorBundledSkillMetadata?
    private(set) var isInstalling = false
    private(set) var operationMessage: String?
    private(set) var errorMessage: String?
    private(set) var pendingReplacement: PendingReplacement?

    @ObservationIgnored private let catalogProvider: CatalogProvider
    @ObservationIgnored private let otherCatalogsProvider: CatalogsProvider
    @ObservationIgnored private let homeDirectory: URL
    /// The first skill's installer first, then the others.
    @ObservationIgnored private var installers: [ConductorSkillInstaller] = []

    /// The skill folders one install writes.
    var skillNames: [String] { ConductorBundledSkillCatalog.skills.map(\.identifier) }

    /// Construction is presentation-state only. The providers are not
    /// called until the Settings section's `.task` invokes `load()`.
    /// `catalogProvider` gives the first skill (its metadata is shown);
    /// `otherCatalogsProvider` gives the skills installed beside it.
    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        catalogProvider: @escaping CatalogProvider = {
            try ConductorBundledSkillCatalog.bundled()
        },
        otherCatalogsProvider: @escaping CatalogsProvider = {
            Array(try ConductorBundledSkillCatalog.bundledSkills().dropFirst())
        }
    ) {
        self.homeDirectory = homeDirectory
        self.catalogProvider = catalogProvider
        self.otherCatalogsProvider = otherCatalogsProvider
    }

    func load() async {
        guard installers.isEmpty, loadState != .loading else { return }
        loadState = .loading
        errorMessage = nil
        do {
            let catalogs = [try catalogProvider()] + (try otherCatalogsProvider())
            let installers = catalogs.map {
                ConductorSkillInstaller(catalog: $0, homeDirectory: homeDirectory)
            }
            let metadata = try await installers[0].metadata()
            for other in installers.dropFirst() { _ = try await other.metadata() }
            try Task.checkCancellation()
            self.installers = installers
            self.metadata = metadata
            loadState = .ready
        } catch is CancellationError {
            loadState = .idle
        } catch {
            loadState = .failed
            errorMessage =
                (error as? LocalizedError)?.errorDescription
                ?? "Rafu could not read the bundled agent skill."
        }
    }

    func install(
        at destination: ConductorSkillDestination,
        replaceConfirmed: Bool = false,
        requiresSecurityScope: Bool = false
    ) async {
        guard !isInstalling, !installers.isEmpty else { return }
        isInstalling = true
        operationMessage = nil
        errorMessage = nil
        defer { isInstalling = false }

        let securityScopedURL: URL? =
            if requiresSecurityScope, case .custom(let url) = destination {
                url
            } else {
                nil
            }
        let accessed = securityScopedURL?.startAccessingSecurityScopedResource() ?? false
        defer {
            if accessed {
                securityScopedURL?.stopAccessingSecurityScopedResource()
            }
        }

        do {
            // Ask about every skill before writing any of them.
            if !replaceConfirmed {
                var conflicts: [String] = []
                for installer in installers {
                    conflicts += try await installer.conflicts(at: destination).map {
                        "\(installer.skillIdentifier)/\($0)"
                    }
                }
                try Task.checkCancellation()
                if !conflicts.isEmpty {
                    pendingReplacement = PendingReplacement(
                        destination: destination,
                        conflicts: conflicts,
                        requiresSecurityScope: requiresSecurityScope)
                    return
                }
            }
            var results: [ConductorSkillInstallationResult] = []
            for installer in installers {
                let result = try await installer.install(
                    at: destination,
                    existingFilePolicy: replaceConfirmed
                        ? .replaceConfirmed
                        : .requireConfirmation)
                try Task.checkCancellation()
                if result.requiresConfirmation {
                    // A file appeared after the check above.
                    pendingReplacement = PendingReplacement(
                        destination: destination,
                        conflicts: result.conflicts.map { "\(installer.skillIdentifier)/\($0)" },
                        requiresSecurityScope: requiresSecurityScope)
                    return
                }
                results.append(result)
            }
            pendingReplacement = nil
            operationMessage = Self.installedMessage(results)
        } catch is CancellationError {
            return
        } catch {
            errorMessage =
                (error as? LocalizedError)?.errorDescription
                ?? "Rafu could not install the agent skill."
        }
    }

    /// "Installed at <first skill folder> and 1 more beside it: N written, …".
    static func installedMessage(_ results: [ConductorSkillInstallationResult]) -> String {
        let place = results.first?.destinationDescription ?? ""
        let others = results.count - 1
        let beside = others > 0 ? " and \(others) more beside it" : ""
        return "Installed at \(place)\(beside): "
            + "\(results.reduce(0) { $0 + $1.created.count }) written, "
            + "\(results.reduce(0) { $0 + $1.replaced.count }) replaced, "
            + "\(results.reduce(0) { $0 + $1.unchanged.count }) skipped."
    }

    func clearPendingReplacement() {
        pendingReplacement = nil
    }

    func reportFileImporterError(_ error: any Error) {
        errorMessage = error.localizedDescription
    }
}
