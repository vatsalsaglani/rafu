import SwiftUI

/// The one picker for the model and the effort of an agent: the chat, the start
/// form and the Agents pane show it in a popover. It draws values and reports a
/// choice. The rules are in `ModelPickerValues`.
///
/// Up and Down move the highlight, Left and Right set the effort of the
/// highlighted row, Return applies, Escape closes. Keys never animate.
struct RafuModelPickerPopover: View {
    struct Action: Identifiable {
        let title: String
        var isEnabled = true
        /// It closes the popover also after a click.
        var closes = false
        /// It keeps the popover open also after Return.
        var staysOpen = false
        let perform: () -> Void

        var id: String { title }
    }

    struct Waiting {
        /// "Changes to Sonnet · High"
        let title: String
        let cancel: () -> Void
    }

    struct Content {
        /// What a choice does.
        var headline: String
        var tint: Color
        var values: ModelPickerValues
        var waiting: Waiting?
        /// Buttons in the footer, such as "Default model".
        var actions: [Action] = []
    }

    let content: Content
    let choose: (ModelPickerChoice) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Nil: the start row.
    @State private var highlight: Stop?
    /// The effort that the keys set and Return applies.
    @State private var draft: String?
    /// The last change came from the pointer, so it can move.
    @State private var isPointerChange = false
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isListFocused: Bool

    static let width: CGFloat = 380
    /// A list with a search field keeps its height while the user types.
    static let listHeight: CGFloat = 320

    /// The places that Up and Down go to, from top to bottom.
    private enum Stop: Hashable {
        case cancel
        case row(ModelPickerRow.ID)
        case action(Action.ID)
    }

    private var values: ModelPickerValues { content.values }

    var body: some View {
        let rows = ModelPickerCatalog.matches(values.rows, query: query)
        let stops = stops(rows)
        let current = current(in: stops)
        VStack(alignment: .leading, spacing: 0) {
            header
                // It takes the keys when there is no search field. It has no
                // button in it: a button reads the focus of its container as its own.
                .focusable(!values.hasSearch)
                .focused($isListFocused)
                // The highlight shows where the keys are.
                .focusEffectDisabled()
            if let waiting = content.waiting {
                waitingRow(waiting, isHighlighted: current == .cancel)
            }
            if values.hasSearch {
                RafuPopupSearchField(prompt: "Find a model", text: $query, focus: $isSearchFocused)
                    // Not `onSubmit`: it kept the values of an earlier body, so
                    // Return applied the row that had the highlight before.
                    .onKeyPress(.return) {
                        apply(current, rows)
                        return .handled
                    }
                    .padding(.horizontal, RafuMetrics.space2)
                    .padding(.bottom, 6)
            }
            if rows.isEmpty {
                Text("No matching model")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.listHeight)
            } else if values.hasSearch {
                ScrollViewReader { proxy in
                    ScrollView { list(rows, current: current) }
                        .frame(height: Self.listHeight)
                        .onAppear {
                            if case .row(let id) = current { proxy.scrollTo(id, anchor: .center) }
                        }
                        .onChange(of: current) { _, stop in
                            // Immediate, also for a click: the row is on the screen then.
                            if case .row(let id) = stop { proxy.scrollTo(id) }
                        }
                }
            } else {
                list(rows, current: current)
            }
            ViewThatFits(in: .horizontal) {
                footer(hints: hints(rows), current: current)
                footer(hints: [], current: current)
            }
        }
        .frame(width: Self.width, alignment: .topLeading)
        .background(theme.palette.cardBackground)
        // The arrow takes the same surface as the content.
        .presentationBackground(theme.palette.cardBackground)
        .onAppear {
            if values.hasSearch { isSearchFocused = true } else { isListFocused = true }
        }
        .onChange(of: query) {
            isPointerChange = false
            highlight = nil
        }
        .onKeyPress(.downArrow) { move(1, stops, rows) }
        .onKeyPress(.upArrow) { move(-1, stops, rows) }
        .onKeyPress(.leftArrow) { step(-1, current, rows) }
        .onKeyPress(.rightArrow) { step(1, current, rows) }
        .onKeyPress(.return) {
            // The search field has its own, and a focused button is not the highlight.
            guard isListFocused else { return .ignored }
            apply(current, rows)
            return .handled
        }
        .onExitCommand { dismiss() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Model and effort")
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: RafuMetrics.space2) {
            Circle().fill(content.tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(content.headline)
                .font(.system(size: 12))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, RafuMetrics.space4)
        .padding(.top, RafuMetrics.space3)
        .padding(.bottom, RafuMetrics.space2)
    }

