import SwiftUI

extension EnvironmentValues {
    /// The look and feel in effect. `rafuTypeScope()` sets it at each window
    /// root, and the live preview on the Customize page sets its own. A view
    /// that can be in the preview reads this and not `AppearanceSettings`.
    @Entry var rafuAppearance = AppearanceValues()
}
