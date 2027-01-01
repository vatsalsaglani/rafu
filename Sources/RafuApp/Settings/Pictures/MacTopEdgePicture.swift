import RafuWidgetShared
import SwiftUI

/// The one picture of Settings ▸ Notch & Island: the top edge of a Mac with
/// the companion, its open panel, the alerts or the Live Activity. It shows
/// the stored values, or the choice under the pointer. All words and all
/// "shows / does not show" answers come from `MacTopEdge`.
///
/// Its height never changes: a taller picture would push the rows away from
/// the pointer, and the preview would switch on and off.
struct MacTopEdgePicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @Environment(\.rafuTypeScale) private var scale
    let settings: MacTopEdge.Settings
    let thisMac: NotchCompanionSurface
    @Binding var example: NotchSettingsPage.Example

    var body: some View {
        let edge = edge
        SettingsPicture(result: edge.result) {
            controls
        } drawing: {
            MacTopEdgeDrawing(edge: edge).allowsHitTesting(false)
        }
    }

    /// The part and the values of the row under the pointer win, until the
    /// pointer leaves.
    private var edge: MacTopEdge {
        let hovered = preview?.hovered?.row
        return MacTopEdge(
            preview.map { settings.previewed($0) } ?? settings, mac: example.mac ?? thisMac,
            moment: hovered.flatMap(MacTopEdge.moment(of:)) ?? example.moment,
            section: hovered.flatMap(MacTopEdge.section(of:)) ?? example.section)
    }

    private var controls: some View {
        MeetingFlowLayout(spacing: 7, lineSpacing: 4) {
            MacTopEdgeControl(
                title: "Example Mac",
                segments: [NotchCompanionSurface.notch, .island, .pill].map {
                    CustomizeSegment(
                        id: $0.exampleID,
                        title: $0.exampleTitle + ($0 == thisMac ? " · this Mac" : ""))
                },
                selection: (example.mac ?? thisMac).exampleID
            ) { id in
                example.mac = [.notch, .island, .pill].first { $0.exampleID == id }
            }
            MacTopEdgeControl(
                title: "Show", segments: Self.moments, selection: shownMoment.rawValue
            ) { id in
                example.moment = MacTopEdge.Moment(rawValue: id) ?? .rest
                example.section = nil
            }
        }
        // The controls of an example are smaller than those of the settings.
        .environment(\.rafuTypeScale, scale * 0.88)
    }

    private var shownMoment: MacTopEdge.Moment {
        (preview?.hovered?.row).flatMap(MacTopEdge.moment(of:)) ?? example.moment
    }

    /// A build without the Live Activity has no part for it.
    private static let moments = MacTopEdge.Moment.allCases
        .filter { $0 != .liveActivity || LiveActivitySettingsModel.isFeatureBuilt }
        .map { CustomizeSegment(id: $0.rawValue, title: $0.title) }
}

nonisolated extension NotchCompanionSurface {
    fileprivate var exampleID: String {
        switch self {
        case .notch: "notch"
        case .island: "island"
        case .pill: "plain"
        }
    }

    fileprivate var exampleTitle: String {
        switch self {
        case .notch: "Notch"
        case .island: "Dynamic Island"
        case .pill: "No notch"
        }
    }
}

private struct MacTopEdgeControl: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let segments: [CustomizeSegment]
    let selection: String
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            // The selected word is bold. The widest selection gives the width,
            // so that the two controls never change to two lines.
            ZStack(alignment: .leading) {
                ForEach(segments) { segment in
                    CustomizeSegments(
                        title: title, segments: segments, selection: segment.id
                    ) { _ in }
                }
                .hidden()
                .accessibilityHidden(true)
                CustomizeSegments(
                    title: title, segments: segments, selection: selection, select: select)
            }
        }
        .fixedSize()
    }
}

/// One line at the bottom of the screen.
private struct MacTopEdgeFact: View {
    @Environment(\.rafuTheme) private var theme
    let text: String

    var body: some View {
        Text("\(Image(systemName: "info.circle")) \(text)")
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textPrimary)
    }
}

// MARK: - The drawing

