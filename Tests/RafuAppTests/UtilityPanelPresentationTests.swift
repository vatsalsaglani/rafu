import Foundation
import Testing

@testable import RafuApp

@Suite("Utility panel presentation")
struct UtilityPanelPresentationTests {
    @Test("Search filters default closed and become mandatory when either field has content")
    func searchFilterDisclosureContract() {
        #expect(
            !SearchFileFilterDisclosure.requiresExpandedFilters(
                includePattern: "",
                excludePattern: ""
            )
        )
        #expect(
            SearchFileFilterDisclosure.requiresExpandedFilters(
                includePattern: "*.swift",
                excludePattern: ""
            )
        )
        #expect(
            SearchFileFilterDisclosure.requiresExpandedFilters(
                includePattern: "",
                excludePattern: "Tests/**"
            )
        )
    }

    @Test(
        "Sidebar host is solid, headerless, top pinned, one sidebar tone, and routes Source Control uniformly"
    )
    func utilityHostAndRailContract() throws {
        let navigator = try Self.source(
            "Sources/RafuApp/Views/WorkspaceNavigatorView.swift"
        )
        let sharedStyles = try Self.source(
            "Sources/RafuApp/Support/RafuWorkbenchStyles.swift"
        )

        #expect(!navigator.contains("private var panelHeader"))
        #expect(!navigator.contains("sidebarBackground.opacity(0.92)"))
        // Round 3 (left Activity Rail, user decision 2026-10-19): every
        // navigator mode is a peer in the SAME left sidebar pane as Files,
        // so it shares Files' own sidebar tone rather than the former
        // right-panel elevated card tone.
        #expect(navigator.contains(".rafuFrameSurface(.sidebar)"))
        #expect(navigator.contains("SourceControlPanelView(session: session)"))
        #expect(
            navigator.components(separatedBy: "RafuUtilityPanelHeader(").count - 1 == 1
        )
        #expect(
            navigator.components(separatedBy: "RafuRailButtonStyle(").count - 1 >= 1
        )
        #expect(
            navigator.contains(
                ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)"
            )
        )
        #expect(
            sharedStyles.contains(
                ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)"
            )
        )
    }

    @Test(
        "Search uses one concrete header, labelled options, disclosure, and actionless empty state")
    func searchHierarchyContract() throws {
        let navigator = try Self.source(
            "Sources/RafuApp/Views/WorkspaceNavigatorView.swift"
        )

        #expect(navigator.contains("title: \"Search\""))
        #expect(navigator.contains("DisclosureGroup(\"File filters\""))
        // Option toggles are 24 x 22 icon toggles with tooltip + accessibility
        // labels; no wrapped words such as "Ca se" or "Reg ex".
        #expect(navigator.contains("glyph: .text(\"Aa\"), label: \"Match Case\""))
        #expect(navigator.contains("label: \"Whole Word\""))
        #expect(navigator.contains("label: \"Regular Expression\""))
        #expect(!navigator.contains("\"Case\", accessibilityLabel"))
        #expect(RafuOptionToggle.width == 24)
        #expect(RafuOptionToggle.height == 22)
        #expect(navigator.contains("RafuPanelEmptyState("))
        #expect(navigator.contains("title: \"Search Workspace\""))
    }

    @Test("Source Control owns both repository states and keeps the dense Git body")
    func sourceControlStateAndDensityContract() throws {
        let source = try Self.source("Sources/RafuApp/Views/GitInspectorView.swift")
        let wrapperStart = try #require(source.range(of: "struct SourceControlPanelView"))
        let inspectorStart = try #require(source.range(of: "struct GitInspectorView"))
        let wrapper = String(source[wrapperStart.lowerBound..<inspectorStart.lowerBound])
        let inspector = String(source[inspectorStart.lowerBound...])

        #expect(wrapper.components(separatedBy: "RafuUtilityPanelHeader(").count - 1 == 1)
        #expect(wrapper.contains("title: \"Source Control\""))
        #expect(wrapper.contains("if session.gitSnapshot != nil"))
        #expect(wrapper.contains("title: \"No Git Repository\""))
        #expect(wrapper.contains("Button(\"Initialize Repository\")"))
        #expect(wrapper.contains(".buttonStyle(RafuProminentButtonStyle())"))
        #expect(wrapper.contains("private var repositoryContext"))

        #expect(inspector.contains("title: \"No Changes\""))
        #expect(!inspector.contains("Button(\"Initialize Repository\")"))
        #expect(inspector.contains("switch session.gitInspectorSection"))
        #expect(inspector.contains("case .changes:"))
        #expect(inspector.contains("case .worktrees:"))
        #expect(inspector.contains("case .history:"))
        #expect(inspector.contains(".frame(height: rowHeight)"))
        #expect(inspector.contains("@RafuRowHeight(.sourceControl) private var rowHeight"))
        #expect(inspector.contains(".frame(maxWidth: .infinity, alignment: .leading)"))
        // The commit composer (Option B) is its own view and paints no card:
        // the field is its only fill, and the drafting border has the
        // field's radius.
        #expect(inspector.contains("GitCommitComposerView(session: session)"))
        let composer = try Self.source("Sources/RafuApp/Views/GitCommitComposerView.swift")
        #expect(!composer.contains("cardBackground"))
        #expect(!composer.contains("RafuMetrics.radiusDenseCard"))
        #expect(composer.contains(".rafuField(isFocused:"))
        #expect(composer.contains("cornerRadius: RafuMetrics.radiusField"))
        #expect(composer.contains(".padding(.horizontal, RafuMetrics.sidebarTextInset)"))
    }

    @Test("Source Control modes fill the utility width and expose the selected section")
    func sourceControlSegmentedNavigationContract() throws {
        let source = try Self.source("Sources/RafuApp/Views/GitInspectorView.swift")
        let controls = try Self.source("Sources/RafuApp/Support/RafuControlStyles.swift")

        #expect(source.contains("items: GitInspectorSection.allCases"))
        #expect(source.contains("selection: $session.gitInspectorSection"))
        #expect(source.contains("RafuSegmentedPicker("))
        #expect(!source.contains("GitSectionPicker"))
        #expect(source.contains("symbol: { $0.symbolName }"))
        #expect(source.contains(".accessibilityLabel(\"Source Control section\")"))
        #expect(source.contains(".accessibilityValue(session.gitInspectorSection.title)"))
        #expect(
            controls.components(separatedBy: ".frame(maxWidth: fillsWidth ? .infinity : nil)")
                .count - 1 >= 2
        )
        #expect(
            GitInspectorSection.allCases == [.changes, .history, .worktrees]
        )
    }

    @Test("Branch picker remains native, bounded, and exposes full names")
    func branchPopoverSourceContract() throws {
        let dropdown = try Self.source(
            "Sources/RafuApp/Support/RafuSearchableDropdown.swift"
        )
        let git = try Self.source("Sources/RafuApp/Views/GitInspectorView.swift")
        let status = try Self.source("Sources/RafuApp/Views/WorkspaceStatusBar.swift")

        #expect(dropdown.contains(".popover(isPresented: $isPresented, arrowEdge: .bottom)"))
        #expect(dropdown.contains("RafuMetrics.radiusTransientPopover"))
        #expect(dropdown.contains("RafuDropdownRowPresentation.resolve("))
        #expect(dropdown.contains(".help(text(item))"))
        #expect(dropdown.contains(".truncationMode(.middle)"))
        #expect(git.contains(".help(\"Switch, create, or merge branches — \\(snapshot.branch)\")"))
        #expect(status.contains("\"Current branch \\(presentation.label) — switch branches\""))
    }

    private static func source(_ path: String, file: StaticString = #filePath) throws -> String {
        var directory = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while directory.path != "/" {
            if FileManager.default.fileExists(
                atPath: directory.appending(path: "Package.swift").path
            ) {
                return try String(
                    contentsOf: directory.appending(path: path),
                    encoding: .utf8
                )
            }
            directory = directory.deletingLastPathComponent()
        }
        throw UtilityPanelPresentationTestError.repositoryRootNotFound
    }

    private enum UtilityPanelPresentationTestError: Error {
        case repositoryRootNotFound
    }
}
