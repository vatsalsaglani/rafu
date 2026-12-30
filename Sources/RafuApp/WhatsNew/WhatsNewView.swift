import RafuCore
import SwiftUI

/// The tour: one page for each feature, with a picture, a few words and its
/// buttons. The icons below go to a page, as the arrow keys do.
struct WhatsNewView: View {
    let tour: WhatsNewTour
    let isAfterUpdate: Bool
    let assets: WhatsNewAssets
    var isFullScreen = false
    var settings = AppearanceSettings.shared
    var actions = WhatsNewActions()

    @State private var index: Int
    @State private var playback: WhatsNewPlayback
    /// The value of `AppearanceSettings.changeSerial` after the change that this
    /// window made. Undo shows only while that is the last change.
    @State private var lookSerial: Int?
    @State private var message: String?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.rafuMotionLevel) private var motion
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    init(
        tour: WhatsNewTour, isAfterUpdate: Bool, assets: WhatsNewAssets,
        isFullScreen: Bool = false, settings: AppearanceSettings = .shared,
        actions: WhatsNewActions = .init(), index: Int = 0, playback: WhatsNewPlayback = .init(),
        lookSerial: Int? = nil
    ) {
        self.tour = tour
        self.isAfterUpdate = isAfterUpdate
        self.assets = assets
        self.isFullScreen = isFullScreen
        self.settings = settings
        self.actions = actions
        _index = State(initialValue: index)
        _playback = State(initialValue: playback)
        _lookSerial = State(initialValue: lookSerial)
    }

    private var pages: [WhatsNewTour.Page] { tour.pages }
    private var page: WhatsNewTour.Page { pages[index] }
    private var feature: WhatsNewContent.Feature { page.feature }
    private var isLast: Bool { index == pages.count - 1 }

    var body: some View {
        let timeline = WhatsNewTimeline(feature.media)
        VStack(spacing: 0) {
            titleRow(canMove: timeline != nil && !reduceMotion)
            VStack(spacing: 12) {
                pageContent(timeline)
                    .id(page.id)
                    .transition(.asymmetric(insertion: entrance, removal: .identity))
                pageButtons
            }
            .padding(EdgeInsets(top: 4, leading: 18, bottom: 12, trailing: 18))
            .frame(maxHeight: .infinity)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rafuFrameSurface(.app)
        .background { keys }
        .task(id: PlayKey(run: playback.run, moves: moves(timeline))) {
            guard let timeline, moves(timeline) else { return }
            await playback.play(timeline, clock: ContinuousClock())
        }
    }

    private struct PlayKey: Equatable {
        let run: Int
        let moves: Bool
    }

    /// Reduce Motion, the motion option, a hidden window and the pause button
    /// all stop the page.
    private func moves(_ timeline: WhatsNewTimeline?) -> Bool {
        timeline != nil && motionAllowed && !reduceMotion && !playback.isStopped
    }

    private var entrance: AnyTransition {
        motion == .full && !reduceMotion
            ? .opacity.combined(with: .offset(y: 6)).combined(with: .scale(scale: 0.985))
            : .opacity
    }

    // MARK: Title row

    /// It is on the line of the system buttons of the window.
    private func titleRow(canMove: Bool) -> some View {
        HStack(spacing: 10) {
            RafuMascotYarnFigure(mood: .idle, size: 34, pixelRoom: 2)
                .offset(y: 4)
                .frame(width: 26, height: WindowTitlebarRow.height)
            Text("What's New")
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(page.version)
                .font(.rafu(11))
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
                .overlay { Capsule().strokeBorder(theme.palette.borderSubtle) }
                .accessibilityLabel("Version \(page.version)")
            if isAfterUpdate {
                Text(greeting)
                    .font(.rafu(12))
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if canMove {
                    let name = playback.isStopped ? "Play motion" : "Pause motion"
                    RafuIconButton(
                        name, icon: playback.isStopped ? "play" : "pause", tooltip: name
                    ) { playback.toggle() }
                }
                RafuIconButton("Close", icon: "xmark", tooltip: "Close", shortcut: "esc") {
                    dismissWindow(id: WhatsNewWindow.id)
                }
            }
        }
        .lineLimit(1)
        .foregroundStyle(theme.palette.textSecondary)
        .rafuFrame(minHeight: WindowTitlebarRow.height)
        .padding(.leading, isFullScreen ? 14 : WindowTitlebarRow.trafficLightSpan)
        .padding(.trailing, 12)
        .padding(.bottom, 6)
        .background { TitlebarDragSurface() }
    }

    private var greeting: String {
        if tour.versions.count > 1 {
            return "Freshly mended. News from \(tour.versions.count) releases."
        }
        return lookSerial == nil ? "Freshly mended. Your look stayed as it was." : "Freshly mended."
    }

    // MARK: Page

    private func pageContent(_ timeline: WhatsNewTimeline?) -> some View {
        VStack(spacing: 12) {
            WhatsNewStage(
                feature: feature, version: page.version, assets: assets,
                step: reduceMotion ? timeline?.still ?? 0 : playback.step,
                moves: moves(timeline)
            )
            .frame(minHeight: 180, maxHeight: .infinity)
            HStack(alignment: .bottom, spacing: 18) {
                words
                buttons
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text(feature.title)
                    .font(.rafu(19, weight: .semibold, design: .serif))
                    .foregroundStyle(theme.palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let tag = feature.tag { WhatsNewTag(text: tag) }
            }
            Text(feature.text)
                .font(.rafu(13))
                .lineSpacing(2.5)
                .rafuFrame(maxWidth: 420, alignment: .leading)
            if let message {
                Text(message)
                    .font(.rafu(12, weight: .medium))
                    .foregroundStyle(theme.palette.accent)
            } else if let footnote = feature.footnote {
                Text(footnote).font(.rafu(11).italic())
            }
        }
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            ForEach(feature.buttons, id: \.title) { button in
                if button.action == .rafuLook, wearsRafuLook {
                    lookIsOn
                } else {
                    WhatsNewButton(button.title, isStrong: button.isMain) {
                        perform(button.action)
                    }
                    .keyboardShortcut(button.isMain && !isLast ? .defaultAction : nil)
                }
            }
        }
        .fixedSize()
    }

    private var wearsRafuLook: Bool { settings.look == .rafu && settings.changesOfLook == 0 }

    @ViewBuilder private var lookIsOn: some View {
        Label("Rafu look is on", systemImage: "checkmark")
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textSecondary)
        if settings.canUndo, settings.changeSerial == lookSerial {
            WhatsNewButton("Undo", icon: "arrow.uturn.backward") {
                settings.undo()
                lookSerial = nil
            }
        }
    }

    private func perform(_ action: WhatsNewContent.Action) {
        message = nil
        switch action {
        case .rafuLook:
            if settings.choose(.rafu) { lookSerial = settings.changeSerial }
        case .appearanceSettings:
            SettingsPaneRouter.shared.request(.appearance)
            openSettings()
        case .voiceSettings:
            SettingsPaneRouter.shared.request(.voice)
            openSettings()
        case .openChat: run { await actions.openChat() }
        case .focusMessageField: run { await actions.focusMessageField() }
        case .newNote: run { await actions.newNote() }
        }
    }

    private func run(_ action: @escaping () async -> WhatsNewActions.Outcome) {
        let page = page.id
        Task {
            guard case .message(let text) = await action(), page == self.page.id else { return }
            message = text
            AccessibilityNotification.Announcement(text).post()
        }
    }

    // MARK: Moving between pages

    private var pageButtons: some View {
        HStack(spacing: 4) {
            RafuIconButton("Back", icon: "chevron.left", tooltip: "Back", shortcut: "←") {
                go(to: index - 1)
            }
            .disabled(index == 0)
            HStack(spacing: 4) {
                ForEach(pages.indices, id: \.self) { place in
                    if pages[place].startsVersion {
                        Rectangle().fill(theme.palette.borderSubtle)
                            .rafuFrame(width: 1, height: 14)
                            .padding(.horizontal, 3)
                            .accessibilityHidden(true)
                    }
                    WhatsNewPageButton(feature: pages[place].feature, isCurrent: place == index) {
                        go(to: place)
                    }
                }
            }
            .padding(.horizontal, 14)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Features")
            RafuIconButton("Next", icon: "chevron.right", tooltip: "Next", shortcut: "→") {
                go(to: index + 1)
            }
            .disabled(isLast)
        }
    }

    /// The keys change the page at once; the pointer gets the short entrance.
    private func go(to place: Int, byKey: Bool = false) {
        guard pages.indices.contains(place), place != index else { return }
        let entrance: Animation? =
            byKey
            ? nil
            : motion.limited(reduceMotion: reduceMotion).once(
                .timingCurve(0.23, 1, 0.32, 1, duration: 0.26), reduced: .linear(duration: 0.12))
        let oldVersion = page.version
        withAnimation(entrance) {
            message = nil
            index = place
            playback.begin(WhatsNewTimeline(pages[place].feature.media))
        }
        let page = pages[place]
        let version = page.version == oldVersion ? "" : "Version \(page.version). "
        AccessibilityNotification.Announcement(
            "\(version)\(page.feature.title). \(page.feature.text)"
        ).post()
    }

    /// A menu or a visible button has each of these actions too.
    private var keys: some View {
        Group {
            key(.leftArrow) { go(to: index - 1, byKey: true) }
            key(.upArrow) { go(to: index - 1, byKey: true) }
            key(.rightArrow) { go(to: index + 1, byKey: true) }
            key(.downArrow) { go(to: index + 1, byKey: true) }
            key(.escape) { dismissWindow(id: WhatsNewWindow.id) }
        }
        .buttonStyle(.plain)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button("", action: action)
            .keyboardShortcut(key, modifiers: [])
            .focusable(false)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if let also = tour.also[page.version] {
                Text(also).fixedSize(horizontal: false, vertical: true)
            }
            WhatsNewLink(title: "All changes") {
                if let url = Self.changesURL(page.version) { openURL(url) }
            }
            Spacer(minLength: 0)
            WhatsNewButton("Done", isStrong: isLast) { dismissWindow(id: WhatsNewWindow.id) }
                .keyboardShortcut(isLast ? .defaultAction : nil)
        }
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .rafuFrame(minHeight: 40)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
        }
    }

    /// The release page, which has the section of `CHANGELOG.md`.
    nonisolated static func changesURL(_ version: String) -> URL? {
        URL(string: "https://github.com/vatsalsaglani/rafu/releases/tag/v\(version)")
    }
}