/// One point of a real screen is `zoom` points here, for the places and sizes
/// that come from the geometry of the companion. Text is larger than that, so
/// that the user can read it.
private struct MacTopEdgeDrawing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.settingsIsNarrow) private var isNarrow
    @Environment(\.rafuTypeScale) private var unit
    let edge: MacTopEdge

    private static let zoom: CGFloat = 0.7
    private static let height: CGFloat = 152
    /// A narrow window can need a second line for the fact.
    private static let narrowHeight: CGFloat = 168

    private var screen: NotchScreenMetrics { MacTopEdgeSample.screen(edge.mac) }
    private var zoom: CGFloat { Self.zoom * unit }
    private var barHeight: CGFloat { (screen.frame.maxY - screen.visibleFrame.maxY) * zoom }
    private var allowsPill: Bool { edge.presence.showsPanel }

    var body: some View {
        let outline = UnevenRoundedRectangle(
            topLeadingRadius: 9, bottomLeadingRadius: 3, bottomTrailingRadius: 3,
            topTrailingRadius: 9, style: .continuous)
        ZStack(alignment: .top) {
            theme.palette.selection
            menuBar
            housing
            content
            VStack(spacing: 7 * unit) {
                if edge.moment == .liveActivity { MacTopEdgeOrder(edge: edge) }
                if let fact = edge.fact { MacTopEdgeFact(text: fact) }
            }
            .padding(.horizontal, 10 * unit)
            .padding(.bottom, 6 * unit)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(maxWidth: .infinity)
        .frame(height: (isNarrow ? Self.narrowHeight : Self.height) * unit)
        .background(theme.palette.editorBackground)
        .clipShape(outline)
        .padding(EdgeInsets(top: 3, leading: 3, bottom: 0, trailing: 3))
        .background(Color.black, in: outline)
        // A still picture: the mascot has no task here.
        .environment(\.rafuMotionAllowed, false)
    }

    // MARK: The menu bar

    private var menuBar: some View {
        HStack(spacing: 9 * unit) {
            Text("Rafu").fontWeight(.bold)
            Text("File")
            Spacer(minLength: 0)
            if edge.mac != .island, let island = edge.island {
                MacTopEdgeCompactIsland(state: island)
                    .padding(.horizontal, 7 * unit)
                    .padding(.vertical, 2 * unit)
                    .background(.black, in: .capsule)
            }
            if edge.presence.showsMenuBarItem { menuBarItem }
            Text("Mon 9:41")
        }
        .font(.rafu(10.5))
        .foregroundStyle(theme.palette.textPrimary)
        .lineLimit(1)
        .padding(.horizontal, 10 * unit)
        .frame(height: barHeight)
        .background(theme.palette.editorBackground)
    }

    private var menuBarItem: some View {
        let isOpen = edge.host == .menuBar
        return HStack(spacing: 4) {
            UsageSampleRing(size: 12 * unit)
            Text(
                CompanionMenuBarItemText.title(
                    glance: MacTopEdgeSample.glance, attention: MacTopEdgeSample.attention)
            )
            .fontWeight(.semibold)
            .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .frame(height: barHeight - 4 * unit)
        .background(
            isOpen || edge.moment == .hover ? theme.palette.accent.opacity(0.35) : .clear,
            in: .rect(cornerRadius: 5)
        )
        .overlay(alignment: .bottomTrailing) { pointer(isShown: edge.moment == .hover) }
    }

    /// The camera, or the Dynamic Island with what macOS shows in it.
    @ViewBuilder
    private var housing: some View {
        if let rect = NotchHUDGeometry.housingRect(for: screen) {
            if edge.mac == .notch {
                UnevenRoundedRectangle(
                    bottomLeadingRadius: 6 * unit, bottomTrailingRadius: 6 * unit
                )
                .fill(.black)
                .frame(width: rect.width * zoom, height: rect.height * zoom)
            } else {
                island(camera: rect.width * zoom)
                    .padding(.top, NotchIslandGeometry.capsuleTopGap * zoom)
            }
        }
    }

    @ViewBuilder
    private func island(camera: CGFloat) -> some View {
        let height = NotchIslandGeometry.capsuleHeight * zoom
        if let state = edge.island, let request = state.request {
            MacTopEdgeRequestCard(part: request, state: state)
        } else {
            Group {
                if let state = edge.island {
                    MacTopEdgeCompactIsland(state: state).padding(.horizontal, 8 * unit)
                } else {
                    Color.clear
                }
            }
            .frame(minWidth: camera + 26 * unit)
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: height)
            .background(.black, in: .capsule)
        }
    }

    // MARK: The companion and the alerts

    @ViewBuilder
    private var content: some View {
        switch edge.host {
        case .notchPanel, .islandCard:
            MacTopEdgePanel(edge: edge) { strip(isWide: true) }
                .background(alignment: .top) { panelShape }
                .padding(.top, top(of: strip))
        case .menuBar:
            MacTopEdgePanel(edge: edge) { EmptyView() }
                .background(.black, in: .rect(cornerRadius: 12 * unit))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 12 * unit)
                .padding(.top, barHeight + 3)
        case nil:
            closed
        }
    }

    /// The frame of the closed companion, from its own geometry.
    private var strip: CGRect? {
        guard edge.presence.showsPanel else { return nil }
        return edge.hoverState == .resting
            ? NotchCompanionGeometry.restingFrame(for: screen, allowsPill: allowsPill)
            : NotchCompanionGeometry.expandedFrame(for: screen, allowsPill: allowsPill)
    }

    /// The system draws its island over each window of an app.
    private var isCovered: Bool { edge.mac == .island && edge.island?.request != nil }

    private var closed: some View {
        VStack(spacing: 7 * unit) {
            if let strip, !isCovered {
                self.strip(isWide: edge.hoverState != .resting)
                    .frame(width: strip.width * zoom)
                    .background(.black, in: stripShape)
                    .overlay(alignment: .bottomTrailing) {
                        pointer(isShown: edge.moment == .hover)
                    }
                    .offset(x: (strip.midX - screen.frame.midX) * zoom)
            }
            if edge.moment == .alerts { MacTopEdgeAlerts(edge: edge) }
            if edge.moment != .alerts, let empty {
                Text(empty)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.top, 14 * unit)
            }
        }
        .padding(.top, strip == nil || isCovered ? barHeight + 6 * unit : top(of: strip))
    }

    private var empty: String? {
        if edge.moment == .liveActivity {
            return edge.island == nil && edge.mac == .island
                ? "Rafu is not in the Dynamic Island" : nil
        }
        return edge.presence == .none ? "No companion" : nil
    }

    private func top(of rect: CGRect?) -> CGFloat {
        rect.map { (screen.frame.maxY - $0.maxY) * zoom } ?? 0
    }

    private var stripShape: AnyShape {
        edge.mac == .island
            ? AnyShape(Capsule()) : AnyShape(CompanionOutline(limits: .closed))
    }

    private var panelShape: some View {
        Group {
            if edge.mac == .island {
                RoundedRectangle(cornerRadius: NotchIslandGeometry.openCornerRadius * zoom)
                    .fill(.black)
            } else {
                let limits = CompanionOutlineLimits.open
                CompanionOutline(limits: limits).fill(.black)
                    .padding(.horizontal, -limits.shoulder)
            }
        }
    }

    /// The row with the mark and the status, as `CompanionWingsView` and
    /// `CompanionIslandWingsView` draw it.
    private func strip(isWide: Bool) -> some View {
        HStack(spacing: 5 * unit) {
            mark
            if edge.mac == .island {
                Spacer(minLength: 0)
                if isWide { Text(MacTopEdgeSample.glance.percentText) }
                UsageSampleRing(size: 13 * unit)
            } else {
                if isWide || edge.mac == .pill { Spacer(minLength: 0) }
                MacTopEdgeStatus(isWide: isWide || edge.mac == .pill)
                if !isWide, edge.mac == .notch { Spacer(minLength: 0) }
            }
        }
        .font(.rafu(10.5, weight: .semibold))
        .foregroundStyle(NotchInk(theme: theme).primary)
        .padding(.horizontal, 7 * unit)
        .frame(height: (strip?.height ?? 0) * zoom)
    }

    @ViewBuilder
    private var mark: some View {
        if edge.showsMascot {
            RafuMascotYarnView(
                state: RafuMascotState(mood: .working, label: "", replyID: nil), size: 16 * unit,
                strip: RafuMascotStrip(engaged: false, claimBounce: { _ in false })
            )
            .environment(\.rafuMascotYarnLook, edge.yarn)
        } else {
            RafuBrandMarkView().frame(width: 12 * unit, height: 12 * unit)
        }
    }

    @ViewBuilder
    private func pointer(isShown: Bool) -> some View {
        if isShown {
            Image(systemName: "cursorarrow")
                .font(.rafu(15, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 1)
                .offset(x: -16 * unit, y: 9 * unit)
        }
    }
}

