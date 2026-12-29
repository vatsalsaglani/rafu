import AppKit
import RafuCore
import SwiftUI

/// Pure placement and sizing for the floating permission guide panel.
nonisolated enum PermissionGuidePanelGeometry {
    /// With the title row, which the guide draws itself.
    static let size = CGSize(
        width: 360, height: 520 + SettingsPresentationLayout.titleRowHeight)
    static let edgeMargin: CGFloat = 24
    static let refreshInterval: TimeInterval = 2.0

    /// Places the panel near the top-trailing corner of the visible screen so
    /// it sits beside a centered System Settings window during a drag.
    static func origin(visibleFrame: CGRect, size: CGSize) -> CGPoint {
        let x = max(visibleFrame.minX + edgeMargin, visibleFrame.maxX - size.width - edgeMargin)
        let y = max(visibleFrame.minY + edgeMargin, visibleFrame.maxY - size.height - edgeMargin)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

/// Manages the single floating permission guide `NSPanel`.
///
/// While open, the panel stays above System Settings so the user can drag the
/// Rafu icon into the list, and rechecks status whenever Rafu becomes active
/// and every 2 seconds on a timer.
@MainActor
final class PermissionGuidePanelController: NSObject, NSWindowDelegate {
    static let shared = PermissionGuidePanelController()

    private var panel: PermissionGuidePanel?
    private var activeStore: PermissionGuideStore?
    private var activePermission: ManagedPermission?
    private var refreshTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var movedOrigin: CGPoint?

    var isOpen: Bool { panel?.isVisible == true }

    func show(permission: ManagedPermission, store: PermissionGuideStore) {
        activeStore = store
        activePermission = permission
        store.refresh()

        let rootView = PermissionGuidePanelView(
            permission: permission,
            store: store,
            onClose: { [weak self] in self?.close() }
        )
        // The other permission starts at its first step.
        .id(permission)
        .rafuTheme(RafuThemeCatalog.resolvedForCurrentAppearance())
        .rafuTypeScope()

        if let panel {
            panel.title = "\(permission.title) Guide"
            panel.setAccessibilityLabel("\(permission.title) permission guide")
            if let hostingView = panel.contentView as? NSHostingView<AnyView> {
                hostingView.rootView = AnyView(rootView)
            } else {
                installContent(AnyView(rootView), in: panel)
            }
            present(panel)
        } else {
            let origin = movedOrigin ?? Self.defaultOrigin()
            let panel = PermissionGuidePanel(
                contentRect: NSRect(origin: origin, size: PermissionGuidePanelGeometry.size),
                permission: permission)
            panel.delegate = self
            installContent(AnyView(rootView), in: panel)
            self.panel = panel
            present(panel)
        }

        startObserving()
    }

    func close() {
        stopObserving()
        if let panel {
            movedOrigin = panel.frame.origin
            panel.delegate = nil
            panel.orderOut(nil)
            self.panel = nil
        }
        activeStore = nil
        activePermission = nil
    }

    func windowWillClose(_ notification: Notification) {
        stopObserving()
        if let panel {
            movedOrigin = panel.frame.origin
            panel.delegate = nil
            self.panel = nil
        }
        activeStore = nil
        activePermission = nil
    }

    private func installContent(_ view: AnyView, in panel: PermissionGuidePanel) {
        let hostingView = NSHostingView(rootView: view)
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(origin: .zero, size: PermissionGuidePanelGeometry.size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
    }

    private func present(_ panel: PermissionGuidePanel) {
        if NSApp.isActive {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func startObserving() {
        stopObserving()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.activeStore?.refresh()
            }
        }

        let timer = Timer.scheduledTimer(
            withTimeInterval: PermissionGuidePanelGeometry.refreshInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.activeStore?.refresh()
            }
        }
        timer.tolerance = 0.25
        refreshTimer = timer
    }

    private func stopObserving() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    private static func defaultOrigin() -> CGPoint {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return .zero }
        return PermissionGuidePanelGeometry.origin(
            visibleFrame: screen.visibleFrame,
            size: PermissionGuidePanelGeometry.size)
    }
}

/// Floating utility panel that stays visible above System Settings and allows
/// dragging the Rafu app bundle without deactivating System Settings.
final class PermissionGuidePanel: NSPanel {
    init(contentRect: NSRect, permission: ManagedPermission) {
        super.init(
            contentRect: contentRect,
            // Not a utility window: its small title bar cannot look like the
            // title row of Settings.
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        title = "\(permission.title) Guide"
        // `FlatWindowChrome` keeps these after the content is in the window.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Keep background drag off so dragging the app icon starts a file drag
        // instead of moving the panel.
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        isRestorable = false
        isReleasedWhenClosed = false
        setAccessibilityLabel("\(permission.title) permission guide")
    }
}

/// Body of the floating guide panel: the steps with the current one open.
struct PermissionGuidePanelView: View {
    let permission: ManagedPermission
    let store: PermissionGuideStore
    let onClose: () -> Void

    /// The user opened the list from here, thus step 2 is current.
    @State private var hasOpenedList: Bool
    @State private var isResetConfirmPresented = false
    @State private var isRestartConfirmPresented = false
    @Environment(\.rafuTheme) private var theme

    init(
        permission: ManagedPermission, store: PermissionGuideStore, hasOpenedList: Bool = false,
        onClose: @escaping () -> Void
    ) {
        self.permission = permission
        self.store = store
        self.onClose = onClose
        _hasOpenedList = State(initialValue: hasOpenedList)
    }

    var body: some View {
        let status = store.status(for: permission)
        let guide = PermissionGuidePolicy.guide(
            for: permission, status: status, needsRestart: store.needsRestart(permission),
            hasOpenedList: hasOpenedList, appName: store.appName)

        VStack(alignment: .leading, spacing: 0) {
            SettingsTitleRow(title: "\(permission.title) Guide")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    PermissionGuideProgress(guide: guide)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(guide.steps) { step in
                            PermissionGuideStepRow(step: step) { controls(step, guide: guide) }
                        }
                    }
                    if guide.isComplete { done(guide) }
                    if let notice = store.notice(for: permission) {
                        PermissionNoticeLine(notice: notice)
                    }
                    if let restartError = store.restartError {
                        PermissionNoticeLine(notice: .init(message: restartError, isError: true))
                    }
                    Text(PermissionGuidePolicy.helperAppNote)
                        .font(.rafu(11.5))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(EdgeInsets(top: 4, leading: 14, bottom: 14, trailing: 14))
            }
            theme.palette.borderSubtle.frame(height: 1)
            footer(status: status, isComplete: guide.isComplete)
                .padding(EdgeInsets(top: 9, leading: 14, bottom: 10, trailing: 14))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.appBackground)
        // As the Settings window: no grey title bar. The title row moves the window.
        .background(FlatWindowChrome(titleBarColor: NSColor(theme.palette.appBackground)))
        .onExitCommand(perform: onClose)
        .sheet(isPresented: $isResetConfirmPresented) {
            PermissionConfirmation(
                copy: PermissionGuidePolicy.resetConfirmation(
                    for: permission, appName: store.appName),
                confirm: {
                    isResetConfirmPresented = false
                    Task { await store.removeOldEntry(for: permission) }
                }, cancel: { isResetConfirmPresented = false })
        }
        .sheet(isPresented: $isRestartConfirmPresented) {
            PermissionConfirmation(
                copy: PermissionGuidePolicy.restartConfirmation(),
                confirm: {
                    isRestartConfirmPresented = false
                    store.restartApp()
                }, cancel: { isRestartConfirmPresented = false })
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            MeetingFlowLayout(spacing: 8, lineSpacing: 4) {
                HStack(spacing: 7) {
                    Image(systemName: permission.symbolName)
                        .foregroundStyle(theme.palette.textSecondary)
                        .accessibilityHidden(true)
                    Text(permission.title).foregroundStyle(theme.palette.textPrimary)
                }
                .font(.rafu(15, weight: .semibold))
                SettingsMarkView(
                    mark: PermissionGuidePolicy.presentation(
                        for: store.status(for: permission),
                        needsRestart: store.needsRestart(permission)
                    ).mark)
            }
            Text(permission.purposeText)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PermissionGuideRisk()
        }
    }

    // MARK: The controls of a step

    @ViewBuilder
    private func controls(_ step: PermissionGuide.Step, guide: PermissionGuide) -> some View {
        switch step.kind {
        case .openList:
            MeetingFlowLayout(spacing: 6, lineSpacing: 6) {
                Button("Open System Settings", action: openList)
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .accessibilityLabel("Open System Settings for \(permission.title)")
                Button("Ask macOS") {
                    store.request(permission)
                    hasOpenedList = true
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .accessibilityLabel("Ask macOS for \(permission.title) permission")
            }
        case .addApp:
            dragTile
            PermissionGuideExample(appName: store.appName)
            HStack(spacing: 6) {
                Circle().fill(theme.palette.accent).rafuFrame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text("Rafu looks again every 2 seconds.")
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                Spacer(minLength: 0)
                RafuIconButton(
                    "Open System Settings for \(permission.title)", icon: "gearshape",
                    tooltip: "Open System Settings again", size: 24, iconSize: 12, action: openList)
            }
        case .restart:
            if step.state == .current {
                Button("Restart Rafu…") { isRestartConfirmPresented = true }
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
            } else {
                Button("Restart Rafu…") { isRestartConfirmPresented = true }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
        }
    }

    private func openList() {
        store.openSystemSettings(for: SystemPermissionAnchor(permission))
        hasOpenedList = true
    }

    private var dragTile: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack(spacing: 6) {
            PermissionAppBundleDragSourceView(
                bundleURL: store.bundleURL, appName: store.appName,
                titleColor: NSColor(theme.palette.textPrimary),
                textColor: NSColor(theme.palette.textSecondary)
            )
            .frame(maxWidth: .infinity)
            RafuIconButton(
                "Show \(store.appName) in Finder", icon: "folder",
                tooltip: "Show \(store.appName) in Finder, for the plus button", size: 26,
                iconSize: 13
            ) { store.revealAppInFinder() }
        }
        .padding(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 6))
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderStrong) }
    }

    private func done(_ guide: PermissionGuide) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(theme.palette.success)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(guide.doneTitle).font(.rafu(12.5, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                Text(guide.doneText).font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.success.opacity(0.1), in: shape)
        .overlay { shape.strokeBorder(theme.palette.success.opacity(0.5)) }
        .accessibilityElement(children: .combine)
    }

    private func footer(status: PermissionRowStatus, isComplete: Bool) -> some View {
        HStack(spacing: 8) {
            if !status.isAllowed {
                Button("Remove Old Entry…") { isResetConfirmPresented = true }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(store.resettingPermission != nil)
                    .accessibilityLabel("Remove old \(permission.title) entry")
            }
            if store.resettingPermission == permission {
                ProgressView().controlSize(.small).accessibilityLabel("Removing old entry")
            }
            Spacer(minLength: 4)
            Group {
                if isComplete {
                    Button("Done", action: onClose)
                        .buttonStyle(RafuProminentButtonStyle(compact: true))
                } else {
                    Button("Done", action: onClose)
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                }
            }
            .keyboardShortcut(.cancelAction)
        }
    }
}

