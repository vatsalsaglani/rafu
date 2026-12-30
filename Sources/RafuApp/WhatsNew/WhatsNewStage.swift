import RafuCore
import SwiftUI

/// The picture of a page in its frame with the thread border. It takes no click
/// and no focus; VoiceOver reads one text for it.
struct WhatsNewStage: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let feature: WhatsNewContent.Feature
    let version: String
    let assets: WhatsNewAssets
    let step: Int
    let moves: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        media
            // A picture of the app does not follow the size of the text around it.
            .rafuTypeScope(1)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background(backdrop)
            .clipShape(shape)
            .overlay { shape.strokeBorder(border, lineWidth: 1.5) }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(feature.picture)
            .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private var media: some View {
        switch feature.media {
        case .stills(let names):
            WhatsNewStills(names: names, version: version, assets: assets, step: step)
                .padding(14)
        case .scene(.messageField): WhatsNewFieldScene(step: step, moves: moves)
        case .scene(.note): WhatsNewNoteScene()
        case .scene(.glass): WhatsNewGlassScene(step: step, moves: moves)
        case .scene(.effort): WhatsNewEffortScene().padding(14)
        case .scene(.mascot): WhatsNewMascotScene(step: step, moves: moves)
        case .scene(.replyViews): WhatsNewReplyViewsScene()
        case .scene(.themes): WhatsNewThemesScene().padding(14)
        }
    }

    /// 160 degrees, as in the prototype, in a box about two times as wide as high.
    private var backdrop: LinearGradient {
        let palette = theme.palette
        let ends =
            theme.isDark
            ? (
                palette.violet.mix(with: .black, by: 0.54),
                palette.accent.mix(with: .black, by: 0.68)
            )
            : (
                palette.editorBackground.mix(with: palette.info, by: 0.2),
                palette.editorBackground.mix(with: palette.accent, by: 0.14)
            )
        return LinearGradient(
            stops: [
                .init(color: ends.0, location: 0),
                .init(color: palette.editorBackground, location: 0.55),
                .init(color: ends.1, location: 1),
            ], startPoint: .init(x: 0.365, y: -0.28), endPoint: .init(x: 0.635, y: 1.28))
    }

    private var border: AnyShapeStyle {
        let palette = theme.palette
        guard contrast != .increased else { return AnyShapeStyle(palette.borderStrong) }
        return AnyShapeStyle(
            LinearGradient(
                stops: [
                    .init(color: palette.accent, location: 0),
                    .init(color: palette.violet, location: 0.55),
                    .init(color: palette.info, location: 1),
                ], startPoint: .leading, endPoint: .trailing))
    }
}

/// Pictures that change places with a soft fade.
private struct WhatsNewStills: View {
    @Environment(\.rafuTheme) private var theme
    let names: [String]
    let version: String
    let assets: WhatsNewAssets
    let step: Int
    @State private var images: [NSImage] = []

    var body: some View {
        ZStack {
            ForEach(images.indices, id: \.self) { place in
                Image(nsImage: images[place])
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.22), radius: 14, y: 8)
                    .opacity(place == step ? 1 : 0)
            }
        }
        .rafuAnimateOnce(.easeInOut(duration: 0.6), value: step)
        .onChange(of: theme.isDark, initial: true) { _, isDark in
            images = names.compactMap {
                NSImage(
                    contentsOf: assets.stillURL(
                        $0, version: version, grade: isDark ? .indigo : .khadi))
            }
        }
    }
}