/// The counts of the strip: agents that need you, then the others.
private struct MacTopEdgeStatus: View {
    @Environment(\.rafuTheme) private var theme
    let isWide: Bool

    var body: some View {
        let ink = NotchInk(theme: theme)
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                Circle().fill(ink.accent).frame(width: 5, height: 5)
                Text("\(MacTopEdgeSample.attention)").foregroundStyle(ink.accent)
            }
            if isWide {
                count("point.3.connected.trianglepath.dotted", MacTopEdgeSample.agents)
                count("macwindow", MacTopEdgeSample.windows).foregroundStyle(ink.secondary)
            }
        }
        .monospacedDigit()
    }

    private func count(_ symbol: String, _ value: Int) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.rafu(8.5, weight: .medium))
            Text("\(value)")
        }
    }
}

private struct UsageSampleRing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let size: CGFloat

    var body: some View {
        let ink = UsageCardInk.notch(theme: theme, increasedContrast: contrast == .increased)
        let glance = MacTopEdgeSample.glance
        RafuProgressRing(
            arcs: [
                .init(
                    fraction: glance.fraction, color: ink.color(for: glance.tone),
                    track: ink.trackColor)
            ], size: size, lineWidth: 2.5, gap: 0)
    }
}

/// The open panel, the card of the pill or the card of the menu bar item: its
/// tabs and one line of the open one.
private struct MacTopEdgePanel<Strip: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var unit
    let edge: MacTopEdge
    @ViewBuilder let strip: Strip

    var body: some View {
        let ink = NotchInk(theme: theme)
        VStack(alignment: .leading, spacing: 6 * unit) {
            strip
            VStack(alignment: .leading, spacing: 6 * unit) {
                if edge.host != .islandCard {
                    HStack(spacing: 3 * unit) {
                        ForEach(edge.sections) { section in
                            let isSelected = section == edge.selected
                            HStack(spacing: 3) {
                                Image(systemName: section.symbol).font(.rafu(9))
                                Text(section.title)
                            }
                            .font(.rafu(10.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? theme.palette.onAccent : ink.secondary)
                            .padding(.horizontal, 7 * unit)
                            .padding(.vertical, 2.5 * unit)
                            .background(
                                isSelected ? ink.accent : Color.white.opacity(0.12), in: .capsule)
                        }
                    }
                    .fixedSize()
                }
                content.foregroundStyle(ink.primary)
            }
            .font(.rafu(10.5))
            .padding(.horizontal, 10 * unit)
            .padding(.bottom, 9 * unit)
            .padding(.top, edge.host == .menuBar ? 9 * unit : 0)
        }
        .lineLimit(1)
        .frame(minWidth: 230 * unit, alignment: .leading)
        .fixedSize()
    }

    @ViewBuilder
    private var content: some View {
        let ink = NotchInk(theme: theme)
        switch edge.selected {
        case .ensembles:
            Text(
                "atlas-api · \(MacTopEdgeSample.agents) agents run · \(MacTopEdgeSample.attention) needs you"
            )
        case .upNext:
            Text("Codex asks to run a command")
        case .nowPlaying:
            Text(edge.nowPlayingAnyApp ? "Each app, also browsers and video" : "Music and Spotify")
        case .usage:
            HStack(spacing: 12 * unit) {
                ForEach(MacTopEdgeSample.usage.agents, id: \.id) { agent in
                    let used = agent.session ?? 0
                    HStack(spacing: 5 * unit) {
                        Text(agent.name)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18))
                            Capsule().fill(ink.accent)
                                .frame(width: max(3, 42 * unit * CGFloat(used) / 100))
                        }
                        .frame(width: 42 * unit, height: 4 * unit)
                        Text(
                            RafuActivityPresentation.percentText(used: used, showsRemaining: false)
                        )
                        .monospacedDigit()
                    }
                }
            }
        case .meetings:
            HStack(spacing: 5) {
                Image(systemName: "record.circle").foregroundStyle(.red)
                Text("Recording · 12:40")
            }
        case nil:
            EmptyView()
        }
    }
}

