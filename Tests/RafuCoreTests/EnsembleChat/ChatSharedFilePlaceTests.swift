import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat: where a shared file is")
struct ChatSharedFilePlaceTests {
    private let home = "/Users/ann"
    private func places(
        _ projects: [String] = ["/Users/ann/Code/app", "/Users/ann/Code/site/"],
        allowed: [String] = [], isRemote: Bool = false
    ) -> ChatSharedFilePlaces {
        ChatSharedFilePlaces(
            projects: projects,
            attachments: "/Users/ann/Library/Application Support/Rafu/Attachments",
            temporaries: ["/var/folders/zz/abc/T/"], allowed: allowed, home: home,
            isRemote: isRemote)
    }

    @Test(
        "Each place",
        arguments: [
            ("/Users/ann/Code/app/a.png", ChatSharedFilePlace.project),
            ("/Users/ann/Code/app/.rafu/shots/a.png", .project),
            ("/Users/ann/Code/site/a.png", .project),
            ("/Users/ann/Code/app-old/a.png", .home),
            ("/Users/ann/Code/app", .home),
            ("/Users/ann/Library/Application Support/Rafu/Attachments/a.png", .attachments),
            ("/Users/ann/Library/Application Support/Rafu/other.png", .library),
            ("/Users/ann/library/a.png", .library),
            ("/tmp/a.png", .temporary),
            ("/private/tmp/x/.y/a.png", .temporary),
            ("/var/folders/zz/abc/T/a.png", .temporary),
            ("/private/var/folders/zz/abc/T/a.png", .temporary),
            ("/var/folders/zz/other/T/a.png", .other),
            ("/Users/ann/Documents/a.png", .home),
            ("/Users/ann/a.png", .home),
            ("/Users/ann/.ssh/a.png", .hidden),
            ("/Users/ann/Pictures/.cache/a.png", .hidden),
            ("/Users/ann/Pictures/.a.png", .hidden),
            ("/Volumes/Work/shots/a.png", .disk),
            ("/Volumes/Work/.hidden/a.png", .hidden),
            ("/Volumes/a.png", .other),
            ("/Users/bob/a.png", .other),
            ("/etc/a.png", .other),
            ("/Users/ann/Code/app/../../.ssh/a.png", .other),
            ("/Users/ann/Code/app/./a.png", .other),
            ("/Users/ann/Code/app//a.png", .other),
            ("/Users/ann/Code/app/a.png/", .project),
            ("Code/app/a.png", .other),
            ("/", .other),
            ("", .other),
            // A combining mark behind a `/` hides no folder.
            ("/Users/ann/x/\u{301}/.ssh/a.png", .hidden),
            ("/Users/ann/Library/\u{301}/a.png", .library),
        ])
    func each(_ path: String, _ place: ChatSharedFilePlace) {
        #expect(places().place(of: path) == place)
    }

    private static let session = "0a1b2c3d-1111-4222-8333-0123456789ab"
    private static let brain = "/Users/ann/.gemini/antigravity-cli/brain"

    @Test(
        "The folder of the conversation, and paths that only look like it",
        arguments: [
            ("\(brain)/\(session)/page.png", ChatSharedFilePlace.conversation),
            ("\(brain)/\(session)/shots/page.png", .conversation),
            // Another conversation, and another way to write the ID.
            ("\(brain)/0a1b2c3d-1111-4222-8333-0123456789ac/page.png", .hidden),
            ("\(brain)/0A1B2C3D-1111-4222-8333-0123456789AB/page.png", .hidden),
            ("\(brain)/\(session)x/page.png", .hidden),
            ("\(brain)/page.png", .hidden),
            ("/Users/ann/.gemini/\(session)/page.png", .hidden),
            ("/Users/ann/.gemini/Antigravity-CLI/brain/\(session)/page.png", .hidden),
            ("/Users/bob/.gemini/antigravity-cli/brain/\(session)/page.png", .other),
            // Only pictures.
            ("\(brain)/\(session)/notes.md", .hidden),
            ("\(brain)/\(session)/page.svg", .hidden),
            ("\(brain)/\(session)/page", .hidden),
            ("\(brain)/\(session)/page.png/", .conversation),
            ("\(brain)/\(session)", .hidden),
            // A path that goes out again.
            ("\(brain)/\(session)/../other/page.png", .other),
            ("\(brain)/x/../\(session)/page.png", .other),
            ("\(brain)/\(session)//page.png", .other),
        ])
    func conversation(_ path: String, _ place: ChatSharedFilePlace) {
        let places = ChatSharedFilePlaces(
            projects: ["/Users/ann/Code/app"], attachments: nil, temporaries: [], home: home,
            conversation: Self.session)
        #expect(places.place(of: path) == place)
        // The path alone never opens a folder.
        #expect(self.places().place(of: path).rule == .nameOnly)
    }

    @Test("The root is the folder of the conversation, and an ID must have the form of one")
    func conversationRoot() {
        func places(_ id: String?, isRemote: Bool = false) -> ChatSharedFilePlaces {
            ChatSharedFilePlaces(
                projects: [], attachments: nil, temporaries: [], home: home, conversation: id,
                isRemote: isRemote)
        }
        let path = "\(Self.brain)/\(Self.session)/shots/page.png"
        let location = places(Self.session).location(of: path)
        #expect(location.root == "\(Self.brain)/\(Self.session)")
        #expect(location.relativePath == "shots/page.png" && location.place.rule == .atOnce)
        for id in ["", ".", "..", "x", "../..", Self.session + "/..", Self.session + "\n"] {
            #expect(places(id).place(of: path) == .hidden)
            #expect(places(id).place(of: "\(Self.brain)/x/page.png") == .hidden)
        }
        #expect(places(Self.session, isRemote: true).place(of: path) == .remote)
    }

