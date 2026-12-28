import AppKit
import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("What's New: when it opens")
struct WhatsNewPolicyTests {
    private func opens(
        _ change: AppVersionChange = .changed(from: "0.1.38-beta", to: "0.1.39-beta"),
        isLightning: Bool = false, introduced: Bool = true, shown: String? = nil,
        content: [String] = ["0.1.39-beta"]
    ) -> Bool {
        WhatsNewPolicy.opensAfterLaunch(
            change: change, isLightning: isLightning, introductionIsComplete: introduced,
            lastShownVersion: shown, contentVersions: content)
    }

    @Test("An update opens it, and each other case does not")
    func cases() {
        #expect(opens())
        #expect(opens(shown: "0.1.38-beta"))
        #expect(!opens(shown: "0.1.39-beta"))
        #expect(!opens(isLightning: true))
        #expect(!opens(introduced: false))
        #expect(!opens(content: ["0.1.38-beta"]))
        #expect(!opens(.unchanged(current: "0.1.39-beta")))
        #expect(!opens(.firstLaunch(current: "0.1.39-beta")))
        #expect(!opens(.changed(from: "0.1.40", to: "0.1.39-beta")))
        #expect(!opens(.changed(from: "0.1.38-beta", to: "not a version")))
    }

    @Test("The menu shows this version, else the newest one")
    func menuVersion() {
        let versions = ["0.1.39-beta", "0.1.41", "notes", "0.1.40-beta"]
        #expect(
            WhatsNewPolicy.versionToShow(current: "0.1.40-beta", contentVersions: versions)
                == "0.1.40-beta")
        #expect(
            WhatsNewPolicy.versionToShow(current: "0.1.0-dev", contentVersions: versions)
                == "0.1.41")
        #expect(WhatsNewPolicy.versionToShow(current: "0.1.40", contentVersions: []) == nil)
    }
}