// MARK: - Alerts

private struct MacTopEdgeAlerts: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var unit
    let edge: MacTopEdge

    var body: some View {
        HStack(alignment: .top, spacing: 7 * unit) {
            if edge.showsApprovalCard {
                card(
                    "Codex asks to run a command", text: MacTopEdgeSample.command,
                    isCode: true, surface: .black, ink: NotchInk(theme: theme).primary
                ) {
                    MacTopEdgePill("Allow", isMain: true)
                    MacTopEdgePill("Deny")
                }
            }
            if edge.showsAlert {
                // Black only at a notch; else it has the surface of the theme.
                let isBlack = edge.mac == .notch
                card(
                    "Terminal “build” needs you", text: "Tests passed. Continue? (y/n)",
                    isCode: false,
                    surface: isBlack ? .black : theme.palette.elevatedBackground,
                    ink: isBlack ? NotchInk(theme: theme).primary : theme.palette.textPrimary
                ) {
                    Text("Reply…")
                        .opacity(0.75)
                        .frame(maxWidth: 120 * unit, alignment: .leading)
                        .padding(.horizontal, 6 * unit)
                        .padding(.vertical, 1.5 * unit)
                        .background(
                            isBlack ? Color.white.opacity(0.14) : theme.palette.fieldBackground,
                            in: .rect(cornerRadius: 5))
                }
            }
            if edge.showsNotification { notification }
            if !edge.showsApprovalCard, !edge.showsAlert, !edge.showsNotification {
                Text("Nothing shows here")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.top, 10 * unit)
            }
        }
        .padding(.horizontal, 8 * unit)
        .frame(maxWidth: .infinity)
    }

    private func card(
        _ title: String, text: String, isCode: Bool, surface: Color, ink: Color,
        @ViewBuilder buttons: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 3 * unit) {
            Text(title).fontWeight(.semibold)
            Text(text)
                .font(isCode ? .rafu(10, design: .monospaced) : .rafu(10))
                .opacity(0.8)
            HStack(spacing: 4 * unit, content: buttons).padding(.top, 1)
        }
        .font(.rafu(10.5))
        .foregroundStyle(ink)
        .lineLimit(2)
        .minimumScaleFactor(0.9)
        .padding(.horizontal, 9 * unit)
        .padding(.vertical, 6 * unit)
        .background(surface, in: .rect(cornerRadius: 9 * unit))
        .overlay {
            RoundedRectangle(cornerRadius: 9 * unit).strokeBorder(theme.palette.borderSubtle)
        }
    }

    private var notification: some View {
        HStack(spacing: 6 * unit) {
            RafuBrandMarkView().frame(width: 16 * unit, height: 16 * unit)
            VStack(alignment: .leading, spacing: 1) {
                Text("Notification").fontWeight(.semibold)
                Text("Terminal “build” needs you").font(.rafu(10))
                    .foregroundStyle(theme.palette.textSecondary)
            }
        }
        .font(.rafu(10.5))
        .foregroundStyle(theme.palette.textPrimary)
        .lineLimit(2)
        .minimumScaleFactor(0.9)
        .padding(.horizontal, 9 * unit)
        .padding(.vertical, 6 * unit)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 9 * unit))
        .overlay {
            RoundedRectangle(cornerRadius: 9 * unit).strokeBorder(theme.palette.borderStrong)
        }
    }
}

