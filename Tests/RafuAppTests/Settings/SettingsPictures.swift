import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. Draws the Settings window for the pictures beside the
/// design.
///
/// - `RAFU_SETTINGS_PICTURES`: the folder for the pictures.
/// - `RAFU_SETTINGS_SIZE`: `standard` (default), `large` or `larger`.
/// - `RAFU_SETTINGS_SHOTS`: draws only the pictures whose name starts with it.
///
/// Run it with `CFFIXED_USER_HOME` on an empty folder, so that no page reads a
/// file or a default of the user. The suite does nothing without it. Usage and
/// Permissions are not here: they ask for accounts and for macOS permissions.
@Suite("Pictures of the Settings window", .serialized)
@MainActor
struct SettingsPictures {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private nonisolated static let folder = environment["RAFU_SETTINGS_PICTURES"]
    private nonisolated static let isOn =
        folder != nil && environment["CFFIXED_USER_HOME"]?.isEmpty == false
    private nonisolated static let only = environment["RAFU_SETTINGS_SHOTS"] ?? ""
    private static let height: CGFloat = 678

    init() {
        // The argument domain is volatile: nothing is written.
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        domain[AppearanceOption.interfaceTextSize.key] =
            Self.environment["RAFU_SETTINGS_SIZE"] ?? "standard"
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    @Test("Draws the pages", .enabled(if: isOn, "only with RAFU_SETTINGS_PICTURES"))
    func pages() async throws {
        for pane in SettingsPane.allCases where pane != .usage && pane != .permissions {
            for width in [SettingsPresentationLayout.windowWidth, 640] {
                let name = pane.rawValue + (width == 640 ? "-narrow" : "")
                try await Self.draw(name, width: width, window: SettingsWindowModel(pane: pane))
            }
        }
    }

    @Test("Draws the search", .enabled(if: isOn, "only with RAFU_SETTINGS_PICTURES"))
    func search() async throws {
        for (name, query) in [
            ("canvas", "canvas"), ("agent", "agent"), ("none", "zebra"),
        ] {
            for width in [SettingsPresentationLayout.windowWidth, 640] {
                let window = SettingsWindowModel()
                window.query = query
                try await Self.draw(
                    "search-\(name)" + (width == 640 ? "-narrow" : ""), width: width, window: window
                )
            }
        }
    }

    @Test(
        "Draws a row that a request opened", .enabled(if: isOn, "only with RAFU_SETTINGS_PICTURES"))
    func reveal() async throws {
        for (pane, row) in [
            (SettingsPane.voice, SettingsRowID.debugTranscript), (.notch, .liveActivity),
            (.languageServers, .trustedWorkspaces),
        ] {
            let window = SettingsWindowModel(pane: pane)
            window.show(pane, row: row)
            try await Self.draw("reveal-\(row)", width: 900, window: window)
        }
        let window = SettingsWindowModel()
        window.query = "replies on the board"
        window.openCurrentResult()
        try await Self.draw("reveal-replies", width: 900, window: window)
    }

    /// The shared rows, which the pages use one after the other.
    @Test("Draws the shared rows", .enabled(if: isOn, "only with RAFU_SETTINGS_PICTURES"))
    func components() async throws {
        for (name, isPreview) in [("rows", false), ("rows-preview", true)] {
            for width in [SettingsPresentationLayout.windowWidth, 640] {
                let window = SettingsWindowModel(pane: .ensemble)
                window.toggleAdvanced(SettingsRowID.floatingPill.info.sectionID)
                let preview = SettingsPreviewModel()
                if isPreview { preview.hover(.fullAccess, value: .flag(true), isInside: true) }
                try await Self.drawView(
                    name + (width == 640 ? "-narrow" : ""), width: width, height: 1_150
                ) {
                    SettingsWindowFrame(window: window) { _ in SettingsRowGallery() }
                        .environment(preview)
                        .navigationTitle("Ensemble")
                }
            }
        }
    }

    private static func draw(
        _ name: String, width: CGFloat, window model: SettingsWindowModel
    ) async throws {
        try await drawView(name, width: width) { RafuSettingsView(window: model) }
    }

    private static func drawView(
        _ name: String, width: CGFloat, height: CGFloat = height,
        @ViewBuilder _ content: () -> some View
    ) async throws {
        guard name.hasPrefix(only) else { return }
        let folder = URL(filePath: try #require(folder))
        _ = NSApplication.shared
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let suite = TestDefaultsSuite.name("settings-pictures")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            defaults.set(theme.name.lowercased(), forKey: "themeChoice")
            let host = NSHostingController(
                rootView: content()
                    .frame(width: width, height: height)
                    .rafuTheme(theme)
                    .environment(\.colorScheme, theme.colorScheme)
                    .environment(\.readsThemeFolder, false)
                    .rafuTypeScope()
                    .defaultAppStorage(defaults))
            host.sceneBridgingOptions = [.title]
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            window.contentViewController = host
            window.setContentSize(CGSize(width: width, height: height))
            await PreviewRig.settle(host.view, 40)
            let frame = try #require(host.view.superview)
            let bitmap = try #require(PreviewRig.draw(frame))
            try #require(bitmap.representation(using: .png, properties: [:])).write(
                to: folder.appending(path: "\(name)-\(theme.name.lowercased()).png"))
        }
    }
}

