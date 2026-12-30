import SwiftUI

extension View {
    /// Installs `theme` at a scene/window root as **both** the `rafuTheme`
    /// environment value and SwiftUI's `tint`.
    ///
    /// Rafu hand-themes the controls it draws itself, but the stock controls
    /// it still uses — `Toggle`'s switch, determinate `ProgressView`,
    /// `Slider`, `Stepper`, `ColorPicker`, text selection — are painted by
    /// SwiftUI with the *system* accent unless a tint is in scope. Setting
    /// the tint once per theme root is the only fix that scales: the
    /// alternative is remembering `.tint(theme.palette.accent)` at every one
    /// of the dozens of call sites, which is exactly the erosion that let
    /// blue switches survive the first sweep.
    ///
    /// This is the sole sanctioned way to put a theme into the environment.
    /// `ThemedControlStyleScanTests` fails on any other write of the
    /// `rafuTheme` environment key, because such a root would theme the
    /// custom chrome while leaving the stock controls system-blue.
    func rafuTheme(_ theme: RafuTheme) -> some View {
        modifier(RafuThemeRoot(theme: theme))
    }
}

private struct RafuThemeRoot: ViewModifier {
    @Environment(\.rafuTextSizes) private var sizes
    let theme: RafuTheme

    func body(content: Content) -> some View {
        content
            .environment(\.rafuTheme, theme.sized(sizes))  // themed-control-scan:allow
            .tint(theme.palette.accent)
    }
}

/// Icon button used across chrome (sidebar headers, panels, tab bars).
/// Quiet at rest, visible wash on hover. An active (toggled) icon button is
/// neutral: a `selection` fill with a `textPrimary` glyph. Gold is reserved
/// for keyboard focus, the current selection ring, and the primary action
/// ("One Gold Thread"), so a toggle is never gold.
struct RafuIconButtonStyle: ButtonStyle {
    var isActive: Bool = false
    var size: CGFloat = 26
    var iconSize: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(
            configuration: configuration,
            isActive: isActive,
            size: size,
            iconSize: iconSize
        )
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let isActive: Bool
        let size: CGFloat
        let iconSize: CGFloat
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.rafu(iconSize, weight: .medium))
                .foregroundStyle(foreground)
                .rafuFrame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                        .strokeBorder(
                            isFocused ? theme.palette.focusRing : Color.clear,
                            lineWidth: 1.5
                        )
                )
                .contentShape(
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                )
                .onHover { isHovering = $0 }
                .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
                .opacity(isEnabled ? 1 : 0.35)
        }

        private var foreground: Color {
            if isActive || isHovering { return theme.palette.textPrimary }
            return theme.palette.textSecondary
        }

        private var background: Color {
            if configuration.isPressed { return theme.palette.selection }
            if isActive { return theme.palette.selection }
            if isHovering { return theme.palette.hover }
            return .clear
        }
    }
}

/// The icon button for new code: `RafuIconButtonStyle` with a VoiceOver name
/// and a tooltip that the compiler asks for, and a hit area of at least 24 pt.
/// Use it when the icon alone is clear. A word stays on a button that commits,
/// asks the user to act, or is a safety notice.
///
///     RafuIconButton("Undo", icon: "arrow.uturn.backward",
///         tooltip: "Undo the last change", shortcut: "⌘Z") { undo() }
struct RafuIconButton: View {
    nonisolated static let minimumHitSize: CGFloat = 24

    private let name: String
    private let icon: RafuGlyph
    private let tooltip: String
    private let isActive: Bool?
    private let size: CGFloat
    private let iconSize: CGFloat
    private let action: () -> Void

    /// - Parameters:
    ///   - name: the VoiceOver name, for example "Undo".
    ///   - shortcut: text for the tooltip, for example "⌘Z". It does not make
    ///     the shortcut work.
    ///   - isActive: for a toggle, its state. `nil` for a plain action.
    ///   - size: the size of the drawn button. The hit area can be larger.
    init(
        _ name: String, icon: RafuGlyph, tooltip: String, shortcut: String? = nil,
        isActive: Bool? = nil, size: CGFloat = 26, iconSize: CGFloat = 12,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.icon = icon
        self.tooltip = Self.tooltipText(tooltip, shortcut: shortcut)
        self.isActive = isActive
        self.size = size
        self.iconSize = iconSize
        self.action = action
    }

