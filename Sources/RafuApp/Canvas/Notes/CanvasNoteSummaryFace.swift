import AppKit
import SwiftUI

/// The small card, on a board that is zoomed out. 25% to 50%: the title, two
/// lines of the first paragraph, and the tasks. Below 25%: the title alone.
///
/// The prototype draws a card that is 206 points wide on the screen. A card
/// that is smaller there has smaller text, never below 11 (title) and 9
/// (body) screen points.
struct CanvasNoteSummaryFace: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let excerpt: String?
    let progress: String?
    let scale: Double
    let cardWidth: Double
    let titleOnly: Bool
    /// The first picture of the note, a band over the text.
    var picture: NSImage?

    static func screenPoints(_ points: Double, floor: Double, cardWidth: Double, scale: Double)
        -> Double
    {
        min(points, max(floor, points * cardWidth * scale / 206))
    }

    private func size(_ points: Double, floor: Double) -> CGFloat {
        CanvasNoteZoom.fontSize(
            screenPoints: Self.screenPoints(
                points, floor: floor, cardWidth: cardWidth, scale: scale), scale: scale,
            floor: points)
    }

    var body: some View {
        let titleSize = size(titleOnly ? 12 : 14, floor: 11)
        let bodySize = size(11, floor: 9)
        VStack(spacing: 0) {
            if let picture, !titleOnly {
                Color.clear
                    .frame(height: size(58, floor: 24))
                    .overlay {
                        Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                    }
                    .clipped()
                    .accessibilityHidden(true)
            }
            words(titleSize, bodySize)
        }
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    private func words(_ titleSize: CGFloat, _ bodySize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: bodySize * 0.3) {
            Text(title)
                .font(.rafu(titleSize, weight: .semibold, design: .serif))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(titleOnly ? 3 : 2)
            if !titleOnly {
                if let excerpt {
                    Text(excerpt)
                        .font(.rafu(bodySize))
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineSpacing(bodySize * 0.2)
                        .lineLimit(2)
                }
                if let progress {
                    Text("\(progress) tasks")
                        .font(.rafu(bodySize * 0.95))
                        .foregroundStyle(theme.palette.textMuted)
                        .padding(.top, bodySize * 0.15)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(bodySize * 0.9)
        .accessibilityElement(children: .combine)
    }
}
