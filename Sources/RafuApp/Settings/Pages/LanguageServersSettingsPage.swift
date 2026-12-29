import SwiftUI

/// Settings ▸ Language Servers: servers, packs and trusted workspaces.
struct LanguageServersSettingsPage: View {
    private let model: LanguageServersCatalogModel?
    private let trust: WorkspaceTrustSettingsModel?
    private let preview: SettingsPreviewModel

    /// The parameters are for tests and pictures.
    init(
        model: LanguageServersCatalogModel? = nil, trust: WorkspaceTrustSettingsModel? = nil,
        preview: SettingsPreviewModel? = nil
    ) {
        self.model = model
        self.trust = trust
        self.preview = preview ?? SettingsPreviewModel()
    }

    var body: some View {
        SettingsPage(.languageServers) {
            LanguageServersSettingsSection(
                model: model ?? LanguageServersCatalogModel(),
                trust: trust ?? WorkspaceTrustSettingsModel(), preview: preview)
        }
    }
}

/// The words of the page, for each state.
nonisolated enum LanguageServersSettingsPresentation {
    typealias InstallState = LanguageServersCatalogModel.InstallState

    static func state(_ state: InstallState) -> String {
        switch state {
        case .notInstalled: "Not installed"
        case .installed(let version): "Installed · \(version)"
        case .availableViaToolchain: "Available with the toolchain"
        case .unavailableToolchain: "Toolchain not found"
        case .prerequisiteMissing: "Prerequisite missing"
        }
    }

    /// Without “typescriptreact” when “typescript” is there. The tooltip has all.
    static func languages(_ ids: [String]) -> String {
        ids.filter { id in !ids.contains { "\($0)react" == id } }.joined(separator: ", ")
    }

    static func size(_ source: ServerSource?) -> String {
        guard let source else { return "—" }
        guard let bytes = source.estimatedBytes else { return "Unknown" }
        return Int64(bytes).formatted(.byteCount(style: .file))
    }

    /// The word in place of a button when Rafu cannot install the server.
    static func need(_ descriptor: ServerDescriptor) -> (mark: String, help: String) {
        if descriptor.prerequisites.contains(.xcodeToolchain) {
            return ("Needs Xcode", "Install Xcode to use \(descriptor.displayName).")
        }
        if descriptor.id == "gopls" {
            return ("Needs Go", "Install the Go toolchain and gopls to use it.")
        }
        return ("Not available", "Rafu did not find \(descriptor.displayName) on this Mac.")
    }

    /// A file of the user: Rafu has nothing to download again or to delete.
    static func isLocalFile(_ descriptor: ServerDescriptor) -> Bool {
        descriptor.source?.url.isFileURL == true
    }

    static func pack(_ serverIDs: [String], states: [String: InstallState]) -> String {
        let installed = serverIDs.count {
            if case .installed = states[$0] { true } else { false }
        }
        return "\(serverIDs.formatted(.list(type: .and).locale(.init(identifier: "en_US")))) · "
            + "\(installed) of \(serverIDs.count) installed"
    }

    static func trusted(isEmpty: Bool) -> String {
        isEmpty
            ? "No workspace has approved a language server."
            : "A server runs only in these workspaces."
    }

    static let customServer = "From a download or from a file on this Mac."

    static func uninstall(_ name: String) -> String {
        "Rafu deletes \(name) from this Mac. You can install it again."
    }

    static func remove(_ name: String) -> String {
        "Rafu removes \(name) from your custom servers. The files of the server stay on this Mac."
    }
}
