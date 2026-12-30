import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run, as `SettingsPictures`: the states of the Ensemble and
/// the Agents page for the pictures beside the design. Invented values only.
@Suite("Pictures of the Ensemble and Agents pages", .serialized)
@MainActor
struct EnsembleAndAgentsPictures {
    private static let widths: [(String, CGFloat)] = [("", 900), ("-narrow", 640)]

    @Test("Draws the Ensemble page", .enabled(if: SettingsPictures.isOn))
    func ensemble() async throws {
        _ = SettingsPictures()
        try await draw("ens-default")
        try await draw("ens-hover-full") { preview, _, _ in
            preview.hover(.fullAccess, value: .flag(true), isInside: true)
        }
        try await draw("ens-after-full") { preview, defaults, _ in
            defaults.set(true, forKey: CanvasFullAccessPreference.key)
            preview.changed(.fullAccess)
        }
        try await draw("ens-trust") { preview, _, _ in preview.changed(.antigravityTrust) }
        try await draw("ens-channel-off") { preview, defaults, _ in
            defaults.set(false, forKey: CanvasChannelPromptPreference.key)
            preview.changed(.channelPrompt)
        }
        try await draw("ens-images", showsAdvanced: true) { preview, _, images in
            images.setMode(.always)
            await images.add(
                HostPattern(kind: .exact, base: "images.example.com"), source: .settings)
            await images.add(HostPattern(kind: .wildcard, base: "example.org"), source: .confirm)
            preview.changed(.webImages)
        }
    }

    @Test("Draws the row that deletes the saved views", .enabled(if: SettingsPictures.isOn))
    func savedViews() async throws {
        _ = SettingsPictures()
        let rig = try await ChatRichToolRig()
        rig.feed.sessions = [rig.board.cards[0].id: "s1"]
        for name in ["dash", "table", "form"] { try await rig.make(name) }
        for (suffix, width) in Self.widths {
            let window = SettingsWindowModel(pane: .ensemble)
            window.show(.ensemble, row: .savedViews)
            try await SettingsPictures.drawView("ens-saved-views" + suffix, width: width) {
                SettingsWindowFrame(window: window) { _ in EnsembleSettingsPage(views: rig.views) }
                    .navigationTitle("Ensemble")
            }
        }
        try await SettingsPictures.drawView("ens-saved-views-question", width: 480, height: 320) {
            RafuConfirmPopup(
                symbol: "trash", title: "Delete all saved views?",
                message: EnsembleSettingsPresentation.deleteSavedViews,
                actions: [.init("Delete Saved Views", isDestructive: true) {}]
            ) {}
        }
    }

    @Test("Draws the folders with shared pictures", .enabled(if: SettingsPictures.isOn))
    func sharedPictureFolders() async throws {
        _ = SettingsPictures()
        let suite = TestDefaultsSuite.name("shared-folders-picture")
        defer { TestDefaultsSuite.remove(suite) }
        let list = ChatSharedFolderList(
            defaults: try #require(UserDefaults(suiteName: suite)), home: "/Users/ann")
        list.allowByClick("/Users/ann/Pictures/comparisons")
        list.allowByClick("/Users/ann/Documents/Launch/Screenshots")
        for (suffix, width) in Self.widths {
            let window = SettingsWindowModel(pane: .ensemble)
            window.show(.ensemble, row: .sharedPictureFolders)
            try await SettingsPictures.drawView("ens-shared-folders" + suffix, width: width) {
                SettingsWindowFrame(window: window) { _ in EnsembleSettingsPage(folders: list) }
                    .navigationTitle("Ensemble")
            }
        }
    }

    @Test("Draws the Agents page", .enabled(if: SettingsPictures.isOn))
    func agents() async throws {
        _ = SettingsPictures()
        for (name, showsEmail, showsAdvanced) in [
            ("agents-default", false, false), ("agents-email", true, true),
        ] {
            for (suffix, width) in Self.widths {
                let window = SettingsWindowModel(pane: .agents)
                if showsAdvanced { window.toggleAdvanced(SettingsRowID.agentSkills.info.sectionID) }
                let suite = TestDefaultsSuite.name("agents-picture")
                defer { TestDefaultsSuite.remove(suite) }
                let defaults = try #require(UserDefaults(suiteName: suite))
                defaults.set(showsEmail, forKey: AgentProfileEmailPreference.key)
                try await SettingsPictures.drawView(name + suffix, width: width, height: 760) {
                    SettingsWindowFrame(window: window) { _ in AgentsSettingsPage() }
                        .navigationTitle("Agents")
                        .defaultAppStorage(defaults)
                }
            }
        }
    }

    /// Each scene in each Agent control, with the switches on and then off.
    @Test("Draws each state of the picture", .enabled(if: SettingsPictures.isOn))
    func states() async throws {
        for isOn in [true, false] {
            try await SettingsPictures.drawView(
                "ens-states-\(isOn ? "on" : "off")", width: 1_500, height: 1_160
            ) {
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    ForEach(SmallEnsembleScene.allCases, id: \.self) { scene in
                        GridRow {
                            ForEach(CanvasAgentControlMode.allCases, id: \.self) { control in
                                let settings = SmallEnsembleSettings(
                                    answersChannel: isOn, trustsAntigravity: isOn,
                                    allowsFullAccess: isOn,
                                    images: [.off: .off, .ask: .ask, .allow: .always][control]!)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(scene.title) · \(control.title)").font(.rafu(11))
                                    SmallEnsembleDrawing(
                                        description: SmallEnsembleDescription(
                                            .init(scene: scene, control: control),
                                            settings: settings))
                                }
                            }
                        }
                    }
                }
                .padding(EdgeInsets(top: 40, leading: 14, bottom: 14, trailing: 14))
            }
        }
    }

    private func draw(
        _ name: String, showsAdvanced: Bool = false,
        prepare:
            @MainActor (SettingsPreviewModel, UserDefaults, RemoteImageTrustModel) async -> Void = {
                _, _, _ in
            }
    ) async throws {
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("ensemble-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "rafu-picture-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let images = RemoteImageTrustModel(
                fileURL: folder.appending(path: "image-trust.json"), defaults: defaults,
                revocation: RemoteImageRevocation())
            let preview = SettingsPreviewModel()
            await prepare(preview, defaults, images)
            let window = SettingsWindowModel(pane: .ensemble)
            if showsAdvanced {
                window.toggleAdvanced(SettingsRowID.trustedImageHosts.info.sectionID)
            }
            try await SettingsPictures.drawView(name + suffix, width: width, height: 760) {
                SettingsWindowFrame(window: window) { _ in
                    EnsembleSettingsPage(images: images, preview: preview)
                }
                .navigationTitle("Ensemble")
                .defaultAppStorage(defaults)
            }
        }
    }
}
