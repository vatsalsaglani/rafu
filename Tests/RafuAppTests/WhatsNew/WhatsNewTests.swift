import AppKit
import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("What's New: when it opens")
struct WhatsNewPolicyTests {
    private static let all = ["0.1.41-beta", "0.1.39-beta", "notes", "no-pages.json"]

    private func opens(
        _ change: AppVersionChange = .changed(from: "0.1.38-beta", to: "0.1.41-beta"),
        isLightning: Bool = false, introduced: Bool = true, shown: String? = nil,
        content: [String] = all
    ) -> [String]? {
        WhatsNewPolicy.versionsAfterLaunch(
            change: change, isLightning: isLightning, introductionIsComplete: introduced,
            lastShownVersion: shown, contentVersions: content)?.versions
    }

    @Test("An update shows each version that is new for the user")
    func updates() throws {
        #expect(opens() == ["0.1.41-beta", "0.1.39-beta"])
        #expect(opens(shown: "0.1.38-beta") == ["0.1.41-beta", "0.1.39-beta"])
        // The user saw 0.1.39: directly, or through 0.1.40 with no pages.
        for from in ["0.1.39-beta", "0.1.40-beta"] {
            #expect(
                opens(.changed(from: from, to: "0.1.41-beta"), shown: "0.1.39-beta")
                    == ["0.1.41-beta"])
        }
        // 0.1.40 showed no window to a user who came from 0.1.38, and stored nothing.
        for from in ["0.1.39-beta", "0.1.40-beta"] {
            #expect(
                opens(.changed(from: from, to: "0.1.41-beta")) == ["0.1.41-beta", "0.1.39-beta"])
        }
        // A user who installed a later version does not get the old pages.
        #expect(
            opens(
                .changed(from: "0.1.41-beta", to: "0.1.42-beta"),
                content: Self.all + ["0.1.42-beta"]) == ["0.1.42-beta"])
        // One version with pages in the range is sufficient.
        #expect(opens(.changed(from: "0.1.38-beta", to: "0.1.40-beta")) == ["0.1.39-beta"])
        // A stored value that is not a version does not count.
        #expect(opens(shown: "?") == ["0.1.41-beta", "0.1.39-beta"])
        let result = WhatsNewPolicy.versionsAfterLaunch(
            change: .changed(from: "0.1.40-beta", to: "0.1.41-beta"), isLightning: false,
            introductionIsComplete: true, lastShownVersion: "0.1.39-beta",
            contentVersions: Self.all)
        #expect(result?.floor == "0.1.39-beta")
    }

    @Test("Each other case opens nothing")
    func nothing() {
        #expect(opens(isLightning: true) == nil)
        #expect(opens(introduced: false) == nil)
        #expect(opens(content: ["0.1.38-beta", "0.1.42-beta"]) == nil)
        #expect(opens(.firstLaunch(current: "0.1.41-beta")) == nil)
        #expect(opens(.firstLaunch(current: "0.1.41-beta"), shown: "0.1.39-beta") == nil)
        #expect(opens(.changed(from: "not a version", to: "0.1.41-beta")) == nil)
        #expect(opens(.changed(from: "0.1.38-beta", to: "not a version")) == nil)
        #expect(opens(shown: "0.1.41-beta") == nil)
        // 0.1.40 has no pages.
        #expect(
            opens(.changed(from: "0.1.39-beta", to: "0.1.40-beta"), shown: "0.1.39-beta") == nil)
        // A downgrade, and the next update below the version that was seen.
        #expect(opens(.changed(from: "0.1.41-beta", to: "0.1.39-beta")) == nil)
        #expect(
            opens(.changed(from: "0.1.41-beta", to: "0.1.39-beta"), shown: "0.1.41-beta") == nil)
        #expect(
            opens(.changed(from: "0.1.39-beta", to: "0.1.40-beta"), shown: "0.1.41-beta") == nil)
    }

    @Test("A tour that did not show comes at the next launch, when an earlier one is stored")
    func secondTry() {
        let again = AppVersionChange.unchanged(current: "0.1.41-beta")
        #expect(opens(again, shown: "0.1.39-beta") == ["0.1.41-beta"])
        #expect(opens(again, shown: "0.1.41-beta") == nil)
        #expect(opens(again) == nil)
    }

    @Test("The pages of a beta show in its release, but not to a user who saw them")
    func release() {
        let content = ["0.1.41-beta"]
        #expect(opens(.changed(from: "0.1.40", to: "0.1.41"), content: content) == content)
        #expect(
            opens(
                .changed(from: "0.1.41-beta", to: "0.1.41"), shown: "0.1.41-beta", content: content)
                == nil)
    }

    @Test("Help shows the last tour again, else the newest version that fits")
    func menu() {
        func shows(
            _ current: String, shown: String? = nil, floor: String? = nil,
            content: [String] = WhatsNewPolicyTests.all
        ) -> [String] {
            WhatsNewPolicy.versionsForMenu(
                current: current, lastShownVersion: shown, lastTourFloor: floor,
                contentVersions: content)
        }
        #expect(
            shows("0.1.41-beta", shown: "0.1.41-beta", floor: "0.1.38-beta")
                == ["0.1.41-beta", "0.1.39-beta"])
        #expect(shows("0.1.41-beta", shown: "0.1.41-beta") == ["0.1.41-beta"])
        #expect(shows("0.1.41-beta", shown: "0.1.41-beta", floor: "?") == ["0.1.41-beta"])
        // The tour belongs to an older update.
        #expect(
            shows("0.1.41-beta", shown: "0.1.39-beta", floor: "0.1.38-beta") == ["0.1.41-beta"])
        #expect(shows("0.1.40-beta") == ["0.1.39-beta"])
        #expect(shows("0.1.0-dev") == ["0.1.41-beta"])
        #expect(shows("not a version") == ["0.1.41-beta"])
        #expect(shows("0.1.40", content: ["notes"]).isEmpty)
    }

    @Test("The stored version never goes down, and a development build stores nothing")
    func record() {
        func records(_ current: String, _ newest: String, _ shown: String?) -> Bool {
            WhatsNewPolicy.recordsShown(
                current: current, newestInTour: newest, lastShownVersion: shown)
        }
        #expect(records("0.1.41-beta", "0.1.41-beta", nil))
        #expect(records("0.1.40-beta", "0.1.39-beta", "0.1.39-beta"))
        #expect(records("0.1.41-beta", "0.1.41-beta", "?"))
        #expect(!records("0.1.41-beta", "0.1.41-beta", "0.1.41-beta"))
        #expect(!records("0.1.39-beta", "0.1.39-beta", "0.1.41-beta"))
        #expect(!records("0.1.0-dev", "0.1.41-beta", nil))
        #expect(!records("?", "0.1.41-beta", nil))
    }
}

