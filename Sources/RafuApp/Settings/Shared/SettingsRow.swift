import SwiftUI

/// What VoiceOver says for a row, besides its name and value.
nonisolated enum SettingsRowSpeech {
    static func hint(marks: [SettingsMark], text: String?, reason: String?) -> String {
        (marks.map(\.text) + [text, reason].compactMap { $0 })
            .filter { !$0.isEmpty }
            .map { $0.hasSuffix(".") ? $0 : $0 + "." }
            .joined(separator: " ")
    }
}

/// One row of a page. The name, the marks and the details come from the list
/// of rows (`SettingsRegistry`), so the page and the search agree.
///
///     SettingsRow(.companionPosition, text: "A small pill.") { CustomizeSegments(…) }
///
/// - `text`: one sentence, only when it adds a fact that the name does not
///   give. It can change with the value.
/// - `reason`: why the row is disabled. It disables the control. The section
///   shows it below the row, one time for rows with the same reason that
///   follow each other.
/// - `actions`: icon buttons for rare actions, after the control.
/// - `below`: content with the full width, for example a list.
///
/// Use `SettingsSwitchRow` for a switch and `SettingsChoiceRow` for a few words
/// to choose from: they also drive the preview of the picture.
struct SettingsRow<Control: View, Actions: View, Below: View>: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(31) private var minimumHeight
    @State private var showsDetails = false
    private let id: SettingsRowID
    private let title: String
    private let text: String?
    private let reason: String?
    private let marks: [SettingsMark]
    /// The control speaks the name and the text of the row itself.
    private let isSpokenByControl: Bool
    private let control: Control
    private let actions: Actions
    private let below: Below

    init(
        _ id: SettingsRowID, title: String? = nil, text: String? = nil, reason: String? = nil,
        leavesNow: Bool = true, moreMarks: [SettingsMark] = [], isSpokenByControl: Bool = false,
        @ViewBuilder control: () -> Control, @ViewBuilder actions: () -> Actions,
        @ViewBuilder below: () -> Below
    ) {
        self.id = id
        self.title = title ?? id.title
        self.text = text
        self.reason = reason
        marks = id.info.marks(leavesNow: leavesNow) + moreMarks
        self.isSpokenByControl = isSpokenByControl
        self.control = control()
        self.actions = actions()
        self.below = below()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsRowLayout {
                name
                HStack(spacing: 5) {
                    control.disabled(reason != nil)
                    actions.disabled(reason != nil)
                    if SettingsRowDetails.isThere(id.info) {
                        SettingsDetailsButton(title: title, isOpen: $showsDetails)
                    }
                }
            }
            if Below.self != EmptyView.self { below.disabled(reason != nil) }
            if showsDetails { SettingsRowDetails(info: id.info) }
        }
        .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 8))
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .settingsAnchor(id)
        .containerValue(\.settingsReason, reason)
        .accessibilityElement(children: .contain)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A mark that has no room goes below the name.
            MeetingFlowLayout(spacing: 6, lineSpacing: 2) {
                Text(title)
                    .font(.rafu(13))
                    .foregroundStyle(
                        reason == nil ? theme.palette.textPrimary : theme.palette.textMuted)
                ForEach(marks) { SettingsMarkView(mark: $0) }
            }
            if let text, !text.isEmpty {
                Text(text)
                    .font(.rafu(11.5))
                    .foregroundStyle(
                        reason == nil ? theme.palette.textSecondary : theme.palette.textMuted
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(reason ?? "")
        .accessibilityHidden(isSpokenByControl)
    }
}

extension SettingsRow where Actions == EmptyView, Below == EmptyView {
    init(
        _ id: SettingsRowID, title: String? = nil, text: String? = nil, reason: String? = nil,
        leavesNow: Bool = true, moreMarks: [SettingsMark] = [], isSpokenByControl: Bool = false,
        @ViewBuilder control: () -> Control
    ) {
        self.init(
            id, title: title, text: text, reason: reason, leavesNow: leavesNow,
            moreMarks: moreMarks, isSpokenByControl: isSpokenByControl, control: control,
            actions: { EmptyView() }, below: { EmptyView() })
    }
}

extension SettingsRow where Below == EmptyView {
    init(
        _ id: SettingsRowID, title: String? = nil, text: String? = nil, reason: String? = nil,
        leavesNow: Bool = true, moreMarks: [SettingsMark] = [], isSpokenByControl: Bool = false,
        @ViewBuilder control: () -> Control, @ViewBuilder actions: () -> Actions
    ) {
        self.init(
            id, title: title, text: text, reason: reason, leavesNow: leavesNow,
            moreMarks: moreMarks, isSpokenByControl: isSpokenByControl, control: control,
            actions: actions, below: { EmptyView() })
    }
}

/// A row with a switch. The pointer on the switch shows the other value in the
/// picture of the page; the stored value does not change.
struct SettingsSwitchRow<Actions: View>: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    private let id: SettingsRowID
    @Binding private var isOn: Bool
    private let text: String?
    private let reason: String?
    private let actions: Actions

    init(
        _ id: SettingsRowID, isOn: Binding<Bool>, text: String? = nil, reason: String? = nil,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.id = id
        _isOn = isOn
        self.text = text
        self.reason = reason
        self.actions = actions()
    }

    var body: some View {
        SettingsRow(
            id, text: text, reason: reason, leavesNow: isOn, isSpokenByControl: true,
            control: {
                Toggle(
                    id.title,
                    isOn: Binding(
                        get: { isOn },
                        set: {
                            isOn = $0
                            preview?.changed(id)
                        })
                )
                .toggleStyle(CustomizeSwitchStyle())
                .accessibilityHint(
                    SettingsRowSpeech.hint(
                        marks: id.info.marks(leavesNow: isOn), text: text, reason: reason)
                )
                .settingsPreviewed(reason == nil ? id : nil, value: .flag(!isOn))
            }, actions: { actions })
    }
}

