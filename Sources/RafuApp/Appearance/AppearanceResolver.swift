import AppKit

/// The macOS accessibility settings that can change an option.
nonisolated struct AppearanceSystemSettings: Equatable, Sendable {
    var reduceMotion = false
    var reduceTransparency = false
    var increaseContrast = false

    @MainActor static var current: AppearanceSystemSettings {
        let workspace = NSWorkspace.shared
        return AppearanceSystemSettings(
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
    }
}

/// Why the value in effect is not the plain choice of the user.
nonisolated struct AppearanceNote: Equatable, Sendable {
    let text: String
    /// A macOS setting decides, not another option of the page.
    let isFromMacOS: Bool
}

/// The value in effect: the choice of the user, limited to the built options,
/// then changed by the macOS settings and by the rules between options. Pure.
nonisolated enum AppearanceResolver {
    static func resolve(
        _ chosen: AppearanceValues, built: Set<AppearanceOption>, system: AppearanceSystemSettings
    ) -> AppearanceValues {
        var values = AppearanceValues()
        for option in built {
            let field = option.field
            _ = field.write(&values, field.read(chosen))
        }
        // An option that is not built has its default here, and each rule
        // below leaves a default as it is, except the motion.
        if built.contains(.motion) {
            values.motion = values.motion.limited(reduceMotion: system.reduceMotion)
        }
        if system.reduceTransparency || system.increaseContrast {
            values.boardUnfocusedTerminals = .flat
        }
        if system.increaseContrast {
            values.boardFocus = .plain
            values.funMode = false
        }
        // The mascot is a part of the message field. The choice stays stored.
        if !values.boardMessageField { values.boardMascot = false }
        return values
    }

    /// The text under a row, or `nil` when the choice applies as it is.
    static func note(
        for option: AppearanceOption, chosen: AppearanceValues, effective: AppearanceValues,
        system: AppearanceSystemSettings
    ) -> AppearanceNote? {
        func macOS(_ text: String) -> AppearanceNote {
            AppearanceNote(text: text, isFromMacOS: true)
        }
        func rafu(_ text: String) -> AppearanceNote {
            AppearanceNote(text: text, isFromMacOS: false)
        }
        switch option {
        case .motion where system.reduceMotion:
            return macOS(
                "Reduce Motion is on in System Settings"
                    + (chosen.motion != effective.motion
                        ? ", so Rafu uses Calm." : ". Full is not available."))
        case .boardUnfocusedTerminals
        where chosen.boardUnfocusedTerminals != effective.boardUnfocusedTerminals:
            let name = system.reduceTransparency ? "Reduce Transparency" : "Increase Contrast"
            return macOS("\(name) is on in System Settings, so the cards are flat and solid.")
        case .boardFocus where chosen.boardFocus != effective.boardFocus:
            return macOS("Increase Contrast is on: a solid ring. No glow, and no card goes dim.")
        case .boardCards where system.increaseContrast && chosen.boardCards == .stateEdge:
            return macOS("Increase Contrast is on: the edge line stays, the header tint goes.")
        case .funMode where chosen.funMode != effective.funMode:
            return macOS(
                "Increase Contrast is on, so the effort control stays the "
                    + chosen.effortControl.title.lowercased() + ".")
        case .boardMascot where !effective.boardMessageField:
            return rafu("Needs the message field. Your choice comes back with the field.")
        case .boardReplies where !effective.boardMessageField:
            return rafu("Shows with the message field.")
        case .effortControl where effective.funMode:
            return rafu("Fun mode is on, so its control shows.")
        case .effortFunControl where !effective.funMode:
            return rafu("Used when Fun mode is on.")
        default:
            return nil
        }
    }

    /// Whether a change of the option has an effect now.
    static func isAvailable(_ option: AppearanceOption, effective: AppearanceValues) -> Bool {
        switch option {
        case .boardMascot, .boardReplies: effective.boardMessageField
        case .effortControl: !effective.funMode
        case .effortFunControl: effective.funMode
        default: true
        }
    }
}