    @Test("The rule of each place")
    func rules() {
        #expect(places().place(of: "/tmp/a.png").rule == .atOnce)
        #expect(places().place(of: "/Users/ann/Documents/a.png").rule == .afterClick)
        #expect(places().place(of: "/Users/ann/.aws/a.png").rule == .nameOnly)
        #expect(places(isRemote: true).place(of: "/Users/ann/Code/app/a.png") == .remote)
        #expect(ChatSharedFilePlace.remote.rule == .nameOnly)
    }

    @Test("The root and the rest of the path, for the look at each part")
    func location() {
        let project = places().location(of: "/Users/ann/Code/app/x/a.png")
        #expect(project.root == "/Users/ann/Code/app" && project.relativePath == "x/a.png")
        let temporary = places().location(of: "/tmp/x/a.png")
        #expect(temporary.root == "/private/tmp" && temporary.relativePath == "x/a.png")
        let disk = places().location(of: "/Volumes/Work/shots/a.png")
        #expect(disk.root == "/Volumes/Work" && disk.relativePath == "shots/a.png")
        let allowed = places(allowed: ["/Users/ann/shots"]).location(of: "/Users/ann/shots/a.png")
        // From the home folder, so that the folder itself is no link.
        #expect(allowed.root == home && allowed.relativePath == "shots/a.png")
    }

    @Test("A project that has the home folder in it opens nothing there")
    func homeAsProject() {
        for root in ["/", "/Users", "/Users/ann", "/Users/ann/"] {
            #expect(places([root]).place(of: "/Users/ann/.ssh/a.png") == .hidden)
            #expect(places([root]).place(of: "/Users/ann/Documents/a.png") == .home)
        }
    }

    @Test("An allowed folder has its subfolders, but no hidden one and no Library")
    func allowed() {
        let places = places(allowed: [
            "/Users/ann/shots", "/Volumes/Work/shots", "/Users/ann", "/Users/ann/Library", "/",
        ])
        #expect(places.place(of: "/Users/ann/shots/a.png") == .allowed)
        #expect(places.place(of: "/Users/ann/shots/x/y/a.png") == .allowed)
        #expect(places.place(of: "/Volumes/Work/shots/a.png") == .allowed)
        // A sound and a video count as a picture does, and no other file.
        #expect(places.place(of: "/Users/ann/shots/a.wav") == .allowed)
        #expect(places.place(of: "/Users/ann/shots/a.mp4") == .allowed)
        #expect(places.place(of: "/Users/ann/shots/a.pdf") == .home)
        #expect(places.place(of: "/Volumes/Work/a.png") == .disk)
        #expect(places.place(of: "/Users/ann/shots/.x/a.png") == .hidden)
        #expect(places.place(of: "/Users/ann/shots-2/a.png") == .home)
        #expect(places.place(of: "/Users/ann/a.png") == .home)
        #expect(places.place(of: "/Users/ann/Library/a.png") == .library)
        #expect(places.place(of: "/etc/a.png") == .other)
    }

    @Test(
        "The folders that nobody can allow",
        arguments: [
            "/", "/Users", "/Users/ann", "/Users/ann/", "/Users/bob/x", "/Users/ann/Library",
            "/Users/ann/library/x", "/Users/ann/.config", "/Users/ann/Code/.x", "/Volumes",
            "/Volumes/Work", "/Users/ann/Desktop", "/Users/ann/Documents", "/Users/ann/downloads",
            "/etc", "/Users/ann/Code/../.ssh", "relative/x", "",
        ])
    func forbidden(_ folder: String) {
        #expect(!ChatSharedFolders.canAllow(folder, home: home))
        #expect(ChatSharedFolders.adding(folder, to: [], home: home) == nil)
    }

    @Test("The folder of the file, and the one above it when that is not too much")
    func choices() {
        func choices(_ path: String) -> [String] {
            ChatSharedFolders.choices(forFile: path, home: home)
        }
        #expect(
            choices("/Users/ann/Personal/designs/comparisons/a.png") == [
                "/Users/ann/Personal/designs/comparisons", "/Users/ann/Personal/designs",
            ])
        #expect(choices("/Users/ann/Personal/designs/a.png") == ["/Users/ann/Personal/designs"])
        #expect(choices("/Users/ann/Documents/trip/a.png") == ["/Users/ann/Documents/trip"])
        #expect(choices("/Users/ann/Documents/a.png") == [])
        #expect(choices("/Users/ann/a.png") == [])
        #expect(choices("/Volumes/Work/a.png") == [])
        #expect(choices("/Volumes/Work/x/a.png") == ["/Volumes/Work/x"])
        #expect(choices("/Users/ann/.ssh/a.png") == [])
    }

    @Test("The list has each folder one time, and at most 20")
    func adding() {
        let one = ChatSharedFolders.adding("/Users/ann/a/b/", to: [], home: home)
        #expect(one == ["/Users/ann/a/b"])
        #expect(ChatSharedFolders.adding("/Users/ann/a/b/c", to: one ?? [], home: home) == one)
        #expect(
            ChatSharedFolders.adding("/Users/ann/a", to: one ?? [], home: home)
                == ["/Users/ann/a"])
        let full = (0..<20).map { "/Users/ann/x/\($0)" }
        #expect(ChatSharedFolders.adding("/Users/ann/y", to: full, home: home) == nil)
        #expect(ChatSharedFolders.adding("/Users/ann/x", to: full, home: home) == ["/Users/ann/x"])
    }
}