    nonisolated static func tooltipText(_ tooltip: String, shortcut: String?) -> String {
        guard let shortcut, !shortcut.isEmpty else { return tooltip }
        return "\(tooltip) (\(shortcut))"
    }

    var body: some View {
        Button(action: action) { RafuGlyphImage(icon) }
            .buttonStyle(
                HitAreaStyle(
                    base: RafuIconButtonStyle(
                        isActive: isActive ?? false, size: size, iconSize: iconSize))
            )
            .help(tooltip)
            .accessibilityLabel(name)
            .accessibilityAddTraits(isActive == true ? .isSelected : [])
    }

    private struct HitAreaStyle: ButtonStyle {
        let base: RafuIconButtonStyle

        func makeBody(configuration: Configuration) -> some View {
            base.makeBody(configuration: configuration)
                .frame(minWidth: minimumHitSize, minHeight: minimumHitSize)
                .contentShape(Rectangle())
        }
    }
}

/// Compact activity-rail button: the selected destination is a filled
/// rounded tile (`selection` with a `borderSubtle` hairline), hover is a
/// quieter `hover` wash, and there is no accent side bar. Selection, hover, press,
/// disabled, inactive-window, badge, tooltip, and accessibility states
/// remain separate and theme-owned. `deckFacingEdge` is kept for callers
/// (and a possible right-hand rail); it no longer draws anything.
struct RafuRailButtonStyle: ButtonStyle {
    var isSelected = false
    var deckFacingEdge: HorizontalEdge = .trailing
    var tooltip: String
    var badge: Int? = nil

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(
            configuration: configuration,
            isSelected: isSelected,
            tooltip: tooltip,
            badge: badge
        )
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let isSelected: Bool
        let tooltip: String
        let badge: Int?

        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlActiveState) private var controlActiveState
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.rafu(15, weight: .regular))
                .foregroundStyle(foreground)
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                        .fill(background)
                }
                .overlay {
                    // A hairline makes the selected fill read as a tile in
                    // light themes, where `selection` sits close to the rail.
                    if isSelected {
                        RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                            .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let badge, badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.rafu(.caption2).weight(.semibold))
                            .foregroundStyle(theme.palette.appBackground)
                            .padding(.horizontal, 3)
                            .rafuFrame(minWidth: 12, minHeight: 12)
                            .background(Capsule().fill(theme.palette.warning))
                            .offset(x: 3, y: -3)
                    }
                }
                .contentShape(
                    RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                )
                .onHover { isHovering = $0 }
                .help(tooltip)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityValue(accessibilityValue)
        }

        private var isInactiveWindow: Bool {
            controlActiveState == .inactive
        }

        private var foreground: Color {
            guard isEnabled else { return theme.palette.textMuted }
            // An inactive window keeps the selected fill but quiets the
            // glyph, the way native sidebars dim their selection.
            if isSelected {
                return isInactiveWindow ? theme.palette.textSecondary : theme.palette.textPrimary
            }
            if configuration.isPressed || isHovering { return theme.palette.textPrimary }
            return theme.palette.textSecondary
        }

        private var background: Color {
            if configuration.isPressed || isSelected { return theme.palette.selection }
            if isHovering { return theme.palette.hover }
            return .clear
        }

        private var accessibilityValue: String {
            let selection = isSelected ? "Selected" : ""
            guard let badge, badge > 0 else { return selection }
            let badgeValue = "\(badge) notification\(badge == 1 ? "" : "s")"
            return selection.isEmpty ? badgeValue : "\(selection), \(badgeValue)"
        }
    }
}

/// Filled accent button (Commit, Save, primary sheet actions).
///
/// `quietWhenDisabled` (opt-in, the Source Control Commit button): a
/// disabled button draws the neutral chip fill, a hairline and a muted
/// label instead of the accent at 40 %, so "disabled" never reads as
/// "attention". Sheets keep the default look.
struct RafuProminentButtonStyle: ButtonStyle {
    var compact: Bool = false
    var quietWhenDisabled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(
            configuration: configuration, compact: compact, quietWhenDisabled: quietWhenDisabled)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let compact: Bool
        let quietWhenDisabled: Bool
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var isHovering = false

        private var isQuiet: Bool { quietWhenDisabled && !isEnabled }