@Suite("What's New: one tour over more than one version")
struct WhatsNewTourTests {
    private func release(_ version: String, _ ids: [String]) throws
        -> (version: String, content: WhatsNewContent)
    {
        let pages = ids.map {
            """
            {"id": "\($0)", "symbol": "star", "name": "A", "title": "\(version)", "text": "A",
             "picture": "A", "scene": "note"}
            """
        }
        let file = #"{"also": "Also \#(version)", "features": [\#(pages.joined(separator: ","))]}"#
        return (version, try WhatsNewContent.decode(Data(file.utf8)))
    }

    private func ids(_ letter: String, _ count: Int) -> [String] {
        (1...count).map { "\(letter)\($0)" }
    }

    @Test("The newest version is first, and an older one gives its first four pages")
    func order() throws {
        let tour = try #require(
            WhatsNewTour(releases: [
                release("0.1.9", ids("a", 8)), release("notes", ids("x", 1)),
                release("0.1.10-beta", ids("b", 5)),
            ]))
        #expect(tour.pages.map(\.id) == ids("b", 5) + ids("a", 4))
        #expect(tour.versions == ["0.1.10-beta", "0.1.9"])
        #expect(tour.pages.indices.filter { tour.pages[$0].startsVersion } == [5])
        #expect(tour.pages[5].version == "0.1.9")
        #expect(tour.also == ["0.1.10-beta": "Also 0.1.10-beta", "0.1.9": "Also 0.1.9"])
    }

    @Test("Eight pages of the newest version, and twelve in all")
    func limits() throws {
        let one = try #require(WhatsNewTour(releases: [release("0.1.3", ids("a", 10))]))
        #expect(one.pages.count == 8 && !one.pages.contains(where: \.startsVersion))
        let many = try #require(
            WhatsNewTour(releases: [
                release("0.1.4", ids("a", 6)), release("0.1.3", ids("b", 6)),
                release("0.1.2", ids("c", 6)), release("0.1.1", ids("d", 6)),
            ]))
        #expect(many.pages.map(\.id) == ids("a", 6) + ids("b", 4) + ids("c", 2))
        // It gave no page, so it is not in the tour.
        #expect(many.versions == ["0.1.4", "0.1.3", "0.1.2"])
        #expect(many.also["0.1.1"] == nil)
    }

    @Test("A page of a newer version replaces the old one before the limit counts")
    func duplicates() throws {
        let tour = try #require(
            WhatsNewTour(releases: [
                release("0.1.1", ["chat", "a", "b", "c", "d"]), release("0.1.2", ["chat"]),
            ]))
        #expect(tour.pages.map(\.id) == ["chat", "a", "b", "c", "d"])
        #expect(tour.pages.first?.feature.title == "0.1.2")
        let same = try #require(
            WhatsNewTour(releases: [release("0.1.1", ["chat"]), release("0.1.2", ["chat"])]))
        #expect(same.versions == ["0.1.2"])
    }

    @Test("No page, no tour")
    func empty() throws {
        #expect(WhatsNewTour(releases: []) == nil)
        #expect(try WhatsNewTour(releases: [release("notes", ["a"])]) == nil)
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
        // An action with a name that this version does not know gives no button.
        let script = try String(
            contentsOfFile: "script/release_checks.py", encoding: .utf8)
        for name in WhatsNewContent.Action.allCases.map(\.rawValue)
            + WhatsNewContent.Scene.allCases.map(\.rawValue)
        {
            #expect(script.contains("\"\(name)\""), "\(name)")
        }
        #expect(script.contains("MAX_FEATURES = \(WhatsNewTour.maximumPagesOfVersion)\n"))
        let reasons = try JSONDecoder().decode(
            [String: String].self,
            from: Data(contentsOf: assets.folder.appending(path: "no-pages.json")))
        #expect(Set(reasons.keys).isDisjoint(with: versions))
        let tour = try #require(
            WhatsNewTour(
                releases: versions.compactMap { v in assets.content(of: v).map { (v, $0) } })
        )
        #expect(tour.pages.count <= WhatsNewTour.maximumPages)
        for version in versions {
            let content = try #require(assets.content(of: version))
            #expect(content.features.count <= WhatsNewTour.maximumPagesOfVersion)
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

@Suite("What's New: the page about views in replies")
@MainActor
struct WhatsNewReplyViewTests {
    @Test("The sample view passes the checks for agents, and the chat has it without a file")
    func sample() throws {
        let parts = ChatReplySplitter.parts(of: WhatsNewReplyView.reply)
        guard case .view(let block, _)? = parts.last, case .view(let name) = block.content else {
            Issue.record("no view in \(parts)")
            return
        }
        let sample = WhatsNewReplyViewsScene.sample()
        let card = try #require(sample.board.focusedCardID)
        let place = ChatViewPlace(board: sample.board.id.rawValue, card: card.rawValue)
        let session = PreviewText.chatSession
        let view = try WhatsNewReplyView.view(at: place, session: session)
        let source = ChatRichViews.shared.source(
            for: .init(place: place, session: session, name: name))
        #expect(source.newestView == view)
        #expect(view.envelope.title == block.title)
        #expect(view.spec.hasForm)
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
        let version = try #require(
            WhatsNewPolicy.versionsForMenu(
                current: "", lastShownVersion: nil, lastTourFloor: nil,
                contentVersions: WhatsNewAssets.bundled.versions()
            ).first)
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

    /// The app versions 0.0.1 to 0.0.3 with a page for each, as files.
    private func threeVersions() throws -> (assets: WhatsNewAssets, folder: URL) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-whats-new-\(UUID().uuidString)")
        for version in ["0.0.1", "0.0.2", "0.0.3"] {
            let place = folder.appending(path: version)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            let page = """
                {"features": [{"id": "p\(version.suffix(1))", "symbol": "star", "name": "A",
                 "title": "A", "text": "A", "picture": "A", "scene": "note"}]}
                """
            try Data(page.utf8).write(to: place.appending(path: WhatsNewContent.fileName))
        }
        return (WhatsNewAssets(folder: folder), folder)
    }

    @Test("One tour over the missed versions, one time, and Help shows it again after a restart")
    func combined() throws {
        let name = TestDefaultsSuite.name("whats-new-combined")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let (assets, folder) = try threeVersions()
        defer { try? FileManager.default.removeItem(at: folder) }
        func launch(_ change: AppVersionChange) -> WhatsNewStore {
            WhatsNewStore(
                assets: assets, change: { change }, isLightning: false,
                introductionIsComplete: { true }, defaults: defaults)
        }
        func stored() -> [String?] {
            [WhatsNewPolicy.lastShownVersionKey, WhatsNewPolicy.lastTourFloorKey]
                .map(defaults.string(forKey:))
        }
        let update = AppVersionChange.changed(from: "0.0.1", to: "0.0.3")
        let first = launch(update)
        #expect(first.takeOffer() && !first.takeOffer())
        #expect(first.tour?.versions == ["0.0.3", "0.0.2"])
        #expect(stored() == [nil, nil])
        first.windowAppeared()
        #expect(stored() == ["0.0.3", "0.0.1"])
        #expect(!launch(update).takeOffer())

        let help = launch(.unchanged(current: "0.0.3"))
        #expect(!help.takeOffer())
        help.windowAppeared()
        #expect(help.tour?.versions == ["0.0.3", "0.0.2"] && !help.isAfterUpdate)
        #expect(stored() == ["0.0.3", "0.0.1"])

        // A downgrade writes nothing.
        let old = launch(.changed(from: "0.0.3", to: "0.0.2"))
        #expect(!old.takeOffer())
        old.windowAppeared()
        #expect(old.tour?.versions == ["0.0.2"])
        #expect(stored() == ["0.0.3", "0.0.1"])

        // An update with no pages opens nothing. Help then ends the old tour.
        let quiet = launch(.changed(from: "0.0.3", to: "0.0.4"))
        #expect(!quiet.takeOffer())
        #expect(stored() == ["0.0.3", "0.0.1"])
        quiet.windowAppeared()
        #expect(quiet.tour?.versions == ["0.0.3"])
        #expect(stored() == ["0.0.4", nil])
    }

    @Test("The window comes at the next launch when the user quit before it showed")
    func secondTry() throws {
        let name = TestDefaultsSuite.name("whats-new-second")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let (assets, folder) = try threeVersions()
        defer { try? FileManager.default.removeItem(at: folder) }
        defaults.set("0.0.2", forKey: WhatsNewPolicy.lastShownVersionKey)
        func launch(_ change: AppVersionChange) -> WhatsNewStore {
            WhatsNewStore(
                assets: assets, change: { change }, isLightning: false,
                introductionIsComplete: { true }, defaults: defaults)
        }
        #expect(launch(.changed(from: "0.0.2", to: "0.0.3")).takeOffer())
        let again = launch(.unchanged(current: "0.0.3"))
        #expect(again.takeOffer())
        #expect(again.tour?.versions == ["0.0.3"])
        again.windowAppeared()
        #expect(!launch(.unchanged(current: "0.0.3")).takeOffer())
    }

    @Test("A build with no content of its own shows the newest, and writes no key")
    func menuOfAnotherVersion() throws {
        let name = TestDefaultsSuite.name("whats-new-menu")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let store = try store(defaults, change: .unchanged(current: "0.1.0-dev"))
        store.windowAppeared()
        #expect(store.tour != nil)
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
        let assets = WhatsNewAssets.bundled
        for page in assets.versions().compactMap(assets.content(of:)).flatMap(\.features) {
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
