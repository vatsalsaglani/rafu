import SwiftUI

/// A value that a row would have.
nonisolated enum SettingsPreviewValue: Hashable, Sendable {
    case flag(Bool)
    case choice(String)
    case number(Int)
}

/// What the picture of one page shows besides the stored values: the value
/// under the pointer, and the row that changed last. It never writes a
/// setting. A page owns one in private `@State` and puts it in the environment
/// with `.environment(preview)`.
@Observable
final class SettingsPreviewModel {
    struct Hover: Equatable {
        let row: SettingsRowID
        let value: SettingsPreviewValue
    }

    /// The choice under the pointer. The picture shows it with a "Preview" mark.
    private(set) var hovered: Hover?
    /// The row that the picture must show: under the pointer, or changed last.
    private(set) var shownRow: SettingsRowID?
    /// Goes up with each change, for one ring around the picture.
    private(set) var changeSerial = 0
    /// After a click the pointer is still on the control. A preview there would
    /// show the way back, thus it waits until the pointer leaves.
    @ObservationIgnored private var waitingRow: SettingsRowID?
    /// The row whose control has the pointer, also while it waits.
    @ObservationIgnored private var pointerRow: SettingsRowID?

    var isPreview: Bool { hovered != nil }

    func hover(_ row: SettingsRowID, value: SettingsPreviewValue, isInside: Bool) {
        let hover = Hover(row: row, value: value)
        if isInside {
            pointerRow = row
            guard waitingRow != row else { return }
            hovered = hover
            shownRow = row
        } else if hovered == hover {
            hovered = nil
        }
    }

    /// The pointer left the control of `row`.
    func leave(_ row: SettingsRowID) {
        if pointerRow == row { pointerRow = nil }
        if waitingRow == row { waitingRow = nil }
        if hovered?.row == row { hovered = nil }
    }

    /// The user changed `row`.
    func changed(_ row: SettingsRowID) {
        hovered = nil
        // A change with the keyboard has no pointer to wait for.
        waitingRow = pointerRow == row ? row : nil
        shownRow = row
        changeSerial += 1
    }

    /// The stored value, or the one under the pointer. A picture calls it for
    /// each setting that it shows and gives the result to the real policy.
    func flag(_ row: SettingsRowID, _ stored: Bool) -> Bool {
        if case .flag(let value) = value(of: row) { value } else { stored }
    }

    func choice<Value: RawRepresentable<String>>(_ row: SettingsRowID, _ stored: Value) -> Value {
        guard case .choice(let raw) = value(of: row) else { return stored }
        return Value(rawValue: raw) ?? stored
    }

    func number(_ row: SettingsRowID, _ stored: Int) -> Int {
        if case .number(let value) = value(of: row) { value } else { stored }
    }

    private func value(of row: SettingsRowID) -> SettingsPreviewValue? {
        hovered?.row == row ? hovered?.value : nil
    }
}

extension View {
    /// Shows `value` for `row` in the picture while the pointer is here.
    /// `nil`: a disabled row shows nothing.
    func settingsPreviewed(_ row: SettingsRowID?, value: SettingsPreviewValue) -> some View {
        modifier(SettingsPreviewed(row: row, value: value))
    }
}

private struct SettingsPreviewed: ViewModifier {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let row: SettingsRowID?
    let value: SettingsPreviewValue

    func body(content: Content) -> some View {
        content.onHover { isInside in
            guard let row else { return }
            if isInside {
                preview?.hover(row, value: value, isInside: true)
            } else {
                preview?.leave(row)
            }
        }
    }
}