        var body: some View {
            configuration.label
                .font(.rafu(compact ? 11.5 : 12.5, weight: .semibold))
                .foregroundStyle(isQuiet ? theme.palette.textMuted : theme.palette.onAccent)
                .padding(.horizontal, compact ? 10 : 14)
                .padding(.vertical, compact ? 4 : 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(fill)
                )
                .overlay {
                    if isQuiet {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                contrast == .increased
                                    ? theme.palette.borderStrong : theme.palette.borderSubtle,
                                lineWidth: RafuMetrics.hairline)
                    }
                }
                .onHover { isHovering = $0 }
                .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
                .opacity(isEnabled || isQuiet ? 1 : 0.4)
        }

        private var fill: Color {
            if isQuiet { return theme.palette.chipBackground }
            if configuration.isPressed { return theme.palette.accent.opacity(0.85) }
            if isHovering { return theme.palette.accentHover }
            return theme.palette.accent
        }
    }
}

/// Quiet bordered button (Stage All, Test Connection, secondary actions).
struct RafuSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, compact: compact)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let compact: Bool
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.rafu(compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(theme.palette.textPrimary)
                .padding(.horizontal, compact ? 10 : 14)
                .padding(.vertical, compact ? 4 : 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(fill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isFocused
                                ? theme.palette.focusRing
                                : (isHovering
                                    ? theme.palette.borderStrong
                                    : theme.palette.borderSubtle),
                            lineWidth: isFocused ? 1.5 : 1
                        )
                )
                .onHover { isHovering = $0 }
                .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
                .opacity(isEnabled ? 1 : 0.4)
        }

        private var fill: Color {
            if configuration.isPressed { return theme.palette.selection }
            if isHovering { return theme.palette.hover }
            return theme.palette.elevatedBackground
        }
    }
}

