import SwiftUI

extension CanvasViewModeStore {
    /// The one store of the app. A store saves all the choices it holds, so a
    /// second store would write over the choices of the first.
    static let ensemble = CanvasViewModeStore(defaults: .standard)
}

private struct EnsembleViewModesKey: EnvironmentKey {
    static let defaultValue: CanvasViewModeStore? = nil
}

extension EnvironmentValues {
    /// The store of the view that hosts the Ensemble tab. Nil outside a host.
    var ensembleViewModes: CanvasViewModeStore? {
        get { self[EnsembleViewModesKey.self] }
        set { self[EnsembleViewModesKey.self] = newValue }
    }
}

/// The rules of the Board and Chat switch. The bar, the menu and the key all
/// go through here.
@MainActor
enum EnsembleViewSwitching {
    /// The view of an Ensemble. One with no choice of its own opens in the
    /// view the user chose last. Change this function to change that rule.
    static func mode(for board: CanvasID, in store: CanvasViewModeStore) -> CanvasViewMode {
        store.savedMode(for: board) ?? store.lastUsed ?? .board
    }

    /// Gives an Ensemble that shows for the first time its own choice, so that
    /// a later choice on another Ensemble does not change this view.
    static func keep(_ board: CanvasID, in store: CanvasViewModeStore) {
        guard store.savedMode(for: board) == nil else { return }
        store.set(mode(for: board, in: store), for: board)
    }

    static func set(
        _ mode: CanvasViewMode, for board: CanvasBoardState, in store: CanvasViewModeStore
    ) {
        guard mode != self.mode(for: board.id, in: store) else { return }
        // The view that goes must not keep the keyboard.
        board.leaveContent()
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { store.set(mode, for: board.id) }
    }

    static func toggle(_ board: CanvasBoardState, in store: CanvasViewModeStore) {
        set(mode(for: board.id, in: store) == .chat ? .board : .chat, for: board, in: store)
    }

    /// The menu item names the view it goes to.
    static func menuTitle(for mode: CanvasViewMode) -> String {
        mode == .chat ? "Show Board" : "Show Chat"
    }
}

/// "Board | Chat", as two icons. It is at the leading edge of both bars, and
/// it changes the view with no motion.
struct EnsembleViewSwitch: View {
    @Environment(\.ensembleViewModes) private var hostStore
    let board: CanvasBoardState

    var body: some View {
        let store = hostStore ?? .ensemble
        RafuSegmentedPicker(
            items: CanvasViewMode.allCases,
            selection: Binding(
                get: { EnsembleViewSwitching.mode(for: board.id, in: store) },
                set: { EnsembleViewSwitching.set($0, for: board, in: store) }),
            image: { mode in
                AnyView(
                    Image(systemName: mode == .board ? "square.grid.2x2" : "bubble.left")
                        .font(.system(size: 12)))
            }
        ) { $0.title }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ensemble view")
    }
}