private struct MacTopEdgePill: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var unit
    let title: String
    let isMain: Bool

    init(_ title: String, isMain: Bool = false) {
        self.title = title
        self.isMain = isMain
    }

    var body: some View {
        Text(title)
            .font(.rafu(10, weight: isMain ? .semibold : .regular))
            .foregroundStyle(isMain ? theme.palette.onAccent : .white)
            .padding(.horizontal, 8 * unit)
            .padding(.vertical, 1.5 * unit)
            .background(
                isMain ? theme.palette.accent : Color.white.opacity(0.18),
                in: .rect(cornerRadius: 5 * unit))
    }
}

// MARK: - Live Activity

private struct MacTopEdgeIslandFace: View {
    @RafuScaled(16) private var size
    let state: RafuActivityState

    var body: some View {
        let mood: RafuMascotMood =
            switch RafuActivityArt.mascotFile(for: state) {
            case RafuActivityArt.mascotNeedsYou: .needsYou
            case RafuActivityArt.mascotWorking: .working
            case RafuActivityArt.mascotReplyReady: .replyReady
            default: .idle
            }
        RafuMascotYarnView(
            state: RafuMascotState(mood: mood, label: "", replyID: nil), size: size,
            strip: RafuMascotStrip(engaged: false, claimBounce: { _ in false })
        )
        // The pictures of the real Live Activity have plain yarn.
        .environment(\.rafuMascotYarnLook, .theme)
        if let name = state.wordmark { Text(name).fontWeight(.semibold) }
    }
}

