import RafuCore
import SwiftUI

/// The one picker for the model and the effort of an agent: the chat, the start
/// form and the Agents pane show it in a popover. It draws values and reports a
/// choice. The rules are in `ModelPickerValues`.
///
/// Up and Down move the highlight, Left and Right set the effort of the
/// highlighted row, Return applies, Escape closes. Keys never animate. One
/// slider below the list sets the effort of the highlighted row. For Codex, a row
/// below the slider sets the speed.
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
    /// False in the live preview: it must not take the keys.
    var takesFocus = true
    let choose: (ModelPickerChoice) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Nil: the start row.
    @State private var highlight: Stop?
    /// The effort that the keys set and Return applies.
    @State private var draft: String?
    /// The speed that the keys set and Return applies.
    @State private var draftSpeed: CodexSpeed?
    /// The last change came from the pointer, so it can move.
    @State private var isPointerChange = false
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isListFocused: Bool

    static let width: CGFloat = 248
    /// A list with a search field keeps its height while the user types.
    static let listHeight: CGFloat = 236

    /// The places that Up and Down go to, from top to bottom.
    private enum Stop: Hashable {
        case cancel
        case row(ModelPickerRow.ID)
        /// The speed of the current model.
        case speed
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
                .focusable(takesFocus && !values.hasSearch)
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
                    .font(.rafu(12))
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
            if values.rows.contains(where: values.hasGauge) {
                effortPanel(shownRow(current, rows))
            }
            if let row = shownRow(current, rows), !values.speeds(of: row).isEmpty {
                speedPanel(row, isHighlighted: current == .speed)
            }
            if !content.actions.isEmpty { footer(current: current) }
        }
        .frame(width: Self.width, alignment: .topLeading)
        .background(theme.palette.cardBackground)
        // The arrow takes the same surface as the content.
        .presentationBackground(theme.palette.cardBackground)
        .onAppear {
            guard takesFocus else { return }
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
        .accessibilityLabel(values.speeds == nil ? "Model and effort" : "Model, effort and speed")
        .previewPart(.modelPicker)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: RafuMetrics.space2) {
            Circle().fill(content.tint).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(content.headline)
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func waitingRow(_ waiting: Waiting, isHighlighted: Bool) -> some View {
        HStack(spacing: RafuMetrics.space2) {
            Image(systemName: "clock")
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(waiting.title)
                    .font(.rafu(13))
                    .foregroundStyle(theme.palette.textPrimary)
                Text("Runs when the turn ends")
                    .font(.rafu(11))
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
        VStack(alignment: .leading, spacing: 1) {
            ForEach(rows) { row in
                let isHighlighted = current == .row(row.id)
                let draft = isHighlighted ? draft : nil
                ModelPickerRowView(
                    row: row, isCurrent: row.contains(values.currentModel),
                    isHighlighted: isHighlighted,
                    isEnabled: !values.disabledRows.contains(row.id),
                    steps: values.hasGauge(row) ? values.efforts(of: row) : [],
                    choose: { pick(row, effort: draft) },
                    chooseStep: { pick(row, effort: $0) }
                )
                .id(row.id)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func effortPanel(_ row: ModelPickerRow?) -> some View {
        let isOn = row.map(values.hasGauge) ?? false
        ModelPickerEffortSlider(
            steps: isOn ? row.map(values.efforts(of:)) ?? [] : [],
            chosen: row.flatMap { values.effort(of: $0, draft: draft) },
            // The program can have an effort that it does not take here.
            unlisted: isOn && !values.isGrouped && draft == nil ? values.knownEffort : nil,
            tint: content.tint, isPointerChange: isPointerChange,
            preview: { step in
                guard let row else { return }
                isPointerChange = true
                highlight = .row(row.id)
                draft = step
            },
            choose: { step in
                guard let row else { return }
                pick(row, effort: step)
            }
        )
        .overlay(alignment: .top) { RafuPopupDivider() }
    }

    private func speedPanel(_ row: ModelPickerRow, isHighlighted: Bool) -> some View {
        ModelPickerSpeedRow(
            speeds: values.speeds(of: row), chosen: values.speed(of: row, draft: draftSpeed),
            detail: { values.speedDetail(of: row, $0) }, tint: content.tint
        ) {
            pick(row, effort: draft, speed: $0)
        }
        .modifier(ModelPickerHighlight(isOn: isHighlighted))
        .padding(.horizontal, 8)
        .padding(.bottom, 7)
    }

    private func footer(current: Stop?) -> some View {
        RafuPopupFooter {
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

    // MARK: Keys

    private func stops(_ rows: [ModelPickerRow]) -> [Stop] {
        (content.waiting == nil ? [] : [.cancel]) + rows.map { .row($0.id) }
            + (values.currentRow.map { values.speeds(of: $0).isEmpty } == false ? [.speed] : [])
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
        if current == .speed, let row = values.currentRow {
            isPointerChange = false
            let speeds = values.speeds(of: row)
            let index = speeds.firstIndex(of: values.speed(of: row, draft: draftSpeed)) ?? 0
            draftSpeed = speeds[min(max(index + offset, 0), speeds.count - 1)]
            announce(.speed, rows)
            return .handled
        }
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
        case .speed:
            guard let row = values.currentRow else { return }
            // Return alone changes the switch. With three steps, it applies the shown one.
            let shown = values.speed(of: row, draft: draftSpeed)
            let isSwitch = values.speeds(of: row).count == 2
            let new = draftSpeed ?? (isSwitch ? (shown == .normal ? .fast : .normal) : shown)
            guard
                let choice = values.choice(of: row, effort: draft, speed: new, isPointer: false)
            else { return }
            choose(choice)
            dismiss()
        case .row, nil:
            guard let row = row(current, rows),
                let choice = values.choice(
                    of: row, effort: draft, speed: draftSpeed, isPointer: false)
            else { return }
            choose(choice)
            dismiss()
        }
    }

    private func row(_ stop: Stop?, _ rows: [ModelPickerRow]) -> ModelPickerRow? {
        guard case .row(let id) = stop else { return nil }
        return rows.first { $0.id == id }
    }

    /// The row that the slider and the speed are for.
    private func shownRow(_ stop: Stop?, _ rows: [ModelPickerRow]) -> ModelPickerRow? {
        row(stop, rows) ?? values.currentRow
    }

    /// The highlight is not the focus of VoiceOver, so say it.
    private func announce(_ stop: Stop, _ rows: [ModelPickerRow]) {
        let text =
            switch stop {
            case .cancel: "Cancel the change"
            case .action(let id): id
            case .speed:
                values.currentRow.map {
                    "\(values.speed(of: $0, draft: draftSpeed).displayName) speed"
                } ?? ""
            case .row:
                row(stop, rows).map { row in
                    let effort = values.hasGauge(row) ? values.effort(of: row, draft: draft) : nil
                    return [row.name, effort.map(ModelPickerEffortSlider.spokenName)]
                        .compactMap(\.self).joined(separator: ", ")
                } ?? ""
            }
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: Pointer

    /// Stays open when the model has an effort to set too.
    private func pick(_ row: ModelPickerRow, effort: String?, speed: CodexSpeed? = nil) {
        guard
            let choice = values.choice(
                of: row, effort: effort, speed: speed ?? draftSpeed, isPointer: true)
        else { return }
        isPointerChange = true
        highlight = .row(row.id)
        draft = nil
        draftSpeed = nil
        choose(choice)
        if !values.hasGauge(row), values.speeds(of: row).isEmpty { dismiss() }
    }

    private func run(_ action: Action, isPointer: Bool) {
        isPointerChange = isPointer
        draft = nil
        draftSpeed = nil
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

/// One model, on one line.
private struct ModelPickerRowView: View {
    let row: ModelPickerRow
    let isCurrent: Bool
    let isHighlighted: Bool
    let isEnabled: Bool
    let steps: [String]
    let choose: () -> Void
    let chooseStep: (String) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        Button(action: choose) { label }
            .buttonStyle(
                RafuPressButtonStyle(
                    cornerRadius: RafuMetrics.radiusDenseCard, pressedScale: 1)
            )
            .disabled(!isEnabled)
            .accessibilityLabel(row.name)
            .accessibilityValue(
                [isCurrent ? "Current" : nil, row.note].compactMap(\.self)
                    .joined(separator: ", ")
            )
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityActions {
                // The slider shows only the highlighted row.
                ForEach(steps, id: \.self) { step in
                    Button(ModelPickerEffortSlider.spokenName(step)) { chooseStep(step) }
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
            .help(row.note ?? "")
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.name).font(.rafu(12.5)).lineLimit(1).truncationMode(.middle)
                .layoutPriority(1)
            // The full id of an alias is in the tooltip.
            if row.reportedID == nil, let note = row.note {
                Text(note)
                    .font(.rafu(10.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Image(systemName: "checkmark")
                .font(.rafu(10, weight: .semibold))
                .opacity(isCurrent ? 1 : 0)
                .accessibilityHidden(true)
        }
        .foregroundStyle(theme.palette.textPrimary)
        .padding(.horizontal, 8)
        .frame(height: 25)
        .contentShape(.rect)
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

/// The effort as a small slider with one stop for each step. The word of the
/// step is always there, so the place and the colour are not the only signs.
struct ModelPickerEffortSlider: View {
    /// Empty: the highlighted model has no effort to set.
    let steps: [String]
    let chosen: String?
    /// The effort now, when it is not one of the steps.
    let unlisted: String?
    let tint: Color
    let isPointerChange: Bool
    /// The pointer is on a step and did not let go yet.
    let preview: (String) -> Void
    let choose: (String) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isDragging = false
    @State private var isHovering = false

    private nonisolated static let thumb: CGFloat = 16
    private static let line: CGFloat = 22
    private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    /// `auto` is no amount, so it has a button and no stop on the line.
    private var stops: [String] { steps.filter { $0 != "auto" } }
    private var index: Int? { chosen.flatMap(stops.firstIndex(of:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Effort").foregroundStyle(theme.palette.textSecondary)
                if chosen != "auto" {
                    Text(word)
                        .fontWeight(.semibold)
                        .foregroundStyle(
                            index == nil
                                ? theme.palette.textSecondary
                                : theme.palette.textPrimary.mix(with: tint, by: 0.45))
                }
                Spacer(minLength: 4)
                if steps.contains("auto") {
                    Button("Auto") { choose("auto") }
                        .buttonStyle(RafuPressButtonStyle(cornerRadius: 4))
                        .foregroundStyle(
                            chosen == "auto"
                                ? theme.palette.textPrimary : theme.palette.textSecondary
                        )
                        .padding(.horizontal, 6)
                        .background(
                            Capsule().fill(tint.opacity(chosen == "auto" ? 0.32 : 0))
                        )
                        .overlay(Capsule().strokeBorder(theme.palette.borderSubtle))
                        .accessibilityLabel(Self.spokenName("auto"))
                        .accessibilityAddTraits(chosen == "auto" ? .isSelected : [])
                }
            }
            .font(.rafu(11))
            .frame(height: 16)
            GeometryReader { slider(width: $0.size.width) }
                .frame(height: Self.line)
                .accessibilityElement()
                .accessibilityLabel("Effort")
                .accessibilityValue(word)
                .accessibilityHint(steps.isEmpty ? "" : "Press to apply")
                .accessibilityAdjustableAction { direction in
                    guard !stops.isEmpty else { return }
                    let offset = direction == .increment ? 1 : -1
                    preview(stops[index.map { min(max($0 + offset, 0), stops.count - 1) } ?? 0])
                }
                .accessibilityAction { if let chosen { choose(chosen) } }
            if stops.count > 1 {
                HStack {
                    Text("Faster")
                    Spacer()
                    Text("Smarter")
                }
                .font(.rafu(10))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .opacity(steps.isEmpty ? 0.6 : 1)
    }

    private func slider(width: CGFloat) -> some View {
        let x = index.map { Self.position(of: $0, count: stops.count, width: width) }
        return ZStack(alignment: .leading) {
            Self.shape
                .fill(theme.palette.borderStrong.opacity(contrast == .increased ? 0.7 : 0.3))
            if let x {
                // It has the full width, so the colour gets stronger to the right.
                LinearGradient(
                    stops: [
                        .init(color: tint.opacity(0.1), location: 0),
                        .init(color: tint.opacity(0.55), location: 0.5),
                        .init(color: tint, location: 1),
                    ], startPoint: .leading, endPoint: .trailing
                )
                .overlay {
                    if contrast != .increased { ModelPickerSparkle() }
                }
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
                .clipShape(Self.shape)
            }
            ForEach(stops.indices, id: \.self) { stop in
                Circle()
                    .fill(theme.palette.textSecondary)
                    .opacity(stop > (index ?? -1) ? 0.7 : 0)
                    .frame(width: 3, height: 3)
                    .offset(
                        x: Self.position(of: stop, count: stops.count, width: width) - 1.5)
            }
            if let x {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.white)
                    .strokeBorder(
                        contrast == .increased ? theme.palette.textPrimary : tint,
                        lineWidth: isHovering || isDragging ? 2 : 1
                    )
                    .shadow(color: tint.opacity(isDragging ? 0.6 : 0.3), radius: isDragging ? 5 : 2)
                    .frame(width: Self.thumb, height: Self.line)
                    .scaleEffect(isDragging && !reduceMotion ? 1.08 : 1)
                    .offset(x: x - Self.thumb / 2)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(motion, value: index)
        .animation(RafuMotion.pressRelease, value: isDragging)
        .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
        .contentShape(.rect)
        .onHover { isHovering = $0 && !stops.isEmpty }
        // It applies when the pointer lets go: a change can ask for a restart.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard let step = step(at: drag.location.x, width: width) else { return }
                    isDragging = true
                    if step != chosen { preview(step) }
                }
                .onEnded { drag in
                    isDragging = false
                    if let step = step(at: drag.location.x, width: width) { choose(step) }
                }
        )
    }

    private var motion: Animation? {
        isPointerChange ? RafuMotion.resolve(RafuMotion.gaugeFill, reduceMotion: reduceMotion) : nil
    }

    private var word: String {
        if let chosen {
            let name = ChatStartForm.effortName(chosen)
            return steps.isEmpty ? "\(name) only" : name
        }
        if steps.isEmpty { return "Fixed for this model" }
        return unlisted.map(ChatStartForm.effortName) ?? "Not set"
    }

    private func step(at x: CGFloat, width: CGFloat) -> String? {
        Self.stop(at: x, count: stops.count, width: width).map { stops[$0] }
    }

    /// The centre of a stop. The thumb stays inside the line at each end.
    nonisolated static func position(of stop: Int, count: Int, width: CGFloat) -> CGFloat {
        let inset = thumb / 2
        guard count > 1 else { return inset }
        return inset + (width - 2 * inset) * CGFloat(stop) / CGFloat(count - 1)
    }

    /// The stop nearest to `x`, also when the pointer is past an end.
    nonisolated static func stop(at x: CGFloat, count: Int, width: CGFloat) -> Int? {
        guard count > 0, width > thumb else { return nil }
        let share = (x - thumb / 2) / (width - thumb)
        return min(max(Int((share * CGFloat(count - 1)).rounded()), 0), count - 1)
    }

    /// "Extra high effort"
    nonisolated static func spokenName(_ effort: String) -> String {
        ChatStartForm.effortName(effort) + " effort"
    }
}

/// The speed of a Codex model: a switch for Fast, or three steps when the model
/// has Ultrafast too. The words are always there.
private struct ModelPickerSpeedRow: View {
    let speeds: [CodexSpeed]
    let chosen: CodexSpeed
    let detail: (CodexSpeed) -> String
    let tint: Color
    let choose: (CodexSpeed) -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let detail = detail(chosen)
        Group {
            if speeds.count > 2 {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        bolt
                        RafuSegmentedPicker(
                            items: speeds, selection: Binding(get: { chosen }, set: { choose($0) }),
                            fillsWidth: true
                        ) { $0.displayName }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Speed")
                        .accessibilityHint(detail)
                    }
                    words(chosen == .normal ? "Fast: \(detail)" : detail)
                }
            } else if let fast = speeds.last {
                HStack(spacing: 5) {
                    bolt
                    Text(fast.displayName)
                        .font(.rafu(11, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .accessibilityHidden(true)
                    words(detail)
                    Spacer(minLength: 0)
                    Toggle(
                        fast.displayName,
                        isOn: Binding(
                            get: { chosen == fast }, set: { choose($0 ? fast : .normal) })
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                    .tint(tint)
                    .accessibilityLabel("\(fast.displayName) speed")
                    .accessibilityHint(detail)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .help(detail)
    }

    private var bolt: some View {
        Image(systemName: chosen == .normal ? "bolt" : "bolt.fill")
            .font(.rafu(10, weight: .semibold))
            .foregroundStyle(
                chosen == .normal
                    ? theme.palette.textSecondary
                    : theme.palette.textPrimary.mix(with: tint, by: 0.45)
            )
            .accessibilityHidden(true)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.rafu(10))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .accessibilityHidden(true)
    }
}

/// Small squares on the filled part of the effort slider. There are more of them
/// to the right, and they glow slowly. They have no meaning of their own.
private struct ModelPickerSparkle: View {
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    private static let cell: CGFloat = 3.5
    private static let pitch: CGFloat = 5

    var body: some View {
        // Still at Calm and Off, and while nobody can see the window.
        let isMoving = motionAllowed && !reduceMotion
        // 12 frames each second are enough for a slow glow.
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !isMoving)) { timeline in
            let time =
                isMoving
                ? timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 3_600) : 0
            Canvas { context, size in
                let rows = Int((size.height + Self.pitch - Self.cell) / Self.pitch)
                let top = (size.height - CGFloat(rows) * Self.pitch + Self.pitch - Self.cell) / 2
                for column in 0..<Int(size.width / Self.pitch) {
                    let x = CGFloat(column) * Self.pitch
                    let share = x / size.width
                    for row in 0..<rows {
                        let seed = Self.seed(column, row)
                        guard seed < share * 0.9 else { continue }
                        let phase = Self.seed(row + 31, column + 7) * 2 * .pi
                        let glow = 0.5 + 0.5 * sin(time * (1 + 1.5 * seed) + phase)
                        context.fill(
                            Path(
                                roundedRect: CGRect(
                                    x: x, y: top + CGFloat(row) * Self.pitch, width: Self.cell,
                                    height: Self.cell), cornerRadius: 1),
                            with: .color(.white.opacity(share * (0.12 + 0.5 * glow))))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A fixed number from 0 to 1 for each square.
    private nonisolated static func seed(_ column: Int, _ row: Int) -> Double {
        let value = sin(Double(column) * 12.9898 + Double(row) * 78.233) * 43_758.5453
        return value - value.rounded(.down)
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
        @Environment(\.rafuReduceMotion) private var reduceMotion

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
    /// "Fast", after the title with a bolt.
    var tag: String?
    let tint: Color
    let fill: Color
    let hoverFill: Color
    let lineOpacity: Double
    let lineWidth: CGFloat
    /// False when a key made the last change.
    var fadesChange = true
    let open: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isHovering = false

    private static let shape = Capsule(style: .circular)

    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Text(title).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                if let tag {
                    HStack(spacing: 2) {
                        Image(systemName: "bolt.fill").font(.rafu(9))
                        Text(tag)
                    }
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize()
                }
                Image(systemName: "chevron.down")
                    .font(.rafu(8, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.rafu(12, weight: .medium))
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
