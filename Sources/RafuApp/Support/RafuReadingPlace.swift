import SwiftUI

/// The rows in view, in a box: no view draws again when it changes.
@MainActor
final class RafuRowsInView<ID: Hashable> {
    var ids: Set<ID> = []
}

extension View {
    /// Goes back to the same part of one long text after a change of the
    /// reading size. A list of rows keeps its first row in view instead.
    func rafuKeepsReadingPlace() -> some View { modifier(RafuReadingPlace()) }
}

private struct RafuReadingPlace: ViewModifier {
    private struct Geometry: Equatable {
        var top: CGFloat
        var height: CGFloat
    }

    private final class Place {
        var geometry = Geometry(top: 0, height: 0)
        /// The part of the text above the window, until the new height is known.
        var pending: CGFloat?
    }

    @Environment(\.rafuTextSizes) private var sizes
    @State private var position = ScrollPosition(idType: Never.self)
    @State private var place = Place()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Geometry.self) {
                Geometry(top: $0.visibleRect.minY, height: $0.contentSize.height)
            } action: { old, new in
                if let part = place.pending, old.height != new.height {
                    place.pending = nil
                    position.scrollTo(y: part * new.height)
                }
                place.geometry = new
            }
            .onChange(of: sizes.reading) {
                let geometry = place.geometry
                guard geometry.top > 0, geometry.height > 0 else { return }
                place.pending = geometry.top / geometry.height
            }
    }
}
