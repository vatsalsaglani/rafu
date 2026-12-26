import SwiftUI

/// The right side of the page: the preview on its wallpaper, the scene and
/// zoom buttons, and the line that says what the last option does.
struct CustomizeStage<Preview: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Binding var state: CustomizePreviewState
    let preview: Preview

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            preview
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
                .frame(minHeight: 31, alignment: .top)
        }
    }

    private var explanation: Text {
        guard let title = state.explanation.title else { return Text(state.explanation.text) }
        let bold = Text(title).fontWeight(.semibold).foregroundStyle(theme.palette.textPrimary)
        return Text("\(bold) \(state.explanation.text)")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

/// A still desktop: three soft lights in the colours of the theme. Drawn one
/// time for each size and theme.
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

    private static func colors(
        _ theme: RafuTheme
    ) -> (base: Color, cool: Color, violet: Color, warm: Color) {
        let palette = theme.palette
        func mix(_ color: Color, _ other: Color, _ part: Double) -> Color {
            color.mix(with: other, by: part, in: .device)
        }
        return theme.isDark
            ? (
                palette.editorBackground.mix(with: .black, by: 0.1, in: .device),
                mix(palette.appBackground, mix(palette.info, palette.violet, 0.4), 0.22),
                mix(palette.appBackground, palette.violet, 0.33),
                mix(palette.appBackground, palette.error, 0.38)
            )
            : (
                palette.textPrimary,
                mix(palette.editorBackground, palette.info, 0.2),
                palette.borderSubtle,
                mix(palette.editorBackground, palette.warning, 0.28)
            )
    }
}