/// The closed island, or the item in the menu bar.
private struct MacTopEdgeCompactIsland: View {
    @Environment(\.rafuTypeScale) private var unit
    let state: RafuActivityState

    var body: some View {
        HStack(spacing: 6 * unit) {
            MacTopEdgeIslandFace(state: state)
            switch state.scene {
            case .meeting:
                Image(systemName: "record.circle").foregroundStyle(.red)
                Text("12:40").monospacedDigit()
            case .usage:
                UsageSampleRing(size: 12 * unit)
                Text(MacTopEdgeSample.glance.percentText)
            case .request, .agents:
                Text(RafuActivityPresentation.compactText(for: state) ?? "")
                    .foregroundStyle(state.scene == .request ? .orange : .white)
            case .idle:
                EmptyView()
            }
        }
        .font(.rafu(10.5, weight: .medium))
        .foregroundStyle(.white)
        .lineLimit(1)
    }
}

/// The open island with a request.
private struct MacTopEdgeRequestCard: View {
    @Environment(\.rafuTypeScale) private var unit
    let part: RafuActivityState.RequestPart
    let state: RafuActivityState

    var body: some View {
        VStack(alignment: .leading, spacing: 5 * unit) {
            HStack(spacing: 6 * unit) {
                MacTopEdgeIslandFace(state: state)
                Text(
                    part.summary == nil
                        ? RafuActivityPresentation.requestHeadline(part)
                        : RafuActivityPresentation.requestTitle(for: part)
                )
                .fontWeight(.semibold)
                Spacer(minLength: 14 * unit)
                Text(RafuActivityPresentation.compactText(for: state) ?? "")
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 5 * unit) {
                if let summary = part.summary {
                    Text(summary)
                        .font(.rafu(10.5, design: .monospaced))
                        .padding(.horizontal, 6 * unit)
                        .padding(.vertical, 1.5 * unit)
                        .background(Color.white.opacity(0.1), in: .rect(cornerRadius: 4))
                }
                Spacer(minLength: 0)
                if let note = RafuActivityPresentation.requestNote(
                    for: part, showsControls: state.showsControls)
                {
                    Text(note).opacity(0.7)
                }
                ForEach(
                    MacTopEdge.buttonNames(part, showsControls: state.showsControls), id: \.self
                ) { MacTopEdgePill($0, isMain: $0 == "Allow") }
            }
        }
        .font(.rafu(10.5))
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 12 * unit)
        .padding(.vertical, 7 * unit)
        .frame(width: 290 * unit)
        .background(.black, in: .rect(cornerRadius: 16 * unit))
    }
}

/// The states in the order of the list. The one that shows has a frame; a
/// state that is off has a line through it.
private struct MacTopEdgeOrder: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var unit
    let edge: MacTopEdge

    var body: some View {
        HStack(spacing: 5 * unit) {
            ForEach(Array(edge.scenes.order.enumerated()), id: \.element) { index, kind in
                let isShown = kind == edge.island?.scene
                let isOn = edge.scenes.isOn(kind)
                Text("\(index + 1) \(RafuActivityPresentation.sceneTitle(kind))")
                    .strikethrough(!isOn)
                    .font(.rafu(10.5, weight: isShown ? .semibold : .regular))
                    .foregroundStyle(
                        isShown ? theme.palette.textPrimary : theme.palette.textSecondary
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 7 * unit)
                    .padding(.vertical, 2 * unit)
                    .background(theme.palette.editorBackground, in: .capsule)
                    .overlay {
                        Capsule().strokeBorder(
                            isShown ? theme.palette.accent : theme.palette.borderSubtle,
                            lineWidth: isShown ? 1.5 : 1)
                    }
            }
        }
        .padding(.horizontal, 8 * unit)
    }
}
