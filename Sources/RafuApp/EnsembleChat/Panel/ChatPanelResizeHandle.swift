import SwiftUI

/// The left edge of the panel. Drag it, or focus it and use the arrow keys;
/// a double-click gives the standard width.
struct ChatPanelResizeHandle: View {
    @Environment(\.rafuTheme) private var theme
    let selection: ChatPanelSelection
    /// The width on screen. A narrow window can show less than the chosen one.
    let shownWidth: Double
    @State private var startWidth: Double?
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Rectangle()
            .fill(
                isFocused
                    ? theme.palette.focusRing
                    : isHovering || startWidth != nil
                        ? theme.palette.borderStrong : theme.palette.borderSubtle
            )
            .frame(width: isFocused || isHovering || startWidth != nil ? 2 : 1)
            .frame(width: 7, alignment: .leading)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .onHover { isHovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = startWidth ?? shownWidth
                        startWidth = start
                        selection.width = ChatPanelWidth.dragged(
                            from: start, translation: value.translation.width)
                    }
                    .onEnded { _ in
                        startWidth = nil
                        save()
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { set(ChatPanelWidth.standard) }
            )
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(.leftArrow) {
                step(1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                step(-1)
                return .handled
            }
            .help("Drag to change the width. Double-click for the standard width.")
            .accessibilityElement()
            .accessibilityLabel("Side panel width")
            .accessibilityValue("\(Int(shownWidth)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
    }

    private func step(_ direction: Double) {
        set(shownWidth + direction * ChatPanelWidth.keyStep)
    }

    private func set(_ width: Double) {
        selection.width = ChatPanelWidth.clamped(width)
        save()
    }

    private func save() { ChatPanelWidth.store(selection.width, in: .standard) }
}