    private func waitingRow(_ waiting: Waiting, isHighlighted: Bool) -> some View {
        HStack(spacing: RafuMetrics.space2) {
            Image(systemName: "clock")
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(waiting.title)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.palette.textPrimary)
                Text("Runs when the turn ends")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            Spacer(minLength: RafuMetrics.space2)
            Button("Cancel") { cancel(waiting) }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .modifier(ModelPickerHighlight(isOn: isHighlighted))
                .accessibilityLabel("Cancel the change")
        }
        .padding(.horizontal, RafuMetrics.space4)
        .padding(.vertical, RafuMetrics.space2)
        .overlay(alignment: .top) { RafuPopupDivider() }
        .overlay(alignment: .bottom) { RafuPopupDivider() }
        .padding(.bottom, RafuMetrics.space2)
    }

    private func list(_ rows: [ModelPickerRow], current: Stop?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(rows) { row in
                let isHighlighted = current == .row(row.id)
                let draft = isHighlighted ? draft : nil
                ModelPickerRowView(
                    row: row, isCurrent: row.contains(values.currentModel),
                    isHighlighted: isHighlighted,
                    isEnabled: !values.disabledRows.contains(row.id),
                    steps: values.hasGauge(row) ? values.efforts(of: row) : [],
                    step: values.effort(of: row, draft: draft),
                    // The program can have an effort that it does not take here.
                    otherEffort: values.isGrouped || draft != nil
                        ? nil
                        : values.knownEffort.flatMap { values.efforts.contains($0) ? nil : $0 },
                    onlyEffort: values.isGrouped && row.efforts.count == 1
                        ? row.efforts.first : nil,
                    tint: content.tint, isPointerChange: isPointerChange,
                    choose: { pick(row, effort: draft) },
                    chooseStep: { pick(row, effort: $0) }
                )
                .id(row.id)
            }
        }
        .padding(.horizontal, RafuMetrics.space2)
        .padding(.bottom, RafuMetrics.space2)
        .animation(
            isPointerChange
                ? RafuMotion.resolve(RafuMotion.gaugeMove, reduceMotion: reduceMotion) : nil,
            value: current)
    }

    private func footer(hints: [(key: String, label: String)], current: Stop?) -> some View {
        RafuPopupFooter(hints: hints) {
            ForEach(content.actions) { action in
                Button(action.title) { run(action, isPointer: true) }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!action.isEnabled)
                    .modifier(ModelPickerHighlight(isOn: current == .action(action.id)))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private func hints(_ rows: [ModelPickerRow]) -> [(key: String, label: String)] {
        [("↑↓", "Model")] + (rows.contains(where: values.hasGauge) ? [("←→", "Effort")] : [])
            + [("↩", "Apply")]
    }

    // MARK: Keys

    private func stops(_ rows: [ModelPickerRow]) -> [Stop] {
        (content.waiting == nil ? [] : [.cancel]) + rows.map { .row($0.id) }
            + content.actions.filter(\.isEnabled).map { .action($0.id) }
    }

    private func current(in stops: [Stop]) -> Stop? {
        if let highlight, stops.contains(highlight) { return highlight }
        return values.startRow(query: query).map { .row($0.id) }
    }

    private func move(_ offset: Int, _ stops: [Stop], _ rows: [ModelPickerRow])
        -> KeyPress.Result
    {
        guard !stops.isEmpty else { return .handled }
        isPointerChange = false
        let index = current(in: stops).flatMap(stops.firstIndex(of:))
        let next = stops[index.map { min(max($0 + offset, 0), stops.count - 1) } ?? 0]
        highlight = next
        announce(next, rows)
        return .handled
    }

    private func step(_ offset: Int, _ current: Stop?, _ rows: [ModelPickerRow])
        -> KeyPress.Result
    {
        // With text in it, the search field needs these keys.
        guard query.isEmpty else { return .ignored }
        guard let row = row(current, rows) else { return .handled }
        isPointerChange = false
        draft = values.effort(of: row, draft: draft, movedBy: offset)
        announce(.row(row.id), rows)
        return .handled
    }

    private func apply(_ current: Stop?, _ rows: [ModelPickerRow]) {
        isPointerChange = false
        switch current {
        case .cancel:
            if let waiting = content.waiting { cancel(waiting) }
        case .action(let id):
            if let action = content.actions.first(where: { $0.id == id }) {
                run(action, isPointer: false)
            }
        case .row, nil:
            guard let row = row(current, rows),
                let choice = values.choice(of: row, effort: draft, isPointer: false)
            else { return }
            choose(choice)
            dismiss()
        }
    }

    private func row(_ stop: Stop?, _ rows: [ModelPickerRow]) -> ModelPickerRow? {
        guard case .row(let id) = stop else { return nil }
        return rows.first { $0.id == id }
    }

    /// The highlight is not the focus of VoiceOver, so say it.
    private func announce(_ stop: Stop, _ rows: [ModelPickerRow]) {
        let text =
            switch stop {
            case .cancel: "Cancel the change"
            case .action(let id): id
            case .row:
                row(stop, rows).map { row in
                    let effort = values.hasGauge(row) ? values.effort(of: row, draft: draft) : nil
                    return [row.name, effort.map(ModelPickerGauge.spokenName)]
                        .compactMap(\.self).joined(separator: ", ")
                } ?? ""
            }
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: Pointer

    /// Stays open when the model has an effort to set too.
    private func pick(_ row: ModelPickerRow, effort: String?) {
        guard let choice = values.choice(of: row, effort: effort, isPointer: true) else { return }
        isPointerChange = true
        highlight = .row(row.id)
        draft = nil
        choose(choice)
        if !values.hasGauge(row) { dismiss() }
    }

    private func run(_ action: Action, isPointer: Bool) {
        isPointerChange = isPointer
        draft = nil
        action.perform()
        if action.closes || (!isPointer && !action.staysOpen) { dismiss() }
    }

    private func cancel(_ waiting: Waiting) {
        waiting.cancel()
        dismiss()
    }
}

/// The ring of a button that the arrow keys reached.
private struct ModelPickerHighlight: ViewModifier {
    let isOn: Bool
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isOn ? theme.palette.focusRing : .clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One model. The highlighted row has the gauge.
private struct ModelPickerRowView: View {
    let row: ModelPickerRow
    let isCurrent: Bool
    let isHighlighted: Bool
    let isEnabled: Bool
    let steps: [String]
    let step: String?
    let otherEffort: String?
    let onlyEffort: String?
    let tint: Color
    let isPointerChange: Bool
    let choose: () -> Void
    let chooseStep: (String) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    /// The width of the check mark and the space after it.
    private static let textInset: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: choose) { label }
                .buttonStyle(
                    RafuPressButtonStyle(
                        cornerRadius: RafuMetrics.radiusDenseCard, pressedScale: 1)
                )
                .disabled(!isEnabled)
                .accessibilityLabel(row.name)
                .accessibilityValue(
                    [isCurrent ? "Current" : nil, caption].compactMap(\.self)
                        .joined(separator: ", ")
                )
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                .accessibilityActions {
                    // The gauge of a row that has no highlight is not on the screen.
                    ForEach(steps, id: \.self) { step in
                        Button(ModelPickerGauge.spokenName(step)) { chooseStep(step) }
                    }
                }
            if isHighlighted, !steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ModelPickerGauge(
                        steps: steps, chosen: step, tint: tint, isPointerChange: isPointerChange,
                        choose: chooseStep)
                    if let otherEffort {
                        Text("Effort now: \(ChatStartForm.effortName(otherEffort))")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.palette.textSecondary)
                    }
                }
                .padding(.leading, 10 + Self.textInset)
                .padding(.trailing, 10)
                .padding(.bottom, 7)
                .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                .strokeBorder(isHighlighted ? border : .clear)
                .allowsHitTesting(false)
        )
        .onHover { isHovering = $0 }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .opacity(isCurrent ? 1 : 0)
                .frame(width: Self.textInset - 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                if let caption {
                    Text(caption)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.palette.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: RafuPopupStyle.rowHeight)
        .contentShape(.rect)
    }

    private var caption: String? {
        row.note ?? onlyEffort.map { "\(ChatStartForm.effortName($0)) effort only" }
    }

    /// Immediate, as in each Rafu list: the pointer crosses many rows.
    private var fill: Color {
        if isHighlighted { return theme.palette.selection }
        return isHovering && isEnabled ? theme.palette.hover : .clear
    }

    private var border: Color {
        contrast == .increased ? theme.palette.borderStrong : theme.palette.borderSubtle
    }
}

