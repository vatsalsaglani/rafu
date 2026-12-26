import SwiftUI

/// The control that sets the effort in the model picker, from the effort and
/// Fun mode options of the Customize page.
nonisolated enum EffortControlStyle: CaseIterable, Sendable {
    case slider, rail, ladder
    case gearLever, dial, stitches

    init(_ values: AppearanceValues) {
        self =
            if values.funMode {
                switch values.effortFunControl {
                case .gearLever: .gearLever
                case .dial: .dial
                case .stitches: .stitches
                }
            } else {
                switch values.effortControl {
                case .slider: .slider
                case .rail: .rail
                case .ladder: .ladder
                }
            }
    }

    /// Vertical, thus beside the model list. The picker is lower with it.
    var isBesideList: Bool { self == .rail || self == .ladder }

    var isFun: Bool {
        switch self {
        case .slider, .rail, .ladder: false
        case .gearLever, .dial, .stitches: true
        }
    }
}

extension EnvironmentValues {
    /// The default is the picker with no option chosen.
    @Entry var effortControlStyle = EffortControlStyle.slider
}

extension View {
    /// Gives the model pickers of this window the options in effect. Apply
    /// once, at the root of a window that can show a model picker.
    func effortControlScope() -> some View { modifier(EffortControlScope()) }
}

private struct EffortControlScope: ViewModifier {
    private let settings = AppearanceSettings.shared

    func body(content: Content) -> some View {
        content.environment(\.effortControlStyle, EffortControlStyle(settings.effective))
    }
}

extension RafuMotion {
    /// The gear lever goes along the slots to a gate that the user clicked.
    static let leverTravel: Animation = .timingCurve(0.23, 1, 0.32, 1, duration: 0.24)
}