/// Theme-tinted segmented control replacing the system blue segmented picker.
/// It is the one segmented control in Rafu: the Source Control section picker
/// and the History provider filter use it as well.
///
/// The look has no outer border (sidebar redesign): the track is the chip
/// fill, and the selected segment is the selection fill with a semibold label
/// and the `.isSelected` trait, so selection never depends on colour alone.
/// With Increase Contrast the selected segment also gets a `borderStrong`
/// hairline. Both fills are opaque tokens, so the control reads the same on a
/// translucent sidebar.
///
/// `fillsWidth` exists for the call sites that replaced a system segmented
/// picker inside a `Form` row or a full-width
/// panel header, where AppKit's segmented control stretched to the available
/// width and split it evenly between segments. Left at `false` the control
/// hugs its labels, which is what the inline (toolbar/header) call sites
/// want.
///
/// `symbol` is optional. When it is given, the control shows words while they
/// fit and changes to icons (with the word as tooltip and accessibility
/// label) only when they do not. Words are always tried first: three icons
/// are hard to learn.
struct RafuSegmentedPicker<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    var fillsWidth: Bool = false
    let title: (Item) -> String
    let symbol: ((Item) -> String)?
    /// A fixed image for an item (an agent mark), shown always in place of
    /// its word; the word stays the tooltip and accessibility label. `nil`
    /// for an item keeps its word (for example "All").
    let image: ((Item) -> AnyView?)?

    init(
        items: [Item],
        selection: Binding<Item>,
        fillsWidth: Bool = false,
        symbol: ((Item) -> String)? = nil,
        image: ((Item) -> AnyView?)? = nil,
        title: @escaping (Item) -> String
    ) {
        self.items = items
        self._selection = selection
        self.fillsWidth = fillsWidth
        self.symbol = symbol
        self.image = image
        self.title = title
    }

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var segmentNamespace

    var body: some View {
        if let symbol {
            ViewThatFits(in: .horizontal) {
                track(usesIcons: false, symbol: symbol)
                track(usesIcons: true, symbol: symbol)
            }
        } else {
            track(usesIcons: false, symbol: nil)
        }
    }

    private func track(usesIcons: Bool, symbol: ((Item) -> String)?) -> some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                segment(for: item, usesIcons: usesIcons, symbol: symbol)
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(theme.palette.chipBackground)
        )
    }

    private func segment(
        for item: Item, usesIcons: Bool, symbol: ((Item) -> String)?
    ) -> some View {
        let isSelected = item == selection
        let label = title(item)
        return Button {
            withAnimation(RafuMotion.selection) { selection = item }
        } label: {
            Group {
                if let fixed = image?(item) {
                    fixed.opacity(isSelected ? 1 : 0.7)
                } else if usesIcons, let symbol {
                    Image(systemName: symbol(item))
                        .font(.rafu(12, weight: isSelected ? .semibold : .regular))
                } else {
                    Text(label)
                        .rafuNoWrapSegmentLabel()
                        .font(.rafu(11.5, weight: isSelected ? .semibold : .regular))
                }
            }
            .foregroundStyle(
                isSelected ? theme.palette.textPrimary : theme.palette.textSecondary
            )
            // A full-width control splits the width anyway, so its segments
            // need less padding; that lets the words fit a 240 pt sidebar.
            .padding(.horizontal, fillsWidth ? 6 : 12)
            .padding(.vertical, 3.5)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(theme.palette.selection)
                        .overlay {
                            if contrast == .increased {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .strokeBorder(theme.palette.borderStrong)
                            }
                        }
                        .matchedGeometryEffect(id: "segment", in: segmentNamespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(symbol == nil && image?(item) == nil ? "" : label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// Keeps a segment label on one line at its natural width. A segmented
    /// control that wraps ("Worktree / s") is a defect; a control that does
    /// not fit should switch to icons or scroll, never break a word. Use it
    /// on the `Text` inside any custom segment or pull-down label.
    func rafuNoWrapSegmentLabel() -> some View {
        lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// What an icon toggle draws. Text glyphs ("Aa", "ab", ".*") keep their
/// familiar editor meaning and are drawn as text, not as SF Symbols.
enum RafuOptionToggleGlyph: Equatable {
    case text(String, monospaced: Bool = false, underlined: Bool = false)
    case symbol(String)
}

/// 24 x 22 neutral icon toggle for search options (Match Case, Whole Word,
/// Regular Expression, In Selection). On = `selection` fill with a
/// `textPrimary` glyph; off = `textSecondary`. The theme focus ring shows only
/// for real keyboard focus. Always pass a `label`: it becomes the tooltip and
/// the accessibility label, and the on/off state is exposed as a trait.
struct RafuOptionToggle: View {
    let glyph: RafuOptionToggleGlyph
    let label: String
    @Binding var isOn: Bool

    nonisolated static let width: CGFloat = 24
    nonisolated static let height: CGFloat = 22

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            // The face is a separate view so `\.isFocused` is read INSIDE the
            // button's focus scope; read outside it, it would never be true.
            Face(glyph: glyph, isOn: isOn)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private struct Face: View {
        let glyph: RafuOptionToggleGlyph
        let isOn: Bool

        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            glyphView
                .rafuFrame(width: RafuOptionToggle.width, height: RafuOptionToggle.height)
                .background(
                    RoundedRectangle(
                        cornerRadius: RafuMetrics.radiusDenseSelection, style: .continuous
                    )
                    .fill(fill)
                )
                .overlay(
                    RoundedRectangle(
                        cornerRadius: RafuMetrics.radiusDenseSelection, style: .continuous
                    )
                    .strokeBorder(
                        isFocused
                            ? theme.palette.focusRing
                            : (isOn ? theme.palette.borderStrong : Color.clear),
                        lineWidth: isFocused ? 1.5 : RafuMetrics.hairline
                    )
                )
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                .animation(
                    isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering
                )
                .opacity(isEnabled ? 1 : 0.35)
        }

        @ViewBuilder
        private var glyphView: some View {
            switch glyph {
            case .text(let text, let monospaced, let underlined):
                Text(text)
                    .font(
                        .rafu(
                            11.5, weight: .semibold,
                            design: monospaced ? .monospaced : .default)
                    )
                    .underline(underlined)
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .fixedSize()
            case .symbol(let name):
                Image(systemName: name)
                    .font(.rafu(11, weight: .medium))
                    .foregroundStyle(foreground)
            }
        }

        private var foreground: Color {
            isOn || isHovering ? theme.palette.textPrimary : theme.palette.textSecondary
        }

        private var fill: Color {
            if isOn { return theme.palette.selection }
            if isHovering { return theme.palette.hover }
            return .clear
        }
    }
}

/// Capsule chip for inline metadata: counts, languages, statuses, and
/// keyboard-shortcut hints (diff +N/-N, blame line counts, palette shortcut
/// hints, code-block languages). Matches the anatomy already hand-rolled by
/// `GitInspectorView`'s worktree chips.
struct RafuChip: View {
    private let label: Text
    var foreground: Color? = nil
    var monospacedDigit: Bool = false

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuDocumentFill) private var documentFill

    init(text: String, foreground: Color? = nil, monospacedDigit: Bool = false) {
        self.label = Text(text)
        self.foreground = foreground
        self.monospacedDigit = monospacedDigit
    }

    /// Wraps a pre-built `Text`, e.g. `Text(date, style: .relative)`, so a
    /// chip can host SwiftUI's self-updating relative-date rendering
    /// instead of a one-shot formatted string.
    init(_ label: Text, foreground: Color? = nil, monospacedDigit: Bool = false) {
        self.label = label
        self.foreground = foreground
        self.monospacedDigit = monospacedDigit
    }

    var body: some View {
        label
            .font(.rafu(10.5, weight: .medium))
            .modifier(MonospacedDigitIfNeeded(enabled: monospacedDigit))
            .foregroundStyle(foreground ?? theme.palette.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(documentFill ?? theme.palette.chipBackground))
    }

    private struct MonospacedDigitIfNeeded: ViewModifier {
        let enabled: Bool
        func body(content: Content) -> some View {
            if enabled {
                content.monospacedDigit()
            } else {
                content
            }
        }
    }
}

/// Card header row anatomy shared by diff/blame headers, code-block cards,
/// and other embedded-content chrome: a leading label/chip slot, a trailing
/// actions slot, `cardBackground` fill, and a bottom hairline.
struct RafuCardHeaderRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuDocumentFill) private var documentFill

    init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            leading
            Spacer(minLength: RafuMetrics.space2)
            trailing
        }
        .padding(.horizontal, RafuMetrics.space3)
        .rafuFrame(height: RafuMetrics.sectionHeaderHeight)
        // A header over a text surface: a little more opaque than it. A block with
        // its own fill has no second one here.
        .rafuDeckFill(documentFill == nil ? theme.palette.cardBackground : .clear, .pinned)
        .overlay(alignment: .bottom) {
            Divider().overlay(theme.palette.borderSubtle)
        }
    }
}