/// The warning that both permissions need, on one or two lines.
private struct PermissionGuideRisk: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.shield")
                .foregroundStyle(theme.palette.warning)
                .accessibilityHidden(true)
            Text(PermissionGuidePolicy.terminalRiskNotice)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5, weight: .medium))
        .padding(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.warning.opacity(0.1), in: shape)
        .overlay { shape.strokeBorder(theme.palette.warning.opacity(0.65)) }
        .accessibilityElement(children: .combine)
    }
}

private struct PermissionGuideProgress: View {
    @Environment(\.rafuTheme) private var theme
    let guide: PermissionGuide

    var body: some View {
        HStack(spacing: 4) {
            ForEach(guide.steps) { step in
                Capsule().fill(color(step.state)).rafuFrame(height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(guide.progressText)
    }

    private func color(_ state: PermissionGuide.State) -> Color {
        switch state {
        case .done: theme.palette.success
        case .current: theme.palette.accent
        case .next: theme.palette.borderStrong.opacity(0.5)
        }
    }
}

private struct PermissionGuideStepRow<Controls: View>: View {
    @Environment(\.rafuTheme) private var theme
    let step: PermissionGuide.Step
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            number
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title)
                    .font(.rafu(12.5, weight: .semibold))
                    .foregroundStyle(
                        step.state == .next && !step.isOpen
                            ? theme.palette.textSecondary : theme.palette.textPrimary
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
                    .accessibilityLabel(step.spokenTitle)
                if step.isOpen {
                    Text(step.text)
                        .font(.rafu(11.5))
                        .foregroundStyle(theme.palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    controls
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var number: some View {
        Group {
            if step.state == .done {
                Image(systemName: "checkmark").font(.rafu(9.5, weight: .bold))
                    .foregroundStyle(theme.palette.appBackground)
            } else {
                Text(verbatim: "\(step.number)").font(.rafu(10.5, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
            }
        }
        .rafuFrame(width: 18, height: 18)
        .background(step.state == .done ? theme.palette.success : theme.palette.hover, in: .circle)
        .overlay {
            if step.state == .current {
                Circle().strokeBorder(theme.palette.accent, lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small drawing of the list in System Settings. It is no control.
private struct PermissionGuideExample: View {
    @Environment(\.rafuTheme) private var theme
    let appName: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            Text("Example of System Settings")
                .font(.rafu(10.5, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
            row("Another app", isOn: true)
            row(appName, isOn: false)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.editorBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example of System Settings: turn on the switch next to \(appName).")
    }

    private func row(_ name: String, isOn: Bool) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.rafu(11.5)).foregroundStyle(theme.palette.textPrimary)
            Spacer(minLength: 6)
            if !isOn {
                Text("Turn it on").font(.rafu(10.5)).foregroundStyle(theme.palette.textSecondary)
                Image(systemName: "arrow.right").font(.rafu(9)).foregroundStyle(
                    theme.palette.accent)
            }
            Toggle(name, isOn: .constant(isOn)).toggleStyle(CustomizeSwitchStyle()).labelsHidden()
                .allowsHitTesting(false)
        }
    }
}

/// AppKit drag source that puts the current Rafu app bundle file URL on the
/// dragging pasteboard so the user can drop it directly into System Settings.
struct PermissionAppBundleDragSourceView: NSViewRepresentable {
    let bundleURL: URL
    let appName: String
    let titleColor: NSColor
    let textColor: NSColor

    func makeNSView(context: Context) -> PermissionBundleDragNSView {
        PermissionBundleDragNSView(bundleURL: bundleURL, appName: appName)
    }

    func updateNSView(_ nsView: PermissionBundleDragNSView, context: Context) {
        nsView.update(bundleURL: bundleURL, appName: appName)
        nsView.apply(
            titleColor: titleColor, textColor: textColor, scale: context.environment.rafuTypeScale)
    }
}

/// Minimal `NSView` + `NSDraggingSource` providing the app icon visual and a
/// file-URL drag item for the current app bundle.
final class PermissionBundleDragNSView: NSView, NSDraggingSource {
    private var bundleURL: URL
    private var appName: String
    private var mouseDownLocation: NSPoint?

    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let subtitleField = NSTextField(labelWithString: "Drag this icon into the list")

    private static let dragThreshold: CGFloat = 3
    private static let iconSize: CGFloat = 40

    init(bundleURL: URL, appName: String) {
        self.bundleURL = bundleURL
        self.appName = appName
        super.init(frame: .zero)
        configureSubviews()
        update(bundleURL: bundleURL, appName: appName)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 52)
    }

    func update(bundleURL: URL, appName: String) {
        self.bundleURL = bundleURL
        self.appName = appName
        iconView.image = Self.icon(for: bundleURL)
        titleField.stringValue = appName
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(appName) app icon")
        setAccessibilityHelp(
            "Drag into the System Settings list. Keyboard users can click Show in Finder.")
    }

    /// The colours and the text size of the panel around it.
    func apply(titleColor: NSColor, textColor: NSColor, scale: CGFloat) {
        titleField.textColor = titleColor
        subtitleField.textColor = textColor
        titleField.font = .systemFont(ofSize: 13 * scale, weight: .semibold)
        subtitleField.font = .systemFont(ofSize: 11.5 * scale)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownLocation = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - origin.x, current.y - origin.y)
        guard distance >= Self.dragThreshold else { return }
        mouseDownLocation = nil

        let item = Self.makeDraggingItem(
            bundleURL: bundleURL,
            icon: Self.icon(for: bundleURL),
            frame: iconView.frame)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    static func makeDraggingItem(
        bundleURL: URL,
        icon: NSImage,
        frame: NSRect
    ) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        item.setDraggingFrame(frame, contents: icon)
        return item
    }

    private static func icon(for bundleURL: URL) -> NSImage {
        if bundleURL.pathExtension == "app" {
            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            icon.size = NSSize(width: iconSize, height: iconSize)
            return icon
        }
        let fallback =
            NSApp?.applicationIconImage ?? NSImage(
                systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        fallback.size = NSSize(width: iconSize, height: iconSize)
        return fallback
    }

    private func configureSubviews() {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.setAccessibilityElement(false)

        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail

        subtitleField.translatesAutoresizingMaskIntoConstraints = false
        subtitleField.font = .systemFont(ofSize: 11)
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.lineBreakMode = .byTruncatingTail

        let textStack = NSStackView(views: [titleField, subtitleField])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        addSubview(iconView)
        addSubview(textStack)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Self.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: Self.iconSize),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
}
