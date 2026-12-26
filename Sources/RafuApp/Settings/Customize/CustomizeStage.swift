import SwiftUI

/// The right side of the page: the preview on its wallpaper, the scene and
/// zoom buttons, and the line that says what the last option does.
struct CustomizeStage<Preview: CustomizePreview>: View {
    @Environment(\.rafuTheme) private var theme
    let settings: AppearanceSettings
    /// False while another Settings pane shows: then there is no sample window.
    let isShown: Bool
    @Binding private var state: CustomizePreviewState
    @AppStorage private var windowStyle: String
    @AppStorage private var frostLevel: String
    @AppStorage private var frostsContent: Bool
    @AppStorage private var edge: String
    @AppStorage private var colouredIcons: Bool

    init(
        settings: AppearanceSettings, state: Binding<CustomizePreviewState>, isShown: Bool,
        preview: Preview.Type
    ) {
        self.settings = settings
        self.isShown = isShown
        _state = state
        let store = settings.defaults
        _windowStyle = AppStorage(wrappedValue: "", WindowSurfacePreference.styleKey, store: store)
        _frostLevel = AppStorage(
            wrappedValue: "", WindowSurfacePreference.frostLevelKey, store: store)
        _frostsContent = AppStorage(
            wrappedValue: true, WindowSurfacePreference.frostContentKey, store: store)
        _edge = AppStorage(
            wrappedValue: "", WorkbenchLayoutPreferences.sidebarEdgeKey, store: store)
        _colouredIcons = AppStorage(
            wrappedValue: false, FileIconProvider.colouredFileIconsKey, store: store)
    }

    private var look: CustomizePreviewLook {
        CustomizePreviewLook(
            values: settings.effective,
            surface: WindowSurfacePreference.resolve(
                style: windowStyle, level: frostLevel, frostsContent: frostsContent,
                isDark: theme.isDark, reduceTransparency: settings.system.reduceTransparency,
                increaseContrast: settings.system.increaseContrast),
            edge: .resolve(raw: edge), colouredFileIcons: colouredIcons)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                if isShown { Preview(look: look, state: $state) }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background { CustomizeWallpaper(theme: theme) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.palette.borderSubtle, lineWidth: 1) }
            HStack(spacing: 3) {
                ForEach(CustomizePreviewScene.allCases, id: \.self) { scene in
                    RafuIconButton(
                        scene.title, icon: scene.icon, tooltip: scene.title,
                        isActive: state.scene == scene, size: 24
                    ) { state.pick(scene) }
                }
                Spacer(minLength: 0)
                if let fit = state.fit { CustomizeFitChip(fit: fit) }
                ForEach(CustomizePreviewZoom.allCases, id: \.self) { zoom in
                    RafuIconButton(
                        zoom.title,
                        icon: zoom == .wholeWindow ? "viewfinder" : "1.magnifyingglass",
                        tooltip: zoom.title, isActive: state.zoom == zoom, size: 24
                    ) { state.zoom = zoom }
                }
            }
            explanation
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .rafuFrame(minHeight: 31, alignment: .top)
        }
    }

    private var explanation: Text {
        guard let title = state.explanation.title else { return Text(state.explanation.text) }
        let bold = Text(title).fontWeight(.semibold).foregroundStyle(theme.palette.textPrimary)
        return Text("\(bold) \(state.explanation.text)")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

/// "15 of 17 rows · 6 cut short": what a larger text size or density costs.
private struct CustomizeFitChip: View {
    @Environment(\.rafuTheme) private var theme
    let fit: PreviewFit

    var body: some View {
        let palette = theme.palette
        let border =
            fit.isWarning
            ? palette.borderSubtle.mix(with: palette.warning, by: 0.6, in: .device)
            : palette.borderSubtle
        ViewThatFits(in: .horizontal) {
            Text(fit.text).lineLimit(1)
            Text(fit.shortText).lineLimit(1)
            Text(fit.rowsText).lineLimit(1)
        }
        .font(.rafu(11))
        .foregroundStyle(fit.isWarning ? palette.textPrimary : palette.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
        .background(fit.isWarning ? palette.warning.opacity(0.1) : .clear, in: .capsule)
        .overlay { Capsule().strokeBorder(border, lineWidth: 1) }
        .help(fit.text + ". " + PreviewFit.help)
    }
}

/// A still desktop: three soft lights. Drawn one time for each size and theme.
private struct CustomizeWallpaper: View {
    let theme: RafuTheme

    var body: some View {
        let colors = Self.colors(theme)
        Canvas(opaque: true) { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colors.base))
            // The centre and the radii are parts of the size.
            for (color, center, radius) in [
                (colors.warm, UnitPoint(x: 0.5, y: 1.1), CGSize(width: 0.72, height: 0.48)),
                (colors.violet, UnitPoint(x: 1, y: 0.2), CGSize(width: 0.54, height: 0.54)),
                (colors.cool, UnitPoint(x: 0.1, y: 0), CGSize(width: 0.72, height: 0.54)),
            ] {
                context.drawLayer { layer in
                    layer.translateBy(x: center.x * size.width, y: center.y * size.height)
                    layer.scaleBy(x: radius.width * size.width, y: radius.height * size.height)
                    layer.fill(
                        Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                        with: .radialGradient(
                            Gradient(colors: [color, color.opacity(0)]), center: .zero,
                            startRadius: 0, endRadius: 1))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The colours of the design page. A desktop has its own colours, so a
    /// theme that the design does not have uses those of Indigo or Khadi.
    private static func colors(
        _ theme: RafuTheme
    ) -> (base: Color, cool: Color, violet: Color, warm: Color) {
        let hex =
            switch theme.name {
            case "Moss": ("#14261F", "#23382A", "#3B3A1E")
            case "Slate": ("#3B4560", "#4C4A66", "#6A5650")
            case "Chalk": ("#CFD8EE", "#E2DEF2", "#F0DCD6")
            default:
                theme.isDark
                    ? ("#1B2140", "#3A2A52", "#5A2E2A") : ("#CDD3E6", "#E6D9C8", "#E9C3AD")
            }
        return (
            Color(rafuHex: "#20232B"), Color(rafuHex: hex.0), Color(rafuHex: hex.1),
            Color(rafuHex: hex.2)
        )
    }
}
