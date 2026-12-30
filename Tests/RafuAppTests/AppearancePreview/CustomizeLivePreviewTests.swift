import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing

@testable import RafuApp

@Suite("Live preview of the Customize page")
@MainActor
struct CustomizeLivePreviewTests {
    // MARK: No process, no file, no network

    @Test(
        "The preview starts no process, opens no file of the user and writes nothing",
        .enabled(if: PreviewSandbox.isAvailable, PreviewSandbox.unavailable))
    func staysInTheSandbox() async {
        await #expect(processExitsWith: .success) {
            try await Self.walkInSandbox()
        }
    }

    @Test(
        "The detector finds a process start, a file read, a file write and a socket",
        .enabled(if: PreviewSandbox.isAvailable, PreviewSandbox.unavailable))
    func detectorWorks() async {
        await #expect(processExitsWith: .signal(SIGKILL)) {
            try PreviewSandbox.enter()
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/true")
            try process.run()
        }
        await #expect(processExitsWith: .signal(SIGKILL)) {
            try PreviewSandbox.enter()
            _ = try? Data(contentsOf: URL(filePath: "Package.swift"))
        }
        await #expect(processExitsWith: .signal(SIGKILL)) {
            try PreviewSandbox.enter()
            try? Data([1]).write(to: FileManager.default.temporaryDirectory.appending(path: "x"))
        }
        await #expect(processExitsWith: .signal(SIGKILL)) {
            try PreviewSandbox.enter()
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(9).bigEndian
            address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
            let descriptor = socket(AF_INET, SOCK_STREAM, 0)
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private static func walkInSandbox() async throws {
        _ = NSApplication.shared
        // Edit mode of the note, with its drawn picture.
        var live = PreviewInput(
            theme: RafuThemeCatalog.indigo, scene: .note, target: .option(.notesLiveMarkdown))
        live.look.values.notesLiveMarkdown = true
        let inputs = PreviewRig.inputs + [live]
        let warm = PreviewRig()
        await warm.settle(5)
        let trace = ProcessInfo.processInfo.environment["RAFU_PREVIEW_TRACE"].map {
            open($0, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        }
        func note(_ text: String) {
            if let trace { _ = (text + "\n").withCString { write(trace, $0, strlen($0)) } }
        }
        note("enter")
        try PreviewSandbox.enter()
        await warm.settle(5)
        note("empty page")
        let rig = PreviewRig(inputs[0])
        for input in inputs {
            rig.show(input)
            note("drawn \(input.theme.name) \(String(describing: input.target))")
            await rig.settle(2)
        }
        rig.show(nil)
        await rig.settle(30)
        note("closed")
    }

    // MARK: Numbers

    @Test(
        "Memory and first draw stay in the limits, the sample goes at close, and no defaults change"
    )
    func numbers() async throws {
        // As in the app: a Rafu window with the same views is open already.
        let result = await #expect(
            processExitsWith: .success,
            observing: [\.standardOutputContent, \.standardErrorContent]
        ) {
            try await Self.measureBesideAWindow()
        }
        for text in [result?.standardOutputContent, result?.standardErrorContent] {
            print(String(decoding: text ?? [], as: UTF8.self))
        }
    }

    /// The memory of this process in MB, without the pool of the graphics
    /// driver. A Rafu window has the same pool (about 80 MB). macOS counts it
    /// or not at random times, with the preview open or closed.
    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(Int64(info.phys_footprint) - info.ledger_tag_graphics_footprint) / 1_048_576
    }

    private static func measureBesideAWindow() async throws {
        _ = NSApplication.shared
        var main: PreviewRig?
        for scene in CustomizePreviewScene.allCases {
            let sample = PreviewSample()
            let input = PreviewInput(theme: RafuThemeCatalog.indigo, scene: scene)
            sample.show(scene, values: input.look.values)
            main = PreviewRig(
                other: AnyView(
                    PreviewStage(model: PreviewStageModel(input: input), sample: sample)))
            await main?.settle(5)
        }
        try await watchDefaults { try await measure(limit: 40) }
        withExtendedLifetime(main) {}
    }

    private static func measure(limit: Double) async throws {
        _ = NSApplication.shared
        let inputs = PreviewRig.inputs
        let rig = PreviewRig()
        rig.pixels = 2
        await rig.settle(10)
        let before = footprint()
        var lines: [String] = []
        var rest: Double?
        for round in 1...2 {
            let clock = ContinuousClock()
            let page = clock.measure { rig.show(inputs[0]) }
            let mount = clock.measure {
                autoreleasepool {
                    rig.preview?.build()
                    _ = rig.draw()
                }
            }
            let first = footprint()
            await rig.settle(10)
            var slowest = Duration.zero
            var scenes: [CustomizePreviewScene: Duration] = [:]
            for input in inputs {
                let time = clock.measure { rig.show(input) }
                slowest = max(slowest, time)
                if scenes[input.scene] == nil { scenes[input.scene] = time }
                await PreviewRig.settle(rig.hosting, 2)
            }
            await rig.settle(15)
            let open = footprint()
            weak let session = rig.preview?.sample?.session
            weak let board = rig.preview?.sample?.board
            weak let sample = rig.preview?.sample
            weak let view = rig.preview
            guard session != nil, board != nil, sample != nil, view != nil else {
                throw PreviewSandbox.Failure(text: "nothing to look at")
            }
            autoreleasepool { rig.show(nil) }
            await rig.settle(15)
            let closed = footprint()
            // The first round also has what macOS loads one time and keeps.
            if let rest { #expect(max(first, open) - rest < limit) }
            rest = closed
            lines.append(
                "NUMBERS round \(round): page \(page), first draw \(mount), slowest change \(slowest), "
                    + "board \(scenes[.ensemble] ?? .zero), chat \(scenes[.chat] ?? .zero), "
                    + "before \(before), first \(first), open \(open), closed \(closed) MB, with graphics "
                    + "\(Double(ProcessMemorySampler.footprint() ?? 0) / 1_048_576) MB; "
                    + "left: session \(session != nil) board \(board != nil) "
                    + "sample \(sample != nil) view \(view != nil)")
        }
        print(lines.joined(separator: "\n"))
    }

    @Test("The sample, its session and its board go when the preview closes")
    func releases() async throws {
        let rig = PreviewRig(PreviewInput(theme: RafuThemeCatalog.indigo, scene: .ensemble))
        await rig.settle()
        weak let sample = rig.preview?.sample
        weak let session = sample?.session
        weak let board = sample?.board
        #expect(sample != nil && session != nil && board != nil)
        autoreleasepool { rig.show(nil) }
        try await until("the sample is gone") { sample == nil && session == nil && board == nil }
    }

    // MARK: Input

    @Test("No view in the preview takes a click or the focus")
    func isInert() async {
        // Its own process: a text field in a window of another suite can end the
        // editing in this page.
        await #expect(processExitsWith: .success) { try await Self.useThePage() }
    }

    private static func useThePage() async throws {
        _ = NSApplication.shared
        let rig = PreviewRig(PreviewInput(theme: RafuThemeCatalog.indigo))
        let field = try #require(Self.field(in: rig.hosting))
        #expect(rig.window.makeFirstResponder(field))
        let first = rig.window.firstResponder
        for input in PreviewRig.inputs.prefix(4) {
            rig.show(input)
            await rig.settle(5)
            #expect(rig.window.firstResponder === first, "\(String(describing: input.target))")
        }
        let preview = try #require(rig.preview)
        for input in PreviewRig.inputs {
            rig.show(input)
            await PreviewRig.settle(rig.hosting, 2)
            rig.window.recalculateKeyViewLoop()
            for _ in 0..<30 {
                rig.window.selectNextKeyView(nil)
                let responder = rig.window.firstResponder as? NSView
                #expect(
                    responder === preview || responder?.isDescendant(of: preview) != true,
                    "\(String(describing: input.target))")
            }
        }
        let frame = preview.convert(preview.bounds, to: nil)
        for x in stride(from: frame.minX + 4, to: frame.maxX, by: 20) {
            for y in stride(from: frame.minY + 4, to: frame.maxY, by: 20) {
                let hit = rig.hosting.hitTest(
                    rig.hosting.superview!.convert(CGPoint(x: x, y: y), from: nil))
                #expect(hit === preview)
            }
        }
    }

    @Test("VoiceOver finds the page and not the preview")
    func isSilent() async throws {
        // SwiftUI makes its elements only for an assistive client.
        NSApplication.shared.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true),
            with: "AXEnhancedUserInterface")
        let rig = PreviewRig(PreviewInput(theme: RafuThemeCatalog.indigo))
        await rig.settle()
        let words = Self.words(rig.hosting)
        #expect(words.contains("Page field"), "\(words)")
        #expect(words.contains("Preview of a Rafu window, Editor"), "\(words)")
        #expect(!words.contains { $0 == "WorkspaceNavigatorView.swift" }, "\(words)")
        // The control: the same views without the preview's host are heard.
        let model = PreviewStageModel(input: PreviewInput(theme: RafuThemeCatalog.indigo))
        let open = PreviewRig(other: AnyView(PreviewStage(model: model, sample: PreviewSample())))
        await open.settle()
        let heard = Self.words(open.hosting)
        #expect(heard.contains { $0 == "WorkspaceNavigatorView.swift" }, "\(heard)")
    }

    /// Runs `work` and expects that it changes no defaults of the app.
    private static func watchDefaults(_ work: () async throws -> Void) async throws {
        let changes = Mutex<[String]>([])
        let token = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { @Sendable _ in
            // AppKit registers fallback values at the first text view; nothing is stored.
            let stack = Thread.callStackSymbols.joined(separator: "\n")
            if !stack.contains("registerDefaults:") { changes.withLock { $0.append(stack) } }
        }
        try await work()
        let seen = changes.withLock(\.self)
        UserDefaults.standard.set(1, forKey: "previewControl")
        UserDefaults.standard.removeObject(forKey: "previewControl")
        NotificationCenter.default.removeObserver(token)
        let all = changes.withLock(\.self)
        #expect(seen.isEmpty, "\(seen.count) changes, first: \(seen.first ?? "")")
        #expect(all.count > seen.count, "the control change is not seen")
    }

    private static func field(in view: NSView) -> NSTextField? {
        if view is PreviewHostView { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(field(in:)).first
    }

    /// By message: SwiftUI also answers with attributed strings.
    private static func words(_ element: Any, depth: Int = 0) -> [String] {
        let object = element as AnyObject
        func ask(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector) else { return nil }
            return object.perform(selector)?.takeUnretainedValue()
        }
        guard depth < 40, (element as? any NSAccessibilityProtocol)?.isAccessibilityHidden() != true
        else { return [] }
        let own = ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"].compactMap {
            let answer = ask($0)
            return (answer as? NSAttributedString)?.string ?? answer as? String
        }.filter { !$0.isEmpty }
        let children = ask("accessibilityChildren") as? [Any] ?? []
        return own + children.flatMap { words($0, depth: depth + 1) }
    }

    // MARK: Life

    @Test("The page draws first, and the sample goes when the window closes or the pane hides")
    func life() async throws {
        let view = PreviewHostView(input: PreviewInput(theme: RafuThemeCatalog.indigo))
        view.frame = CGRect(x: 0, y: 0, width: 470, height: 531)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: view.frame)
        window.contentView?.addSubview(view)
        #expect(view.sample == nil, "the page is first")
        try await until("the sample is there") { view.sample != nil }
        view.isHidden = true
        #expect(view.sample == nil)
        view.isHidden = false
        try await until("the sample is back") { view.sample != nil }
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        #expect(view.sample == nil && view.subviews.isEmpty)
        view.removeFromSuperview()
        #expect(view.sample == nil)
    }

    // MARK: Camera and pointer

    @Test("The camera shows the whole window, or one part at actual size")
    func camera() {
        let box = CGSize(width: 470, height: 531)
        let whole = PreviewCamera.showing(nil, zoom: .wholeWindow, in: box)
        #expect(abs(whole.scale - 454.0 / 774) < 0.001)
        let bounds = CGRect(origin: .zero, size: box)
        #expect(bounds.contains(whole.boxRect(CGRect(origin: .zero, size: PreviewCamera.window))))
        let sidebar = CGRect(x: 38, y: 28, width: 236, height: 430)
        let near = PreviewCamera.showing(sidebar, zoom: .actualSize, in: box)
        #expect(near.scale == 1 && bounds.contains(near.boxRect(sidebar)))
        // A part that is wider than the box shows its start.
        let code = CGRect(x: 282, y: 90, width: 484, height: 360)
        #expect(
            abs(PreviewCamera.showing(code, zoom: .actualSize, in: box).boxRect(code).minX - 14)
                < 0.001)
        let point = CGPoint(x: 100, y: 200)
        #expect(near.windowPoint(near.boxRect(CGRect(origin: point, size: .zero)).origin) == point)
        // The user cannot lose the window.
        let far = near.moved(by: CGSize(width: 9_000, height: -9_000), in: box)
        #expect(far.offset.width == box.width - 48 && far.offset.height == 48 - 480)
    }

    @Test("A drag and the arrow keys move the window, and a click gives the part")
    func pointer() async throws {
        var picked: [RafuPreviewPart] = []
        let view = PreviewHostView(
            input: PreviewInput(theme: RafuThemeCatalog.indigo, zoom: .actualSize),
            pick: { picked.append($0) })
        view.frame = CGRect(x: 0, y: 0, width: 470, height: 531)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.build()
        try await until("the sidebar has a place") {
            view.layoutSubtreeIfNeeded()
            return view.sample?.parts[.sidebar] != nil
        }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: 531 - y), modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
        }
        let place = CGPoint(x: 150, y: 250)
        view.mouseDown(with: try mouse(.leftMouseDown, place.x, place.y))
        view.mouseUp(with: try mouse(.leftMouseUp, place.x, place.y))
        #expect(picked == [.sidebar])
        // The window goes 100 pt to the left: the editor is now at that place.
        view.mouseDown(with: try mouse(.leftMouseDown, 300, 300))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 100, 300))
        view.mouseUp(with: try mouse(.leftMouseUp, 100, 300))
        #expect(picked == [.sidebar], "a drag is not a click")
        #expect(view.part(at: place) == .editor)
        #expect(window.firstResponder === view)
        for _ in 0..<5 {
            view.keyDown(
                with: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: "\u{F702}",
                        charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123)))
        }
        #expect(view.part(at: place) == .sidebar)
        // A new option goes to its part again.
        view.show(
            PreviewInput(
                theme: RafuThemeCatalog.indigo, zoom: .actualSize, target: .option(.density),
                serial: 1))
        #expect(view.part(at: CGPoint(x: 235, y: 250)) == .sidebar)
        withExtendedLifetime(window) {}
    }

    @Test("Each part belongs to rows that are on the page")
    func picks() {
        for part in RafuPreviewPart.allCases {
            let pick = CustomizePick(part: part, scene: .editor)
            #expect(pick == .more || CustomizeGroup.allCases.contains { .group($0) == pick })
        }
        #expect(CustomizePick(part: .noteCard, scene: .note) == .more)
        #expect(CustomizePick(part: .noteCard, scene: .ensemble) == .group(.ensemble))
        var state = CustomizePreviewState()
        let serial = state.serial
        state.pick(.terminalCard)
        #expect(state.picked == .group(.ensemble) && state.serial == serial)
        state.show(.option(.density))
        #expect(state.picked == nil)
    }

    // MARK: What fits

    @Test("The chip counts the rows and the names that do not fit")
    func fit() throws {
        #expect(PreviewFiles.rows.count == 17)
        let row = RafuDensity.compact.height(.fileTree, scale: 1)
        let wide = try #require(
            PreviewFit(
                listSize: CGSize(width: 900, height: row * 17), rows: PreviewFiles.rows,
                rowHeight: row, scale: 1))
        #expect(wide.text == "17 of 17 rows · none cut short" && !wide.isWarning)
        let large = try #require(
            PreviewFit(
                listSize: CGSize(width: 236, height: row * 15), rows: PreviewFiles.rows,
                rowHeight: row * 1.25, scale: 1.31))
        #expect(large.shown == 12 && large.standard == 15 && large.isWarning)
        #expect(large.text.hasPrefix("12 of 17 rows (15 standard) · ") && large.cut >= 4)
        #expect(
            PreviewFit(listSize: .zero, rows: PreviewFiles.rows, rowHeight: row, scale: 1) == nil)
    }

    // MARK: Values

    @Test("Each value of the look shows in the picture")
    func values() async throws {
        let plain = PreviewInput(theme: RafuThemeCatalog.indigo)
        let frost = WindowSurfacePreference.resolve(
            style: "frosted", level: "strong", isDark: true, reduceTransparency: false,
            increaseContrast: false)
        let changes: [(String, (inout PreviewInput) -> Void)] = [
            ("theme", { $0.theme = RafuThemeCatalog.khadi }),
            ("edge", { $0.look.edge = .trailing }),
            ("window", { $0.look.surface = frost }),
            ("icons", { $0.look.colouredFileIcons = true }),
            ("text", { $0.look.values.interfaceTextSize = .larger }),
            ("density", { $0.look.values.density = .comfortable }),
            ("code", { $0.look.values.codeFontSize = 18 }),
        ]
        // The sidebar and the board draw these with their real views.
        var peek = plain
        peek.look.values.sidebarStyle = .float
        peek.look.values.sidebarPinned = false
        let chat = PreviewInput(theme: plain.theme, scene: .chat)
        let note = PreviewInput(theme: plain.theme, scene: .note)
        let board = PreviewInput(theme: plain.theme, scene: .ensemble)
        let options: [(String, PreviewInput, (inout AppearanceValues) -> Void)] = [
            ("float", plain, { $0.sidebarStyle = .float }),
            ("grow", plain, { $0.sidebarStyle = .grow }),
            ("top", plain, { $0.sidebarStyle = .header }),
            ("pinned", peek, { $0.sidebarPinned = true }),
            ("mark", peek, { $0.sidebarMark = .tinted }),
            ("chat text", chat, { $0.readingTextSize = .large }),
            ("small chat text", chat, { $0.readingTextSize = .small }),
            ("note text", note, { $0.readingTextSize = .large }),
            ("code in a terminal", board, { $0.codeFontSize = 18 }),
            ("terminal text", board, { $0.terminalFontSize = 18 }),
            ("agents", chat, { $0.sidebarChatAgents = .topRow }),
            ("running work as a line", chat, { $0.chatRunningWork = .line }),
            ("no running work", chat, { $0.chatRunningWork = .off }),
            ("views in tint", chat, { $0.chatReplyViews = .tint }),
            ("flat views", chat, { $0.chatReplyViews = .flat }),
            ("no views", chat, { $0.chatReplyViews = .off }),
            ("cards", board, { $0.boardCards = .stateEdge }),
            ("glow", board, { $0.boardFocus = .glow }),
            ("spotlight", board, { $0.boardFocus = .spotlight }),
            ("glass", board, { $0.boardUnfocusedTerminals = .glassSlab }),
            ("bent", board, { $0.boardUnfocusedTerminals = .bentScreen }),
            ("frost", board, { $0.boardUnfocusedTerminals = .realFrost }),
        ]
        // One preview for all options, and one picture of each scene as the base.
        let rig = PreviewRig(plain)
        func picture() throws -> [UInt32] {
            try Self.pixels(try #require(rig.draw(rig.preview)))
        }
        /// Shows `input` and draws until the difference to `base` is as wanted.
        func share(
            _ input: PreviewInput, _ base: [UInt32], over limit: Int, until isDone: (Double) -> Bool
        ) async throws -> Double {
            rig.show(input)
            var share = 0.0
            for _ in 0..<40 {
                await PreviewRig.settle(rig.hosting, 1)
                share = Self.share(base, try picture(), over: limit)
                if isDone(share) { break }
            }
            return share
        }
        let all =
            changes.map { ($0.0, plain, $0.1) }
            + options.map { option in
                (
                    option.0, option.1,
                    { (input: inout PreviewInput) in option.2(&input.look.values) }
                )
            }
        // The preview is a view of its own and asks macOS. Rafu draws no glass then.
        let isOpaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        var base: (input: PreviewInput, picture: [UInt32])?
        for (name, plain, change) in all {
            var input = plain
            change(&input)
            if base?.input != plain {
                rig.show(plain)
                await rig.settle(8)
                base = (plain, try picture())
            }
            let before = try #require(base).picture
            // The light on the glass is weak by design.
            // An off-screen picture has no blur, only the lighter edge.
            let limit = ["glass": 8, "bent": 8, "frost": 3][name] ?? 16
            let seen = try await share(input, before, over: limit) { $0 > 0.0003 }
            if isOpaque, ["glass", "frost"].contains(name) {
                #expect(seen == 0, "\(name) shows with Reduce Transparency: \(seen)")
            } else {
                #expect(seen > 0.0003, "\(name) \(seen)")
            }
            // After another text size, some letters of the window stay
            // a part of a pixel beside their first place. How many pixels this
            // is depends on the screen of the Mac. The same happens when a row of
            // the chat changes its height. The change itself is 0.009 or more.
            let moved = [
                "code", "chat text", "small chat text", "running work as a line",
                "no running work", "views in tint",
            ]
            let rest = moved.contains(name) ? 0.006 : 0.003
            let left = try await share(plain, before, over: 80) { $0 <= rest }
            #expect(left <= rest, "\(name) leaves something: \(left)")
        }
    }

    @Test("Each effort control shows in the picture, and goes away again")
    func effortControls() async throws {
        // The model picker shows only while one of its rows changes.
        var slider = PreviewInput(
            theme: RafuThemeCatalog.indigo, scene: .ensemble, zoom: .actualSize,
            target: .option(.effortControl))
        slider.look.values.motion = .calm
        let rig = PreviewRig(slider)
        func picture(_ input: PreviewInput) async throws -> [UInt32] {
            try await Self.stillPicture(rig, input)
        }
        let changes: [(String, (inout AppearanceValues) -> Void)] = [
            ("rail", { $0.effortControl = .rail }),
            ("ladder", { $0.effortControl = .ladder }),
            ("gear lever", { $0.funMode = true }),
            ("dial", { ($0.funMode, $0.effortFunControl) = (true, .dial) }),
            ("stitches", { ($0.funMode, $0.effortFunControl) = (true, .stitches) }),
        ]
        let before = try await picture(slider)
        var seen = [before]
        for (name, change) in changes {
            var input = slider
            change(&input.look.values)
            let after = try await picture(input)
            for other in seen {
                #expect(Self.share(other, after, over: 16) > 0.0003, "\(name)")
            }
            seen.append(after)
        }
        #expect(Self.share(before, try await picture(slider), over: 80) <= 0.003)
    }

    @Test("The format bar of a note shows in the picture, and goes with its option")
    func noteFormatBar() async throws {
        var note = PreviewInput(
            theme: RafuThemeCatalog.indigo, scene: .note, zoom: .actualSize,
            target: .option(.notesFormatBar))
        note.look.values.motion = .calm
        var off = note
        off.look.values.notesFormatBar = false
        let rig = PreviewRig(note)
        let before = try await Self.stillPicture(rig, note)
        #expect(Self.share(before, try await Self.stillPicture(rig, off), over: 16) > 0.0003)
        #expect(Self.share(before, try await Self.stillPicture(rig, note), over: 80) <= 0.003)
    }

    @Test(
        "The cover of a note and live Markdown show in the picture, and go away again",
        arguments: [AppearanceOption.notesCovers, .notesLiveMarkdown])
    func noteOptions(_ option: AppearanceOption) async throws {
        var note = PreviewInput(
            theme: RafuThemeCatalog.indigo, scene: .note, zoom: .actualSize,
            target: .option(option))
        note.look.values.motion = .calm
        var changed = note
        if option == .notesCovers {
            changed.look.values.notesCovers = false
        } else {
            changed.look.values.notesLiveMarkdown = true
        }
        let rig = PreviewRig(note)
        let before = try await Self.stillPicture(rig, note)
        #expect(Self.share(before, try await Self.stillPicture(rig, changed), over: 16) > 0.003)
        #expect(Self.share(before, try await Self.stillPicture(rig, note), over: 80) <= 0.003)
    }

    /// The picture when two in a row are equal: the camera is still. The input
    /// needs calm motion: with full motion the ring rests, and only then fades.
    private static func stillPicture(_ rig: PreviewRig, _ input: PreviewInput) async throws
        -> [UInt32]
    {
        rig.show(input)
        var last: [UInt32] = []
        for _ in 0..<40 {
            await PreviewRig.settle(rig.hosting, 4)
            let next = try pixels(try #require(rig.draw(rig.preview)))
            if share(last, next, over: 16) == 0 { return next }
            last = next
        }
        return last
    }

    private static func pixels(_ bitmap: NSBitmapImageRep) throws -> [UInt32] {
        let data = try #require(bitmap.bitmapData)
        try #require(bitmap.bitsPerPixel == 32)
        let count = bitmap.bytesPerRow * bitmap.pixelsHigh / 4
        return data.withMemoryRebound(to: UInt32.self, capacity: count) {
            Array(UnsafeBufferPointer(start: $0, count: count))
        }
    }

    /// The part of the pixels that differ so much that a person sees it. A
    /// letter that moves by a part of a pixel does not count.
    private static func share(_ left: [UInt32], _ right: [UInt32], over limit: Int) -> Double {
        guard left.count == right.count, !left.isEmpty else { return 1 }
        // Plain loops: this is a debug build, and most rows are equal.
        let row = 512
        var changed = 0
        left.withUnsafeBufferPointer { left in
            right.withUnsafeBufferPointer { right in
                var start = 0
                while start < left.count {
                    let end = min(start + row, left.count)
                    defer { start = end }
                    if memcmp(
                        left.baseAddress! + start, right.baseAddress! + start, (end - start) * 4)
                        == 0
                    {
                        continue
                    }
                    var index = start
                    while index < end {
                        let one = left[index]
                        let two = right[index]
                        if one != two,
                            abs(Int(one & 255) - Int(two & 255)) > limit
                                || abs(Int(one >> 8 & 255) - Int(two >> 8 & 255)) > limit
                                || abs(Int(one >> 16 & 255) - Int(two >> 16 & 255)) > limit
                        {
                            changed += 1
                        }
                        index += 1
                    }
                }
            }
        }
        return Double(changed) / Double(left.count)
    }

    @Test("Each option that has a part finds it in the sample window")
    func parts() async throws {
        let rig = PreviewRig(PreviewRig.inputs[0])
        for input in PreviewRig.inputs where input.target != nil {
            rig.show(input)
            await rig.settle(3)
            let part = try #require(input.target?.previewPart)
            let frame = try #require(rig.preview?.sample?.parts[part], "\(part)")
            #expect(frame.width > 20 && frame.height > 20, "\(part) \(frame)")
        }
    }

    @Test("No text of the sample has an internal name")
    func words() {
        let texts =
            PreviewText.orb.flatMap(\.self).map(\.text) + PreviewFiles.rows.map(\.name)
            + [PreviewText.brief, PreviewText.tasks, PreviewText.code, PreviewFit.help]
        #expect(!texts.contains { $0.contains("Canvas") || $0.contains("Conductor") })
    }
}