/// A row with a few words to choose from. The pointer on a word shows its
/// result in the picture of the page; the stored value does not change.
struct SettingsChoiceRow<Actions: View>: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    private let id: SettingsRowID
    private let choices: [CustomizeSegment]
    private let selection: String
    private let text: String?
    private let reason: String?
    private let leavesNow: Bool
    private let select: (String) -> Void
    private let actions: Actions

    init(
        _ id: SettingsRowID, choices: [CustomizeSegment], selection: String, text: String? = nil,
        reason: String? = nil, leavesNow: Bool = true, select: @escaping (String) -> Void,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.id = id
        self.choices = choices
        self.selection = selection
        self.text = text
        self.reason = reason
        self.leavesNow = leavesNow
        self.select = select
        self.actions = actions()
    }

    var body: some View {
        SettingsRow(
            id, text: text, reason: reason, leavesNow: leavesNow, isSpokenByControl: true,
            control: {
                CustomizeSegments(
                    title: id.title, segments: choices, selection: selection,
                    hover: { choice, isInside in
                        guard reason == nil, choice != selection else { return }
                        preview?.hover(id, value: .choice(choice), isInside: isInside)
                    },
                    select: {
                        select($0)
                        preview?.changed(id)
                    }
                )
                .accessibilityHint(
                    SettingsRowSpeech.hint(
                        marks: id.info.marks(leavesNow: leavesNow), text: text, reason: reason)
                )
                .onHover { if !$0 { preview?.leave(id) } }
            }, actions: { actions })
    }
}

/// Text that the user cannot change, at the right of a row.
struct SettingsValueText: View {
    @Environment(\.rafuTheme) private var theme
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.rafu(13))
            .foregroundStyle(theme.palette.textSecondary)
            .multilineTextAlignment(.trailing)
            .textSelection(.enabled)
    }
}

/// Why a control is off, with a lock. The control or the name speaks it.
struct SettingsReasonLine: View {
    @Environment(\.rafuTheme) private var theme
    let reason: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "lock")
                .foregroundStyle(theme.palette.textMuted)
                .accessibilityHidden(true)
            Text(reason)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 0, leading: 10, bottom: 6, trailing: 8))
        .accessibilityHidden(true)
    }

    /// The reason to show below each row. A row that follows one with the same
    /// reason shows none.
    nonisolated static func shown(_ reasons: [String?]) -> [String?] {
        reasons.indices.map { index in
            index > 0 && reasons[index] == reasons[index - 1] ? nil : reasons[index]
        }
    }
}

private struct SettingsDetailsButton: View {
    let title: String
    @Binding var isOpen: Bool

    var body: some View {
        RafuIconButton(
            "Details of \(title)", icon: "info.circle",
            tooltip: isOpen ? "Hide the details" : "Details", isActive: isOpen, size: 24,
            iconSize: 13
        ) { isOpen.toggle() }
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// Limits, what leaves this Mac, the cost and the standard value.
struct SettingsRowDetails: View {
    @Environment(\.rafuTheme) private var theme
    let info: SettingsRowInfo

    static func isThere(_ info: SettingsRowInfo) -> Bool {
        info.details != nil || info.leavesThisMac != nil || info.cost != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let details = info.details { Text(details) }
            if let leaves = info.leavesThisMac { line("Leaves this Mac", leaves) }
            if let cost = info.cost { line("Cost", cost.text) }
            if let standard = info.standard { line("Standard", standard) }
            if let applies = info.applies { line("Applies", applies) }
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ text: String) -> Text {
        Text("\(Text(name + ":").fontWeight(.semibold)) \(text)")
    }
}

/// The name at the left and the controls at the right. When the name would
/// get less than its minimum, the controls go below it.
private struct SettingsRowLayout: Layout {
    private static let gap: CGFloat = 10
    private static let minimumName: CGFloat = 170

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 0)).width
        let sizes = sizes(width: width, subviews: subviews)
        let height =
            sizes.isOneLine
            ? max(sizes.name.height, sizes.control.height)
            : sizes.name.height + 5 + sizes.control.height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let sizes = sizes(width: bounds.width, subviews: subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: sizes.isOneLine ? bounds.midY : bounds.minY),
            anchor: sizes.isOneLine ? .leading : .topLeading, proposal: ProposedViewSize(sizes.name)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.maxX, y: sizes.isOneLine ? bounds.midY : bounds.maxY),
            anchor: sizes.isOneLine ? .trailing : .bottomTrailing,
            proposal: ProposedViewSize(sizes.control))
    }

    private func sizes(width: CGFloat, subviews: Subviews) -> (
        name: CGSize, control: CGSize, isOneLine: Bool
    ) {
        let ideal = subviews[1].sizeThatFits(.unspecified)
        let rest = width - ideal.width - (ideal.width > 0 ? Self.gap : 0)
        let isOneLine = rest >= Self.minimumName
        let nameWidth = isOneLine ? rest : width
        var name = subviews[0].sizeThatFits(.init(width: nameWidth, height: nil))
        name.width = nameWidth
        let control =
            ideal.width <= width
            ? ideal : subviews[1].sizeThatFits(.init(width: width, height: nil))
        return (name, control, isOneLine)
    }
}

extension ContainerValues {
    /// Why a row is disabled, for the section around it.
    @Entry var settingsReason: String?
}