@Suite("What's New: the content")
struct WhatsNewContentTests {
    private func content(_ page: String) throws -> WhatsNewContent {
        try WhatsNewContent.decode(Data(#"{"features": [\#(page)]}"#.utf8))
    }

    private func page(_ media: String, buttons: String = "[]") -> String {
        """
        {"id": "a", "symbol": "star", "name": "A", "title": "A", "text": "A", "picture": "A",
         \(media), "buttons": \(buttons)}
        """
    }

    @Test("A button with an unknown action is left out")
    func unknownAction() throws {
        let buttons = """
            [{"title": "Go", "action": "openChat", "main": true},
             {"title": "No", "action": "runShell"}]
            """
        let page = try #require(
            content(page(#""scene": "note""#, buttons: buttons)).features.first)
        #expect(page.buttons.map(\.action) == [.openChat])
        #expect(page.buttons.first?.isMain == true)
        #expect(page.media == .scene(.note))
    }

    @Test("A bad file is refused")
    func refusals() {
        #expect(throws: WhatsNewContent.Failure.badStillName("../a")) {
            try content(page(#""stills": ["../a"]"#))
        }
        #expect(throws: WhatsNewContent.Failure.noMedia("a")) {
            try content(page(#""stills": []"#))
        }
        #expect(throws: WhatsNewContent.Failure.noFeatures) { try content("") }
        #expect(throws: WhatsNewContent.Failure.tooLarge) {
            try WhatsNewContent.decode(Data(count: WhatsNewContent.maximumBytes + 1))
        }
        #expect(throws: DecodingError.self) { try content(page(#""scene": "video""#)) }
    }

    /// The same rules as `release_checks.py check-whats-new`, with the symbols.
    @Test("Each version in the app is complete")
    @MainActor
    func bundled() throws {
        let assets = WhatsNewAssets.bundled
        let versions = assets.versions()
        #expect(!versions.isEmpty)
        for version in versions {
            let content = try #require(assets.content(of: version))
            #expect(Set(content.features.map(\.id)).count == content.features.count)
            #expect(WhatsNewView.changesURL(version) != nil)
            var bytes = 0
            for page in content.features {
                #expect(page.buttons.count(where: \.isMain) <= 1)
                switch RafuGlyph(whatsNew: page.symbol) {
                case .system(let name):
                    #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
                case .custom(let name): #expect(RafuGlyphAssets.source(named: name) != nil)
                }
                for text in [page.name, page.title, page.text, page.picture, page.footnote ?? ""] {
                    #expect(!text.contains("Canvas") && !text.contains("Conductor"))
                }
                guard case .stills(let names) = page.media else { continue }
                for name in names {
                    for grade in [OnboardingGrade.indigo, .khadi] {
                        let url = assets.stillURL(name, version: version, grade: grade)
                        let data = try #require(try? Data(contentsOf: url), "missing \(url)")
                        #expect(NSImage(data: data) != nil)
                        bytes += data.count
                    }
                }
            }
            #expect(bytes <= WhatsNewContent.maximumPictureBytes)
        }
    }
}

@Suite("What's New: the store and the motion")
@MainActor
struct WhatsNewStoreTests {
    private func store(
        _ defaults: UserDefaults, change: AppVersionChange
    ) throws -> WhatsNewStore {
        WhatsNewStore(
            assets: .bundled, change: { change }, isLightning: false,
            introductionIsComplete: { true }, defaults: defaults)
    }

    @Test("It opens one time for a version, and the key is written when it shows")
    func onlyOnce() throws {
        let name = TestDefaultsSuite.name("whats-new-store")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let version = try WhatsNewPictures.release().version
        let update = AppVersionChange.changed(from: "0.0.1", to: version)
        let first = try store(defaults, change: update)
        #expect(first.takeOffer())
        #expect(first.isAfterUpdate)
        // A second workspace window.
        #expect(!first.takeOffer())
        #expect(defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey) == nil)
        first.windowAppeared()
        #expect(defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey) == version)
        #expect(try !store(defaults, change: update).takeOffer())
    }

    @Test("A build with no content of its own shows the newest, and writes no key")
    func menuOfAnotherVersion() throws {
        let name = TestDefaultsSuite.name("whats-new-menu")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let store = try store(defaults, change: .unchanged(current: "0.1.0-dev"))
        store.windowAppeared()
        #expect(store.release != nil)
        #expect(!store.isAfterUpdate)
        #expect(defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey) == nil)
    }

    /// Ends each sleep at once and keeps its length.
    private final class QuickClock: Clock {
        typealias Instant = ContinuousClock.Instant
        let slept = Mutex<[Duration]>([])
        var now: Instant { ContinuousClock.now }
        var minimumResolution: Duration { .zero }
        func sleep(until deadline: Instant, tolerance: Duration?) async throws {
            slept.withLock { $0.append(now.duration(to: deadline)) }
        }
    }

    @Test("The motion of a page ends, and the button plays it again")
    func playback() async {
        let timeline = WhatsNewTimeline(steps: [3, 1], passes: 2, end: 1)
        let clock = QuickClock()
        let playback = WhatsNewPlayback()
        playback.begin(timeline)
        await playback.play(timeline, clock: clock)
        #expect(clock.slept.withLock(\.count) == 4)
        #expect(playback.step == 1)
        #expect(playback.hasEnded && playback.isStopped)
        let run = playback.run
        playback.toggle()
        #expect(!playback.isStopped && playback.run > run)
        playback.toggle()
        #expect(playback.isPaused)
        // Another page does not end the pause.
        playback.begin(timeline)
        #expect(playback.isStopped && playback.step == 0)
    }

    @Test("Each page that moves has an end in less than a minute")
    func timelines() throws {
        for page in try WhatsNewPictures.release().content.features {
            guard let timeline = WhatsNewTimeline(page.media) else { continue }
            #expect(timeline.steps.reduce(0, +) * Double(timeline.passes) < 60)
            #expect(timeline.steps.indices.contains(timeline.end))
            #expect(timeline.steps.indices.contains(timeline.still))
        }
    }

    @Test("Undo belongs to the change of this window only")
    func undoMarker() throws {
        let name = TestDefaultsSuite.name("whats-new-undo")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(
            defaults: try #require(UserDefaults(suiteName: name)), system: .init())
        settings.choose(.playful)
        #expect(settings.choose(.rafu))
        let mine = settings.changeSerial
        settings.set(.density, to: .text("comfortable"))
        #expect(settings.changeSerial != mine)
        settings.undo()
        #expect(settings.changeSerial != mine)
        // No change, no new number.
        let last = settings.changeSerial
        settings.choose(.rafu)
        #expect(settings.changeSerial == last)
    }
}

@Suite("What's New: the buttons", .serialized)
@MainActor
struct WhatsNewActionTests {
    private final class Record {
        var shown = 0
        var opened = 0
        var asked = 0
    }

    @MainActor
    private struct Rig {
        let actions: WhatsNewActions
        let record = Record()
        let modes: CanvasViewModeStore
        let settings: AppearanceSettings
        let fields = CanvasMessageFieldStates()

        init(_ session: WorkspaceSession?, suite: String) throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            modes = CanvasViewModeStore(defaults: defaults)
            settings = AppearanceSettings(defaults: defaults, system: .init())
            let record = record
            actions = WhatsNewActions(
                frontSession: { session }, showWindow: { _ in record.shown += 1 },
                openWorkspaceWindow: { record.opened += 1 },
                chooseFolder: { _ in record.asked += 1 }, modes: modes, fields: fields,
                settings: settings)
        }
    }

    private func withSuite(_ body: (String) async throws -> Void) async throws {
        let name = TestDefaultsSuite.name("whats-new-actions")
        defer { TestDefaultsSuite.remove(name) }
        try await body(name)
    }

    @Test("With no window or no folder it asks for a folder")
    func noFolder() async throws {
        try await withSuite { suite in
            let none = try Rig(nil, suite: suite)
            #expect(await none.actions.openChat() == .message(WhatsNewActions.folderFirst))
            #expect(none.record.opened == 1)
            let disk = CanvasPersistenceStore(
                directory: CanvasTerminalScratchFolder().url.appending(path: "state"))
            let empty = try Rig(CanvasTerminalStartFixture.makeSession(disk), suite: suite)
            #expect(await empty.actions.newNote() == .message(WhatsNewActions.folderFirst))
            #expect(empty.record.asked == 1)
        }
    }

    @Test("On an open Ensemble: chat, the message field and a note")
    func openBoard() async throws {
        try await withSuite { suite in
            let fixture = try await CanvasTerminalStartFixture()
            let rig = try Rig(fixture.session, suite: suite)
            let board = fixture.board
            #expect(await rig.actions.openChat() == .done)
            #expect(rig.modes.mode(for: board.id) == .chat)

            rig.settings.set(.boardMessageField, to: .flag(false))
            #expect(await rig.actions.focusMessageField() == .done)
            #expect(rig.modes.mode(for: board.id) == .board)
            #expect(rig.settings.effective.boardMessageField)
            #expect(rig.fields.state(for: board).wantsKeys)
            // A field that shows stays, unlike with the shortcut.
            #expect(await rig.actions.focusMessageField() == .done)
            #expect(rig.settings.effective.boardMessageField)

            let cards = board.cards.count
            #expect(await rig.actions.newNote() == .done)
            #expect(board.cards.count == cards + 1)
            #expect(rig.record.shown == 4)
        }
    }

    @Test("With no Ensemble open it makes one in a new workspace")
    func noBoard() async throws {
        try await withSuite { suite in
            let scratch = CanvasTerminalScratchFolder()
            let disk = CanvasPersistenceStore(directory: scratch.url.appending(path: "state"))
            let session = CanvasTerminalStartFixture.makeSession(disk)
            session.descriptor = WorkspaceDescriptor(
                displayName: "What's New test",
                location: .local(LocalWorkspaceReference(path: scratch.url.path)))
            session.spawnsHeadlessCanvasTerminals = false
            #expect(await session.canvas.configure(root: scratch.url))
            let rig = try Rig(session, suite: suite)
            #expect(await rig.actions.newNote() == .done)
            let board = try #require(session.selectedCanvas)
            #expect(board.cards.count == 1)
            #expect(session.canvas.library.count == 1)
        }
    }
}