extension RafuCardHeaderRow where Trailing == EmptyView {
    init(@ViewBuilder leading: () -> Leading) {
        self.leading = leading()
        self.trailing = EmptyView()
    }
}

/// Filled-field chrome for single/multi-line text inputs: `fieldBackground`
/// fill at `RafuMetrics.radiusField`, a `borderSubtle` hairline at rest, and
/// a `focusRing` hairline when focused. `.roundedBorder`'s system chrome
/// draws its own focus ring for free; a plain field loses that, so callers
/// MUST thread their `@FocusState` through `isFocused` to keep Full Keyboard
/// Access legible.
struct RafuFieldModifier: ViewModifier {
    var isFocused: Bool = false

    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.vertical, RafuMetrics.space1)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                    .fill(theme.palette.fieldBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                    .strokeBorder(
                        isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                        lineWidth: RafuMetrics.hairline
                    )
            )
    }
}

extension View {
    /// Applies the flat filled-field chrome (see `RafuFieldModifier`).
    /// Pass the field's `@FocusState` binding value to preserve the
    /// system's focus-ring affordance that `.roundedBorder` provided.
    func rafuField(isFocused: Bool = false) -> some View {
        modifier(RafuFieldModifier(isFocused: isFocused))
    }
}

/// Shared sheet header anatomy: a leading glyph plus a title/subtitle
/// stack. Used by every custom sheet restyled under ADR 0012 so their
/// headers read consistently.
struct RafuSheetHeader: View {
    let icon: RafuGlyph
    let title: String
    var subtitle: String? = nil

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            RafuGlyphImage(icon).rafuPopupSymbolTile()
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.rafu(.title3).weight(.semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.rafu(.callout))
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
        }
    }
}

/// Hover-highlighting row container for custom list-like stacks.
struct RafuHoverRow<Content: View>: View {
    var isSelected: Bool = false
    @ViewBuilder let content: Content

    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(background)
            )
            .onHover { isHovering = $0 }
            .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
    }

    private var background: Color {
        if isSelected { return theme.palette.selection }
        if isHovering { return theme.palette.hover }
        return .clear
    }
}
