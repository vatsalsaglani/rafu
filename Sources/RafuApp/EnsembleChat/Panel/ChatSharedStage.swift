import RafuCore
import SwiftUI

/// How the panel shows two pictures of the same size.
nonisolated enum ChatSharedCompareForm: CaseIterable, Sendable {
    case slider
    case both

    var symbol: String {
        switch self {
        case .slider: "slider.horizontal.below.rectangle"
        case .both: "rectangle.grid.1x2"
        }
    }

    var title: String {
        switch self {
        case .slider: "Slider"
        case .both: "Two Pictures"
        }
    }
}

/// The place of the pictures on the stage. Pure.
nonisolated struct ChatSharedStagePlan: Equatable, Sendable {
    /// More points than this on the long side do not make the zoom better.
    static let side = 1_200.0
    static let gap = 12.0

    /// One picture in the drawing area.
    let picture: CGSize
    /// The top left corner of each picture.
    let origins: [CGPoint]
    let size: CGSize
    let fit: ChatFrameSurfaceState.FitRule
    /// Points of the drawing area for one pixel.
    let unit: Double

    /// - Parameter form: Nil for one picture.
    init(pixels: CGSize, form: ChatSharedCompareForm?) {
        let width = max(Double(pixels.width), 1)
        let height = max(Double(pixels.height), 1)
        let isTall = form == nil && width / height < ChatSharedFileLayout.tallAspect
        unit = min(1, Self.side / (isTall ? width : max(width, height)))
        picture = CGSize(width: width * unit, height: height * unit)
        // A small picture is not larger than its pixels.
        fit = isTall ? .width(maximum: 1) : .picture(maximum: 1)
        switch form {
        case nil:
            origins = [.zero]
            size = picture
        case .slider:
            origins = [.zero, .zero]
            size = picture
        case .both where width / height >= 1.3:
            origins = [.zero, CGPoint(x: 0, y: picture.height + Self.gap)]
            size = CGSize(width: picture.width, height: picture.height * 2 + Self.gap)
        case .both:
            origins = [.zero, CGPoint(x: picture.width + Self.gap, y: 0)]
            size = CGSize(width: picture.width * 2 + Self.gap, height: picture.height)
        }
    }
}

/// One picture, or two pictures to compare, with zoom and drag.
struct ChatSharedStage: View {
    struct Item: Identifiable {
        let id: Int
        let name: String
        let image: CGImage
    }

    let items: [Item]
    let plan: ChatSharedStagePlan
    let form: ChatSharedCompareForm?
    let state: ChatFrameSurfaceState
    /// The place of the line, from 0 to 1.
    @Binding var split: Double
    let takeKeys: () -> Void

    @State private var magnifyStart: CanvasViewport?
    @State private var dragStart: CanvasViewport?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                picture(item)
                    .mask(alignment: .topLeading) { mask(item) }
            }
            if form == .slider, items.count == 2 { line }
        }
        .canvasCardFill(alignment: .topLeading)
        .clipped()
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            state.resized(to: $0)
        }
        .background(
            CanvasScrollBridge(
                isEnabled: true, pan: { dx, dy in state.pan(dx: -dx, dy: -dy) },
                zoom: { factor, point in
                    let start = state.viewport
                    state.zoom(toScale: start.scale * factor, from: start, anchor: point)
                }, hidden: {})
        )
        .gesture(
            MagnifyGesture().onChanged { value in
                let start = magnifyStart ?? state.viewport
                magnifyStart = start
                state.zoom(
                    toScale: start.scale * value.magnification, from: start,
                    anchor: value.startLocation)
            }.onEnded { _ in magnifyStart = nil }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                if value.translation == .zero { takeKeys() }
                guard
                    dragStart != nil || abs(value.translation.width) > 2
                        || abs(value.translation.height) > 2
                else { return }
                let start = dragStart ?? state.viewport
                dragStart = start
                state.pan(
                    from: start, dx: value.translation.width, dy: value.translation.height)
            }.onEnded { _ in dragStart = nil },
            isEnabled: !isOnLine
        )
        .onChange(of: plan, initial: true) { _, plan in
            state.open(picture: plan.size, fitting: plan.fit)
        }
    }

    @GestureState private var isOnLine = false

    private func rect(_ index: Int) -> CGRect {
        let origin = state.project(
            plan.origins.indices.contains(index) ? plan.origins[index] : .zero)
        let scale = state.viewport.scale
        return CGRect(
            x: origin.x, y: origin.y, width: plan.picture.width * scale,
            height: plan.picture.height * scale)
    }

    private func picture(_ item: Item) -> some View {
        let rect = rect(item.id)
        return Image(decorative: item.image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topLeading) {
                if form == .both { ChatSharedNameMark(name: item.name).offset(corner(rect)) }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Picture: \(item.name)")
            .accessibilityAddTraits(.isImage)
    }

    private func corner(_ rect: CGRect) -> CGSize {
        CGSize(width: max(rect.minX, 0) + 6, height: max(rect.minY, 0) + 6)
    }

    /// The first picture is at the left of the line, over the second one.
    @ViewBuilder private func mask(_ item: Item) -> some View {
        let rect = rect(0)
        switch (form, item.id) {
        case (.slider, 0): Rectangle().padding(.leading, max(0, rect.minX + rect.width * split))
        case (.slider, _):
            Rectangle().frame(width: max(0, rect.minX + rect.width * split))
        default: Rectangle()
        }
    }

    // MARK: The line

    private var line: some View {
        let rect = rect(0)
        let x = rect.minX + rect.width * split
        let top = max(rect.minY, 0)
        let bottom = min(rect.maxY, state.visibleSize.height)
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ChatSharedNameMark(name: items[1].name)
                Spacer(minLength: 0)
                ChatSharedNameMark(name: items[0].name)
            }
            .padding(6)
            .frame(width: max(0, min(rect.maxX, state.visibleSize.width) - max(rect.minX, 0)))
            .offset(x: max(rect.minX, 0), y: top)
            .allowsHitTesting(false)
            ChatSharedLine()
                .frame(width: 28, height: max(0, bottom - top))
                .contentShape(.rect)
                .pointerStyle(.columnResize)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                        .updating($isOnLine) { _, isOn, _ in isOn = true }
                        .onChanged { value in
                            takeKeys()
                            split = min(1, max(0, (value.location.x - rect.minX) / rect.width))
                        }
                )
                .offset(x: x - 14, y: top)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Line between the two pictures")
                .accessibilityValue("\(Int((split * 100).rounded())) percent")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: split = min(1, split + 0.05)
                    case .decrement: split = max(0, split - 0.05)
                    @unknown default: break
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
    }

    private static let space = "ChatSharedStage"
}

/// White in each theme: it is over a picture.
private struct ChatSharedLine: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 2)
                .shadow(color: ChatSharedColors.mark, radius: 0.5)
            Circle().fill(.white).frame(width: 24, height: 24)
                .shadow(color: .black.opacity(0.4), radius: 2.5, y: 1)
                .overlay {
                    Image(systemName: "chevron.left.chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ChatSharedColors.ink)
                }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct ChatSharedNameMark: View {
    let name: String

    var body: some View {
        Text(verbatim: name)
            .font(.rafu(10.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(ChatSharedColors.mark, in: .capsule)
    }
}