/// Each shared part one time, with fixed values.
private struct SettingsRowGallery: View {
    var body: some View {
        SettingsPage(.ensemble) {
            SettingsSection("What agents may do") {
                SettingsRow(.agentControl, text: "In the header of each Ensemble.") {
                    SettingsValueText("Off, Ask or Allow")
                }
                SettingsSwitchRow(
                    .channelPrompt, isOn: .constant(true),
                    text: "Only in an Ensemble set to Allow. Rafu presses Return one time.")
                SettingsSwitchRow(
                    .antigravityTrust, isOn: .constant(true),
                    text:
                        "Rafu presses Return one time. In an Ensemble, only when it is set to Allow."
                )
                SettingsSwitchRow(
                    .fullAccess, isOn: .constant(false), text: "Rafu refuses each request.")
                SettingsLinkRow(.agentsReadMeetings, value: "Off")
            }
            SettingsSection("Images from the web", picturePlace: .beside) {
                SettingsChoiceRow(
                    .webImages,
                    choices: [
                        CustomizeSegment(id: "off", title: "Off"),
                        CustomizeSegment(id: "ask", title: "Ask"),
                        CustomizeSegment(id: "always", title: "Always allow"),
                    ], selection: "ask", text: "One time for each Ensemble."
                ) { _ in }
                SettingsAdvanced([.trustedImageHosts]) { EmptyView() }
            } picture: {
                SettingsPicture(result: "One request leaves this Mac.") {
                    Text("images.example").font(.rafu(11.5)).padding(8)
                }
            }
            // On the page itself, because it has a surface of its own.
            SettingsStateBox(
                .needsKey, text: "Voice uses OpenAI. Add a key first.",
                button: .init("Add a Key") {})
            SettingsSection("Voice") {
                SettingsChoiceRow(
                    .backendModel,
                    choices: [
                        CustomizeSegment(id: "a", title: "Small"),
                        CustomizeSegment(id: "b", title: "Large"),
                    ],
                    selection: "a", reason: "Voice needs an OpenAI key."
                ) { _ in }
                SettingsSwitchRow(
                    .shareTerminalOutput, isOn: .constant(false),
                    reason: "Voice needs an OpenAI key."
                )
                SettingsAdvanced([.floatingPill]) {
                    SettingsSwitchRow(.floatingPill, isOn: .constant(false))
                }
                SettingsRowDetails(info: SettingsRowID.meetingSummary.info).padding(8)
            }
        } picture: {
            SettingsPicture(
                result: "Rafu shows the request and waits for you.",
                fact: "Each change can be undone."
            ) {
                CustomizeSegments(
                    title: "An agent asks for",
                    segments: [
                        CustomizeSegment(id: "note", title: "A note"),
                        CustomizeSegment(id: "full", title: "Full access"),
                    ], selection: "note"
                ) { _ in }
            } drawing: {
                Text("Codex: add note “Release steps”").font(.rafu(12)).padding(14)
            }
        }
    }
}