/// The effort as a row of segments, full up to the chosen one. Each segment has
/// its word, so the colour is not the only sign.
struct ModelPickerGauge: View {
    let steps: [String]
    let chosen: String?
    let tint: Color
    let isPointerChange: Bool
    let choose: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(steps, id: \.self) { step in
                ModelPickerSegment(
                    title: Self.shortName(step), isChosen: step == chosen,
                    isFilled: ModelPickerValues.isFilled(step, chosen: chosen, in: steps),
                    tint: tint, isPointerChange: isPointerChange
                ) {
                    choose(step)
                }
                .help(Self.spokenName(step))
                .accessibilityLabel(Self.spokenName(step))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Effort")
        .accessibilityValue(chosen.map(Self.spokenName) ?? "Not set")
    }

    /// "Extra high effort"
    nonisolated static func spokenName(_ effort: String) -> String {
        ChatStartForm.effortName(effort) + " effort"
    }

    nonisolated static func shortName(_ effort: String) -> String {
        switch effort {
        case "medium": "Med"
        case "xhigh": "XHigh"
        default: effort.capitalized
        }
    }
}

private struct ModelPickerSegment: View {
    let title: String
    let isChosen: Bool
    let isFilled: Bool
    let tint: Color
    let isPointerChange: Bool
    let action: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private static let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: isChosen ? .semibold : .regular))
                .foregroundStyle(
                    isChosen || isHovering ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .background {
                    ZStack {
                        theme.palette.fieldBackground
                        theme.palette.hover.opacity(isHovering ? 1 : 0)
                        tint.opacity(contrast == .increased ? 0.45 : 0.32)
                            // Reduce Motion: only a fade.
                            .scaleEffect(x: isFilled || reduceMotion ? 1 : 0, anchor: .leading)
                            .opacity(isFilled ? 1 : 0)
                            .animation(fillMotion, value: isFilled)
                    }
                    .clipShape(Self.shape)
                }
                .overlay(Self.shape.strokeBorder(border, lineWidth: isChosen ? 1.5 : 1))
                .contentShape(.rect)
        }
        .buttonStyle(RafuPressButtonStyle(cornerRadius: 4))
        .onHover { isHovering = $0 }
        .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var fillMotion: Animation? {
        guard isPointerChange else { return nil }
        return RafuMotion.resolve(
            RafuMotion.gaugeFill, reduceMotion: reduceMotion, reduced: RafuMotion.reducedFade)
    }

    private var border: Color {
        if isChosen { return contrast == .increased ? theme.palette.textPrimary : tint }
        return contrast == .increased ? theme.palette.borderStrong : theme.palette.borderSubtle
    }
}

