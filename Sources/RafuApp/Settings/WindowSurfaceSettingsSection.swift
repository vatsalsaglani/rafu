import SwiftUI

/// Settings ▸ Appearance ▸ Window: Window background (Solid or Frosted),
/// Frost strength, and whether the editor and terminals are frosted too.
/// The rules live in `WindowSurfacePreference` (pure, tested); every
/// workspace window reads the same three defaults.
struct WindowSurfaceSettingsSection: View {
    @AppStorage(WindowSurfacePreference.styleKey) private var style =
        WindowSurfacePreference.Style.solid.rawValue
    @AppStorage(WindowSurfacePreference.frostLevelKey) private var frostLevel =
        WindowSurfacePreference.FrostLevel.balanced.rawValue
    @AppStorage(WindowSurfacePreference.frostContentKey) private var frostsContent = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Section {
            LabeledContent("Window background") {
                CustomizeSegments(
                    title: "Window background",
                    segments: WindowSurfacePreference.Style.allCases.map {
                        CustomizeSegment(id: $0.rawValue, title: $0.title)
                    }, selection: isFrostedSelected ? "frosted" : "solid"
                ) { style = $0 }
            }
            .help("Frosted shows the desktop, blurred, through the window frame")
            LabeledContent("Frost") {
                CustomizeSegments(
                    title: "Frost",
                    segments: WindowSurfacePreference.FrostLevel.allCases.map {
                        CustomizeSegment(id: $0.rawValue, title: $0.title)
                    },
                    selection: (WindowSurfacePreference.FrostLevel(rawValue: frostLevel)
                        ?? .balanced).rawValue
                ) { frostLevel = $0 }
            }
            .disabled(!isFrostedSelected || forcedSolidReason != nil)
            .help("How much of the desktop shows through the frame")
            Toggle("Frost the editor and terminals", isOn: $frostsContent)
                .disabled(!isFrostedSelected || forcedSolidReason != nil)
                .help(
                    "Off keeps the editor, terminals and previews opaque while the tab shelf and Ensemble board stay frosted"
                )
        } header: {
            Text("Window")
        } footer: {
            if let forcedSolidReason {
                Text(forcedSolidReason.explanation)
            } else {
                Text(
                    "Frosted applies to the window frame and, more lightly, to the middle of the window. Popups and sheets stay opaque."
                )
            }
        }
    }

    private var isFrostedSelected: Bool {
        WindowSurfacePreference.Style(rawValue: style) == .frosted
    }

    private var forcedSolidReason: WindowSurfacePreference.ForcedSolidReason? {
        WindowSurfacePreference.forcedSolidReason(
            reduceTransparency: reduceTransparency,
            increaseContrast: colorSchemeContrast == .increased)
    }
}
