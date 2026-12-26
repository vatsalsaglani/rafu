import AppKit
import RafuCore
import SwiftUI

/// Pure placement and sizing for the floating permission guide panel.
nonisolated enum PermissionGuidePanelGeometry {
    static let size = CGSize(width: 420, height: 540)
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
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        title = "\(permission.title) Guide"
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

/// Body of the floating guide panel.
struct PermissionGuidePanelView: View {
    let permission: ManagedPermission
    let store: PermissionGuideStore
    let onClose: () -> Void

    @State private var isResetConfirmPresented = false
    @State private var isRestartConfirmPresented = false
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let status = store.status(for: permission)
        let presentation = PermissionGuidePolicy.presentation(for: status)
        let steps = PermissionGuidePolicy.guideSteps(
            for: permission, status: status, appName: store.appName)

        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: RafuMetrics.space3) {
                    header(presentation: presentation)
                    riskBanner
                    stepsCard(steps: steps)
                    dragTile
                    if let notice = store.notice(for: permission) {
                        noticeRow(notice)
                    }
                    if let restartError = store.restartError {
                        noticeRow(PermissionActionNotice(message: restartError, isError: true))
                    }
                    Text(PermissionGuidePolicy.helperAppNote)
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(RafuMetrics.space4)
            }

            Divider()

            footer(status: status)
                .padding(RafuMetrics.space3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.editorBackground)
        .onExitCommand(perform: onClose)
        .sheet(isPresented: $isResetConfirmPresented) {
            let copy = PermissionGuidePolicy.resetConfirmation(
                for: permission, appName: store.appName)
            RafuConfirmPopup(
                title: copy.title,
                message: copy.message,
                actions: [
                    .init(copy.confirmButtonTitle, isDestructive: true) {
                        isResetConfirmPresented = false
                        Task { await store.removeOldEntry(for: permission) }
                    }
                ]
            ) {
                isResetConfirmPresented = false
            }
        }
        .sheet(isPresented: $isRestartConfirmPresented) {
            let copy = PermissionGuidePolicy.restartConfirmation()
            RafuConfirmPopup(
                title: copy.title,
                message: copy.message,
                actions: [
                    .init(copy.confirmButtonTitle, isDestructive: true) {
                        isRestartConfirmPresented = false
                        store.restartApp()
                    }
                ]
            ) {
                isRestartConfirmPresented = false
            }
        }
    }

    private func header(presentation: PermissionStatusPresentation) -> some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Text(permission.title)
                    .font(.rafu(.headline))
                Spacer(minLength: RafuMetrics.space2)
                PermissionStatusBadge(presentation: presentation)
            }
            Text(permission.purposeText)
                .font(.rafu(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var riskBanner: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            Image(systemName: "exclamationmark.shield")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(PermissionGuidePolicy.terminalRiskNotice)
                .font(.rafu(.callout))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(RafuMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                .strokeBorder(theme.palette.borderSubtle, lineWidth: RafuMetrics.hairline)
        )
        .accessibilityElement(children: .combine)
    }

    private func stepsCard(steps: [PermissionGuideStep]) -> some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            Text("Steps")
                .font(.rafu(.subheadline).weight(.semibold))
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                    Text("\(step.number).")
                        .font(.rafu(.callout).weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .rafuFrame(width: 18, alignment: .trailing)
                    Text(step.text)
                        .font(.rafu(.callout))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var dragTile: some View {
        HStack(spacing: RafuMetrics.space3) {
            PermissionAppBundleDragSourceView(
                bundleURL: store.bundleURL,
                appName: store.appName
            )
            .frame(maxWidth: .infinity)
            Button("Show in Finder") {
                store.revealAppInFinder()
            }
            .help("Select \(store.appName) in Finder so you can add it with the plus button.")
            .accessibilityLabel("Show \(store.appName) in Finder")
        }
        .padding(RafuMetrics.space2)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                .strokeBorder(theme.palette.borderSubtle, lineWidth: RafuMetrics.hairline)
        )
    }

    private func noticeRow(_ notice: PermissionActionNotice) -> some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            Image(
                systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle"
            )
            .foregroundStyle(notice.isError ? .orange : .secondary)
            .accessibilityHidden(true)
            Text(notice.message)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func footer(status: PermissionRowStatus) -> some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                Button("Open System Settings") {
                    store.openSystemSettings(for: SystemPermissionAnchor(permission))
                }
                .accessibilityLabel("Open System Settings for \(permission.title)")

                if !status.isAllowed {
                    Button("Ask macOS") {
                        store.request(permission)
                    }
                    .accessibilityLabel("Ask macOS for \(permission.title) permission")
                }

                Spacer(minLength: RafuMetrics.space1)

                Button("Done") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: RafuMetrics.space2) {
                if !status.isAllowed {
                    Button("Remove Old Entry…") {
                        isResetConfirmPresented = true
                    }
                    .disabled(store.resettingPermission != nil)
                    .accessibilityLabel("Remove old \(permission.title) entry")
                }

                if permission.requiresRestartAfterGrant {
                    Button("Restart Rafu") {
                        isRestartConfirmPresented = true
                    }
                    .accessibilityLabel("Restart Rafu")
                }
            }
        }
    }
}

/// AppKit drag source that puts the current Rafu app bundle file URL on the
/// dragging pasteboard so the user can drop it directly into System Settings.
struct PermissionAppBundleDragSourceView: NSViewRepresentable {
    let bundleURL: URL
    let appName: String

    func makeNSView(context: Context) -> PermissionBundleDragNSView {
        PermissionBundleDragNSView(bundleURL: bundleURL, appName: appName)
    }

    func updateNSView(_ nsView: PermissionBundleDragNSView, context: Context) {
        nsView.update(bundleURL: bundleURL, appName: appName)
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
    private let subtitleField = NSTextField(labelWithString: "Drag into System Settings")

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