/// A plain button that gets a little smaller while the pointer holds it, with
/// the focus ring of Rafu.
struct RafuPressButtonStyle: ButtonStyle {
    let cornerRadius: CGFloat
    /// 1 for a row of a list: only its text would move.
    var pressedScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(
            configuration: configuration, cornerRadius: cornerRadius, pressedScale: pressedScale)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let pressedScale: CGFloat
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isFocused ? theme.palette.focusRing : .clear, lineWidth: 1.5)
                        .allowsHitTesting(false)
                )
                .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
                .animation(RafuMotion.pressRelease, value: configuration.isPressed)
                .opacity(isEnabled ? 1 : 0.5)
        }
    }
}

/// The button that opens the picker: the model and the effort in a capsule.
struct RafuModelPickerChip: View {
    let title: String
    let tint: Color
    let fill: Color
    let hoverFill: Color
    let lineOpacity: Double
    let lineWidth: CGFloat
    /// False when a key made the last change.
    var fadesChange = true
    let open: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private static let shape = Capsule(style: .circular)

    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Text(title).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovering ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Self.shape.fill(isHovering ? hoverFill : fill))
            .overlay(Self.shape.strokeBorder(tint.opacity(lineOpacity), lineWidth: lineWidth))
            .contentShape(Self.shape)
            .animation(
                fadesChange
                    ? RafuMotion.resolve(RafuMotion.stateCrossFade, reduceMotion: reduceMotion)
                    : nil, value: title)
        }
        .buttonStyle(RafuPressButtonStyle(cornerRadius: 12))
        .onHover { isHovering = $0 }
        .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
    }
}
