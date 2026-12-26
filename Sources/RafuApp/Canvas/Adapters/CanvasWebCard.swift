import AppKit
import SwiftUI

/// The face of a web card, on the board and in the side panel of the chat:
/// the address bar, then the page or what stands in for it.
struct CanvasWebCard: View {
    @Environment(\.canvasPresentationID) private var presentationID
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        if let resources = session.canvasResources[board.id], resources.board === board,
            let controller = resources.web(for: card)
        {
            let isCurrent = resources.canPresent(owner: presentationID)
            let isActive = board.contentIsActive && board.focusedCardID == card.id
            VStack(spacing: 0) {
                CanvasWebAddressBar(
                    controller: controller, card: card, board: board, session: session)
                if let notice = controller.notice {
                    CanvasWebNoticeRow(notice: notice, dismiss: controller.dismissNotice)
                }
                content(controller, resources: resources, isCurrent: isCurrent)
                    .canvasCardFill(alignment: .center)
                    .clipped()
            }
            .canvasCardFill(alignment: .top)
            .allowsHitTesting(isCurrent)
            .chatStyled()
            // A click on a sleeping page, or Return on its tab, wakes it.
            .onChange(of: isActive) { _, isActive in
                if isActive, controller.phase == .sleeping { load() }
            }
        }
    }

    @ViewBuilder
    private func content(
        _ controller: CanvasWebPreviewController, resources: CanvasBoardResources, isCurrent: Bool
    ) -> some View {
        switch controller.phase {
        case .live:
            CanvasWebHost(
                controller: controller, isCurrentPresentation: isCurrent,
                onInput: {
                    controller.touch()
                    if board.focusedCardID != card.id || !board.contentIsActive {
                        board.focus(card.id)
                    }
                },
                canMount: { [weak resources] in
                    resources?.canPresent(owner: presentationID) == true
                }
            )
            .overlay {
                if let failure = controller.failure {
                    CanvasWebStart(
                        controller: controller, message: failure, actionTitle: "Try Again",
                        action: controller.reload)
                }
            }
        case .sleeping:
            CanvasWebSleepingFace(controller: controller, wake: load)
        case .unloaded:
            if controller.destination.isBlank {
                CanvasWebStart(
                    controller: controller, message: "Type an address in the bar above.")
            } else {
                CanvasWebStart(
                    controller: controller, message: controller.failure, actionTitle: "Load",
                    action: load)
            }
        }
    }

    private func load() {
        board.focus(card.id)
        session.connectCanvasWeb(card.id, board: board.id)
    }
}

/// The compact centred state of a card with no page: the mark of the site, its
/// name and one button.
private struct CanvasWebStart: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    let controller: CanvasWebPreviewController
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        let isLocal = controller.destination.url.map(CanvasWebDestination.isLoopback) == true
        VStack(spacing: 12) {
            CanvasWebSiteTile(mark: controller.siteMark, size: 44)
            VStack(spacing: 4) {
                if !controller.destination.isBlank {
                    Text(
                        controller.location.flatMap(CanvasWebDestination.siteLabel)
                            ?? controller.destination.siteLabel
                    )
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                }
                if let message {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(RafuProminentButtonStyle())
                    .help(
                        isLocal
                            ? "Load the page. Rafu does not start your server." : "Load the page.")
            }
        }
        .padding(16)
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.palette.editorBackground)
    }
}

/// The last look of a sleeping page. A click loads the page again.
private struct CanvasWebSleepingFace: View {
    @Environment(\.rafuTheme) private var theme
    let controller: CanvasWebPreviewController
    let wake: () -> Void

    var body: some View {
        Button(action: wake) {
            ZStack {
                theme.palette.editorBackground
                if let picture = controller.picture {
                    // The page fills the card from its top edge, as it did live.
                    Color.clear.overlay(alignment: .top) {
                        Image(nsImage: picture).resizable().scaledToFill().opacity(0.45)
                    }
                    .clipped()
                }
                VStack(spacing: 10) {
                    if controller.picture == nil {
                        CanvasWebSiteTile(mark: controller.siteMark, size: 44)
                    }
                    ChatTag(text: "Sleeping", symbol: "moon.zzz")
                    Text("Click to load the page again")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(theme.palette.cardBackground))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("This page sleeps to save memory. Click to load it again.")
        .accessibilityLabel(
            "Sleeping page, \(controller.location.flatMap(CanvasWebDestination.siteLabel) ?? "")"
        )
        .accessibilityHint("Loads the page again")
    }
}

/// What Rafu did not do for the page, with a way out in the browser.
private struct CanvasWebNoticeRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    let notice: CanvasWebPreviewController.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .foregroundStyle(style.mark(.warning))
                .accessibilityHidden(true)
            Text(notice.text)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let url = notice.url {
                Button("Open in Browser") { NSWorkspace.shared.open(url) }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .help("Open \(url.host() ?? "the link") in your browser")
            }
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .buttonStyle(RafuIconButtonStyle(size: 22, iconSize: 10))
                .help("Dismiss")
        }
        .font(.system(size: 12))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(style.fill(style.mark(.warning), ChatStyle.cardFill))
        .overlay(alignment: .bottom) {
            Rectangle().fill(style.mark(.warning).opacity(style.isFlat ? 1 : 0.35))
                .frame(height: style.lineWidth)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The mark of a site in a rounded tile. The site's name always stands beside
/// it or in its tooltip.
struct CanvasWebSiteTile: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    let mark: CanvasWebSiteMark
    var size: CGFloat = 18

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        // In a tab, only the open tab has the accent line.
        let isLarge = size > 30
        Group {
            switch mark {
            case .letter(let letter):
                Text(letter).font(.system(size: size * 0.6, weight: .semibold, design: .rounded))
            case .port(let port):
                Text(port)
                    .font(.system(size: max(9, size * 0.32), weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 4)
            case .none:
                Image(systemName: "globe").font(.system(size: size * 0.6))
            }
        }
        .foregroundStyle(theme.palette.textPrimary)
        .fixedSize()
        .frame(minWidth: size, minHeight: size)
        .background(shape.fill(theme.palette.chipBackground))
        .overlay(
            shape.strokeBorder(
                style.line(
                    isLarge ? theme.palette.accent : theme.palette.borderStrong,
                    theme.palette.borderStrong), lineWidth: style.lineWidth
            )
            .opacity(style.isFlat ? 1 : 0.6)
        )
        .accessibilityHidden(true)
    }
}

private struct CanvasWebHost: NSViewRepresentable {
    let controller: CanvasWebPreviewController
    let isCurrentPresentation: Bool
    let onInput: () -> Void
    let canMount: @MainActor () -> Bool

    func makeCoordinator() -> CanvasWebPreviewController { controller }
    func makeNSView(context: Context) -> NativeContentMount { NativeContentMount() }
    func updateNSView(_ view: NativeContentMount, context: Context) {
        guard isCurrentPresentation, canMount(), let web = controller.webView else {
            view.detach()
            return
        }
        if view.hosted !== web { controller.touch() }
        view.mount(web)
        view.onContentMouseDown = onInput
        view.isHidden = false
    }
    static func dismantleNSView(
        _ view: NativeContentMount, coordinator: CanvasWebPreviewController
    ) {
        // The 20 minutes start when the page leaves the screen.
        coordinator.touch()
        view.detach()
    }
}
